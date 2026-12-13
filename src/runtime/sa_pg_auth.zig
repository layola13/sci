const std = @import("std");
const ALLOC = @import("sa_pg.zig").ALLOC;
const BodyReader = @import("sa_pg.zig").BodyReader;
const Conn = @import("sa_pg.zig").Conn;
const MsgBuilder = @import("sa_pg.zig").MsgBuilder;
const PgErr = @import("sa_pg.zig").PgErr;
const freeSlice = @import("sa_pg.zig").freeSlice;
const parseErrorBody = @import("sa_pg.zig").parseErrorBody;
const readMessage = @import("sa_pg.zig").readMessage;
const sio = @import("sa_pg.zig").sio;

pub fn hexLower(bytes: []const u8, out: []u8) void {
    const digits = "0123456789abcdef";
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0f];
    }
}

pub fn md5AuthResponse(user: []const u8, password: []const u8, salt: *const [4]u8, out: *[35]u8) void {
    var inner: [16]u8 = undefined;
    {
        var h = std.crypto.hash.Md5.init(.{});
        h.update(password);
        h.update(user);
        h.final(&inner);
    }
    var inner_hex: [32]u8 = undefined;
    hexLower(&inner, &inner_hex);
    var outer: [16]u8 = undefined;
    {
        var h = std.crypto.hash.Md5.init(.{});
        h.update(&inner_hex);
        h.update(salt);
        h.final(&outer);
    }
    @memcpy(out[0..3], "md5");
    hexLower(&outer, out[3..35]);
}

pub const HmacSha256 = std.crypto.auth.hmac.Hmac(std.crypto.hash.sha2.Sha256);

pub const ScramState = struct {
    client_nonce: []u8,
    client_first_bare: []u8,
    salted_password: [32]u8 = undefined,

    pub fn deinit(self: *ScramState) void {
        std.crypto.secureZero(u8, &self.salted_password);
        freeSlice(self.client_nonce);
        freeSlice(self.client_first_bare);
    }
};

pub fn saslEscape(name: []const u8, out: *std.array_list.Managed(u8)) PgErr!void {
    for (name) |c| {
        switch (c) {
            '=' => out.appendSlice("=3D") catch return error.OutOfMemory,
            ',' => out.appendSlice("=2C") catch return error.OutOfMemory,
            else => out.append(c) catch return error.OutOfMemory,
        }
    }
}

pub fn scramClientFirst(user: []const u8, state: *ScramState) PgErr![]u8 {
    var nonce_raw: [18]u8 = undefined;
    sio.io().randomSecure(&nonce_raw) catch return error.Io;
    var nonce_buf: [24]u8 = undefined;
    const nonce = std.base64.standard.Encoder.encode(&nonce_buf, &nonce_raw);
    state.client_nonce = ALLOC.dupe(u8, nonce) catch return error.OutOfMemory;

    var bare: std.array_list.Managed(u8) = .init(ALLOC);
    errdefer bare.deinit();
    bare.appendSlice("n=") catch return error.OutOfMemory;
    try saslEscape(user, &bare);
    bare.appendSlice(",r=") catch return error.OutOfMemory;
    bare.appendSlice(nonce) catch return error.OutOfMemory;
    state.client_first_bare = bare.toOwnedSlice() catch return error.OutOfMemory;

    var first: std.array_list.Managed(u8) = .init(ALLOC);
    errdefer first.deinit();
    first.appendSlice("n,,") catch return error.OutOfMemory;
    first.appendSlice(state.client_first_bare) catch return error.OutOfMemory;
    return first.toOwnedSlice() catch error.OutOfMemory;
}

pub fn scramClientFinal(state: *ScramState, password: []const u8, server_first: []const u8, expected_server_sig: *[32]u8) PgErr![]u8 {
    // Keep only the expected server verifier across the round trip.
    // Neither the caller's password nor the received salt is owned here.
    defer std.crypto.secureZero(u8, &state.salted_password);
    errdefer std.crypto.secureZero(u8, expected_server_sig);
    var server_nonce: []const u8 = "";
    var salt_b64: []const u8 = "";
    var iterations: u32 = 0;
    var it = std.mem.splitScalar(u8, server_first, ',');
    while (it.next()) |part| {
        if (part.len < 2 or part[1] != '=') return error.Protocol;
        switch (part[0]) {
            'r' => server_nonce = part[2..],
            's' => salt_b64 = part[2..],
            'i' => iterations = std.fmt.parseInt(u32, part[2..], 10) catch return error.Protocol,
            'e' => {
                return error.ServerError; // server sent a SASL error extension
            },
            else => return error.Protocol,
        }
    }
    if (server_nonce.len == 0 or salt_b64.len == 0 or iterations == 0) return error.Protocol;
    if (!std.mem.startsWith(u8, server_nonce, state.client_nonce)) return error.Protocol;
    if (iterations > 1_000_000) return error.Protocol; // sanity bound vs hostile servers

    var salt: [64]u8 = undefined;
    const salt_len = std.base64.standard.Decoder.calcSizeForSlice(salt_b64) catch return error.Protocol;
    if (salt_len > salt.len) return error.Protocol;
    std.base64.standard.Decoder.decode(salt[0..salt_len], salt_b64) catch return error.Protocol;

    std.crypto.pwhash.pbkdf2(&state.salted_password, password, salt[0..salt_len], iterations, HmacSha256) catch return error.Protocol;

    var client_key: [32]u8 = undefined;
    defer std.crypto.secureZero(u8, &client_key);
    HmacSha256.create(&client_key, "Client Key", &state.salted_password);
    var stored_key: [32]u8 = undefined;
    defer std.crypto.secureZero(u8, &stored_key);
    std.crypto.hash.sha2.Sha256.hash(&client_key, &stored_key, .{});

    // client-final-without-proof = "c=biws,r=<server nonce>"
    var without_proof: std.array_list.Managed(u8) = .init(ALLOC);
    defer without_proof.deinit();
    without_proof.appendSlice("c=biws,r=") catch return error.OutOfMemory;
    without_proof.appendSlice(server_nonce) catch return error.OutOfMemory;

    var auth_message: std.array_list.Managed(u8) = .init(ALLOC);
    defer auth_message.deinit();
    auth_message.appendSlice(state.client_first_bare) catch return error.OutOfMemory;
    auth_message.append(',') catch return error.OutOfMemory;
    auth_message.appendSlice(server_first) catch return error.OutOfMemory;
    auth_message.append(',') catch return error.OutOfMemory;
    auth_message.appendSlice(without_proof.items) catch return error.OutOfMemory;

    var client_signature: [32]u8 = undefined;
    defer std.crypto.secureZero(u8, &client_signature);
    HmacSha256.create(&client_signature, auth_message.items, &stored_key);
    var proof: [32]u8 = undefined;
    defer std.crypto.secureZero(u8, &proof);
    for (0..32) |i| proof[i] = client_key[i] ^ client_signature[i];

    var server_key: [32]u8 = undefined;
    defer std.crypto.secureZero(u8, &server_key);
    HmacSha256.create(&server_key, "Server Key", &state.salted_password);
    HmacSha256.create(expected_server_sig, auth_message.items, &server_key);

    var proof_b64: [44]u8 = undefined;
    defer std.crypto.secureZero(u8, &proof_b64);
    const proof_enc = std.base64.standard.Encoder.encode(&proof_b64, &proof);
    // One exact allocation: do not leave a reallocating list of proofs.
    return std.mem.concat(ALLOC, u8, &.{ without_proof.items, ",p=", proof_enc }) catch error.OutOfMemory;
}

pub fn scramVerifyServerFinal(expected: *const [32]u8, server_final: []const u8) PgErr!void {
    var it = std.mem.splitScalar(u8, server_final, ',');
    const first = it.next() orelse return error.Protocol;
    if (first.len < 3 or first[1] != '=') return error.Protocol;
    if (first[0] == 'e') return error.ServerError;
    if (first[0] != 'v') return error.Protocol;
    var got: [32]u8 = undefined;
    defer std.crypto.secureZero(u8, &got);
    const n = std.base64.standard.Decoder.calcSizeForSlice(first[2..]) catch return error.Protocol;
    if (n != got.len) return error.Protocol;
    std.base64.standard.Decoder.decode(&got, first[2..]) catch return error.Protocol;
    if (!timingSafeEql32(&got, expected)) return error.Protocol;

    // Optional extension attributes may follow the single server verifier.
    // No second outcome or unknown mandatory extension is accepted.
    var used: [256]bool = @splat(false);
    used['v'] = true;
    while (it.next()) |part| {
        if (part.len < 3 or part[1] != '=' or !std.ascii.isAlphabetic(part[0])) return error.Protocol;
        if (part[0] == 'e' or part[0] == 'm' or used[part[0]]) return error.Protocol;
        used[part[0]] = true;
    }
}

pub fn timingSafeEql32(a: *const [32]u8, b: *const [32]u8) bool {
    var diff: u8 = 0;
    for (a.*, b.*) |x, y| diff |= x ^ y;
    return diff == 0;
}

/// No socket side effects: the state records which valid SCRAM phase has
/// completed. The only transition to ready verifies the server proof.
const AuthProgress = struct {
    const Phase = enum { initial, first_sent, final_sent, server_verified };
    phase: Phase = .initial,
    expected: [32]u8 = @splat(0),

    fn sendFinal(self: *AuthProgress, conn: *Conn, state: *ScramState, password: []const u8, first: []const u8) PgErr!void {
        if (self.phase != .first_sent) return error.Protocol;
        const owned = try scramClientFinal(state, password, first, &self.expected);
        var b = MsgBuilder{ .buf = .fromOwnedSlice(ALLOC, owned) };
        defer {
            std.crypto.secureZero(u8, b.buf.items);
            b.deinit();
        }
        // send flushes the frame; a failed send terminates this attempt.
        defer if (conn.verified) |secure|
            std.crypto.secureZero(u8, &secure.plain_out)
        else
            std.crypto.secureZero(u8, &conn.write_buf);
        try b.send(conn, 'p');
        self.phase = .final_sent;
    }

    fn verify(self: *AuthProgress, final: []const u8) PgErr!void {
        if (self.phase != .final_sent) return error.Protocol;
        defer std.crypto.secureZero(u8, &self.expected);
        try scramVerifyServerFinal(&self.expected, final);
        self.phase = .server_verified;
    }
    fn complete(self: *const AuthProgress) PgErr!void {
        if (self.phase != .server_verified) return error.Protocol;
    }
};

pub fn authenticate(conn: *Conn, user: []const u8, password: []const u8) PgErr!void {
    var scram: ?ScramState = null;
    defer {
        if (scram) |*s| s.deinit();
    }
    var progress = AuthProgress{};
    defer std.crypto.secureZero(u8, &progress.expected);

    while (true) {
        const msg = try readMessage(conn);
        defer msg.deinit();
        switch (msg.kind) {
            'R' => {
                var r = BodyReader{ .body = msg.body };
                const code = try r.u32v();
                switch (code) {
                    0 => return progress.complete(),
                    // Even over verified transport, never send a raw
                    // credential or negotiate legacy/trust in place of SCRAM.
                    3, 5 => return error.Unsupported,
                    10 => { // SASL: mechanism name list, empty string ends it
                        if (progress.phase != .initial) return error.Protocol;
                        var offered_scram = false;
                        while (true) {
                            const name = try r.cstr();
                            if (name.len == 0) break;
                            if (std.mem.eql(u8, name, "SCRAM-SHA-256")) offered_scram = true;
                        }
                        if (!offered_scram) return error.Unsupported;
                        scram = .{ .client_nonce = "", .client_first_bare = "" };
                        const first = try scramClientFirst(user, &scram.?);
                        defer ALLOC.free(first);
                        var b = MsgBuilder{};
                        defer b.deinit();
                        try b.cstr("SCRAM-SHA-256");
                        try b.u32v(@intCast(first.len));
                        try b.bytes(first);
                        try b.send(conn, 'p');
                        progress.phase = .first_sent;
                    },
                    11 => { // SASLContinue: server-first (body after the auth type code)
                        if (scram == null) return error.Protocol;
                        try progress.sendFinal(conn, &scram.?, password, msg.body[r.pos..]);
                    },
                    12 => { // SASLFinal: verify server signature, then 'R' 0 follows
                        defer std.crypto.secureZero(u8, msg.body);
                        try progress.verify(msg.body[r.pos..]);
                    },
                    else => return error.Unsupported, // e.g. GSSAPI / SSPI / SCM credentials
                }
            },
            'E' => {
                conn.setError(parseErrorBody(msg.body));
                return error.ServerError;
            },
            'N' => {},
            else => return error.Protocol,
        }
    }
}

test "pg authenticated readiness uses the verified ordinary SCRAM proof" {
    var p = AuthProgress{};
    // Local state assertions, not a server emulator or a network transcript.
    try std.testing.expectError(error.Protocol, p.complete());
    p.phase = .first_sent;
    try std.testing.expectError(error.Protocol, p.complete());
    p.phase = .final_sent;
    for (&p.expected, 0..) |*b, i| b.* = @intCast(i);
    try std.testing.expectError(error.Protocol, p.complete());
    try p.verify("v=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=,x=normal");
    try p.complete();
}

test "pg transient SCRAM material is cleared across the ordinary final exchange" {
    // Capture only this public test vector in a fixed writer, not a socket.
    var output: [160]u8 = undefined;
    var conn = Conn{ .stream = undefined, .fd = undefined, .write_buf = @splat(42) };
    conn.net_writer.interface = .fixed(&output);
    var state = ScramState{ .client_nonce = "", .client_first_bare = "" };
    defer state.deinit();
    state.client_nonce = try ALLOC.dupe(u8, "ClientNonce123");
    state.client_first_bare = try ALLOC.dupe(u8, "n=alice,r=ClientNonce123");
    var password = "wonderland".*;
    var progress = AuthProgress{ .phase = .first_sent };
    try progress.sendFinal(&conn, &state, &password, "r=ClientNonce123ServerNonce,s=AAECAwQFBgcICQoLDA0ODw==,i=4096");
    const frame = conn.net_writer.interface.buffered();
    try std.testing.expect(frame.len >= 5 and frame[0] == 'p');
    try std.testing.expectEqual(frame.len - 1, std.mem.readInt(u32, frame[1..5], .big));
    try std.testing.expectEqualStrings("c=biws,r=ClientNonce123ServerNonce,p=csb5CfCFSUvpkjN2wstfk95EFZMTN7Uv1LwkLTcNwh0=", frame[5..]);
    try std.testing.expectEqualStrings("wonderland", &password);
    try std.testing.expect(std.mem.allEqual(u8, &state.salted_password, 0));
    try std.testing.expect(std.mem.allEqual(u8, &conn.write_buf, 0));
    try std.testing.expect(!std.mem.allEqual(u8, &progress.expected, 0));
    try progress.verify("v=P4/PjPVdJBzd6HipXn8WldnX0faYBNTBHQLSg47Hsqw=");
    try std.testing.expect(std.mem.allEqual(u8, &progress.expected, 0));
    try progress.complete();
}
