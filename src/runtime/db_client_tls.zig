//! Private DB transport. The protocol may negotiate a required upgrade on
//! this socket; none of its login or query code receives a plain fallback.
const std = @import("std");
const builtin = @import("builtin");
const sio = @import("sio");
const net = @import("db_client_net.zig");
const G = std.heap.page_allocator;
const Tls = std.crypto.tls.Client;

pub const Channel = struct {
    stream: std.Io.net.Stream,
    input: std.Io.net.Stream.Reader,
    output: std.Io.net.Stream.Writer,
    client: Tls,
    bundle: std.crypto.Certificate.Bundle,
    lock: std.Io.RwLock,
    wire_in: [Tls.min_buffer_len]u8,
    wire_out: [Tls.min_buffer_len]u8,
    plain_in: [Tls.min_buffer_len]u8,
    plain_out: [Tls.min_buffer_len]u8,

    /// The trusted native owner supplies one independently provisioned DER
    /// root. No filesystem lookup, global CA mutation or name override.
    /// The protocol's prelude must flush, leaving both buffers empty.
    pub fn open(requested: []const u8, port: u16, root_der: []const u8, prelude: anytype) !*Channel {
        if (comptime builtin.os.tag != .linux or std.crypto.Certificate.Chain != void) return error.Unsupported;
        var name_storage: [std.Io.net.HostName.max_len]u8 = undefined;
        if (port == 0 or requested.len == 0 or requested.len > name_storage.len) return error.InvalidArgument;
        const host = name_storage[0..requested.len];
        @memcpy(host, requested);
        if (!net.allowsConnect(host, port)) return error.PermissionDenied;
        // DNS identities only. Never treat an IP literal as a DNS SAN.
        if (std.Io.net.IpAddress.parse(host, port)) |_| return error.InvalidHostName else |_| {}
        const name = try std.Io.net.HostName.init(host);
        if (root_der.len == 0 or root_der.len > 64 * 1024) return error.InvalidTrustAnchor;
        const io = sio.io();
        const self = try G.create(Channel);
        errdefer G.destroy(self);
        self.bundle = .empty;
        self.lock = .init;
        errdefer self.bundle.deinit(G);
        const now = std.Io.Clock.real.now(io).toSeconds();
        try self.bundle.bytes.appendSlice(G, root_der);
        const certificate = try std.crypto.Certificate.parse(.{ .buffer = self.bundle.bytes.items, .index = 0 });
        try certificate.verify(certificate, now);
        try self.bundle.parseCert(G, 0, now);
        if (self.bundle.map.count() != 1) return error.InvalidTrustAnchor;

        self.stream = try name.connect(io, port, .{ .mode = .stream });
        errdefer self.stream.close(io);
        self.input = self.stream.reader(io, &self.wire_in);
        self.output = self.stream.writer(io, &self.wire_out);
        try prelude.request(self.stream.socket.handle, &self.input.interface, &self.output.interface);
        if (self.input.interface.bufferedLen() != 0 or self.output.interface.buffered().len != 0) return error.Protocol;
        var entropy: [Tls.Options.entropy_len]u8 = undefined;
        defer std.crypto.secureZero(u8, &entropy);
        try io.randomSecure(&entropy);
        self.client = try Tls.init(&self.input.interface, &self.output.interface, .{
            .host = .{ .explicit = host },
            .ca = .{ .bundle = .{ .gpa = G, .io = io, .bundle = &self.bundle, .lock = &self.lock } },
            .entropy = &entropy,
            .read_buffer = &self.plain_in,
            .write_buffer = &self.plain_out,
            .realtime_now = std.Io.Clock.real.now(io),
            .allow_truncation_attacks = false,
        });
        return self;
    }

    pub fn flush(self: *Channel) !void {
        try self.client.writer.flush();
        try self.output.interface.flush();
    }

    pub fn close(self: *Channel, clean: bool) void {
        if (clean) {
            self.client.end() catch {};
            self.output.interface.flush() catch {};
        }
        self.stream.close(sio.io());
        self.bundle.deinit(G);
        std.crypto.secureZero(u8, std.mem.asBytes(self));
        G.destroy(self);
    }
};
