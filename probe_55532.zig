// muse 55532 probe: dl/TLS bound-object acquisition.
// Calls the real exported entries under an allow-list fs grant
// (grant dir) with symlink escapes to outside/, plus grant-normal
// controls, dl unconfined-gate cases and no-context cases.
// Pre-fix: ungated/lexical entries load the outside cert/key/CA
// (escape demonstrated). Post-fix: scoped acquisition denies with
// PERMISSION_DENIED=10 (http v2 status family: io_error=6, its
// existing net-gate precedent), grant-normal still succeeds.
const std = @import("std");
const sa_policy = @import("src/runtime/sa_policy.zig");
const scope = @import("src/runtime/sa_std/fs_read_scope.zig");
const tls_server = @import("src/runtime/sa_tls_server.zig");
const tls_client = @import("src/runtime/sa_tls_client.zig");
const tls_shaped = @import("src/runtime/sa_tls_shaped.zig");
const dtls = @import("src/runtime/sa_dtls.zig");
const quic = @import("src/runtime/sa_quic/q02.zig");
const http_v2 = @import("src/runtime/sa_http_client/v2_core.zig");
const dl = @import("src/runtime/sa_std/dlopen.zig");

var fails: usize = 0;
var total: usize = 0;
var skips: usize = 0;

fn expect(label: []const u8, got: bool) void {
    total += 1;
    if (!got) {
        fails += 1;
        std.debug.print("FAIL {s}\n", .{label});
    } else {
        std.debug.print("ok   {s}\n", .{label});
    }
}
fn expectCode(label: []const u8, got: i32, want: i32) void {
    total += 1;
    if (got != want) {
        fails += 1;
        std.debug.print("FAIL {s} got={d} want={d}\n", .{ label, got, want });
    } else {
        std.debug.print("ok   {s} ={d}\n", .{ label, got });
    }
}

const base = "/media/vdb/ruili/55532/probe-fs";
const grant = base ++ "/grant";
const outside = base ++ "/outside";
// grant/cert.pem grant/key.pem: legitimate pair inside grant.
// grant/link -> outside (dir link), grant/inner -> grant/sub (inner
// link), grant/leaf.pem -> outside/cert.pem (leaf link),
// grant/sub/cert.pem+key.pem legitimate in subdir.
// outside/cert.pem outside/key.pem: escape targets.
// rootlink -> grant (install-root link grant).

fn dupeList(a: std.mem.Allocator, items: []const []const u8) ![][]u8 {
    const out = try a.alloc([]u8, items.len);
    for (items, 0..) |s, i| out[i] = try a.dupe(u8, s);
    return out;
}

fn makeCtx(a: std.mem.Allocator, read: []const []const u8) !*sa_policy.PolicyContext {
    const ctx = try a.create(sa_policy.PolicyContext);
    ctx.* = sa_policy.PolicyContext.init(a, 1, .{
        .net = .{ .mode = .allow },
        .fs = .{ .mode = .allow_list, .read = try dupeList(a, read) },
    });
    try scope.install(a, ctx);
    return ctx;
}

fn serverCtx(cert: []const u8, key: []const u8) i32 {
    var h: u64 = 0;
    const rc = tls_server.sa_std_tls_server_ctx_create(cert.ptr, cert.len, key.ptr, key.len, &h);
    if (rc == 0 and h != 0) _ = tls_server.sa_std_tls_server_ctx_free(h);
    return rc;
}
fn dtlsCtx(cert: []const u8, key: []const u8) i32 {
    var h: u64 = 0;
    const rc = dtls.sa_std_dtls_server_ctx_create(cert.ptr, cert.len, key.ptr, key.len, &h);
    if (rc == 0 and h != 0) _ = dtls.sa_std_dtls_server_ctx_free(h);
    return rc;
}
fn configAddCa(path: []const u8) i32 {
    var cfg: u64 = 0;
    _ = tls_client.sa_std_tls_client_config_new(&cfg);
    const rc = tls_client.sa_std_tls_client_config_add_ca_file(cfg, path.ptr, path.len);
    _ = tls_client.sa_std_tls_client_config_free(cfg);
    return rc;
}
fn httpNew(ca: []const u8) u32 {
    var client: ?*anyopaque = null;
    const rc = http_v2.sa_http_client_new_v2(1, ca.ptr, ca.len, &client);
    if (rc == 0 and client != null) _ = @import("src/runtime/sa_http_client/exports_v1.zig").sa_http_client_free(client);
    return rc;
}

const Listener = struct {
    fd: i32,
    port: u16,
    thread: std.Thread,
    fn acceptClose(self: *Listener) void {
        const c = std.os.linux.accept(self.fd, null, null);
        if (std.os.linux.errno(c) == .SUCCESS) _ = std.os.linux.close(@intCast(c));
    }
};
fn startListener() !*Listener {
    const a = std.heap.page_allocator;
    const l = try a.create(Listener);
    const fd_rc = std.os.linux.socket(std.os.linux.AF.INET, std.os.linux.SOCK.STREAM, 0);
    if (std.os.linux.errno(fd_rc) != .SUCCESS) return error.Socket;
    l.fd = @intCast(fd_rc);
    var addr = std.os.linux.sockaddr.in{ .port = 0, .addr = 0x0100007f };
    if (std.os.linux.errno(std.os.linux.bind(l.fd, @ptrCast(&addr), @sizeOf(@TypeOf(addr)))) != .SUCCESS) return error.Bind;
    if (std.os.linux.errno(std.os.linux.listen(l.fd, 4)) != .SUCCESS) return error.Listen;
    var bound: std.os.linux.sockaddr.in = undefined;
    var blen: std.os.linux.socklen_t = @sizeOf(@TypeOf(bound));
    _ = std.os.linux.getsockname(l.fd, @ptrCast(&bound), &blen);
    l.port = std.mem.bigToNative(u16, bound.port);
    l.thread = try std.Thread.spawn(.{}, Listener.acceptClose, .{l});
    return l;
}
fn shapedCa(ca: []const u8) i32 {
    const l = startListener() catch return -999;
    const profile = std.fmt.allocPrint(std.heap.page_allocator, "{{\"ca_file\":\"{s}\"}}", .{ca}) catch return -999;
    var h: u64 = 0;
    const rc = tls_shaped.sa_std_tls_shaped_connect("127.0.0.1".ptr, 9, l.port, profile.ptr, profile.len, &h);
    if (rc == 0 and h != 0) _ = tls_shaped.sa_std_tls_shaped_close(h);
    l.thread.join();
    _ = std.os.linux.close(l.fd);
    return rc;
}
fn shapedCertKey(cert: []const u8, key: []const u8) i32 {
    const l = startListener() catch return -999;
    const profile = std.fmt.allocPrint(std.heap.page_allocator, "{{\"cert_file\":\"{s}\",\"key_file\":\"{s}\",\"insecure_skip_verify\":true}}", .{ cert, key }) catch return -999;
    var h: u64 = 0;
    const rc = tls_shaped.sa_std_tls_shaped_connect("127.0.0.1".ptr, 9, l.port, profile.ptr, profile.len, &h);
    if (rc == 0 and h != 0) _ = tls_shaped.sa_std_tls_shaped_close(h);
    l.thread.join();
    _ = std.os.linux.close(l.fd);
    return rc;
}

pub fn main() !void {
    const a = std.heap.page_allocator;
    const DENY: i32 = 10;

    // ---- allow-list grant=[grant] ----
    const ctx = try makeCtx(a, &.{grant});
    sa_policy.installContext(ctx);

    // TLS server cert/key (lexical gate pre-fix)
    expectCode("tls-server grant pair ok", serverCtx(grant ++ "/cert.pem", grant ++ "/key.pem"), 0);
    expectCode("tls-server sub pair ok", serverCtx(grant ++ "/sub/cert.pem", grant ++ "/sub/key.pem"), 0);
    expectCode("tls-server dir-link cert deny", serverCtx(grant ++ "/link/cert.pem", grant ++ "/key.pem"), DENY);
    expectCode("tls-server dir-link key deny", serverCtx(grant ++ "/cert.pem", grant ++ "/link/key.pem"), DENY);
    expectCode("tls-server leaf-link cert deny", serverCtx(grant ++ "/leaf.pem", grant ++ "/key.pem"), DENY);
    expectCode("tls-server inner-link cert deny", serverCtx(grant ++ "/inner/cert.pem", grant ++ "/key.pem"), DENY);
    expectCode("tls-server outside direct deny", serverCtx(outside ++ "/cert.pem", outside ++ "/key.pem"), DENY);
    expectCode("tls-server missing in grant not-ok", if (serverCtx(grant ++ "/nope.pem", grant ++ "/key.pem") == 0) 0 else 1, 1);

    // require_client_cert CA (ungated pre-fix)
    {
        var h: u64 = 0;
        _ = tls_server.sa_std_tls_server_ctx_create((grant ++ "/cert.pem").ptr, (grant ++ "/cert.pem").len, (grant ++ "/key.pem").ptr, (grant ++ "/key.pem").len, &h);
        expectCode("tls-server require-ca grant ok", tls_server.sa_std_tls_server_ctx_require_client_cert(h, (grant ++ "/cert.pem").ptr, (grant ++ "/cert.pem").len), 0);
        expectCode("tls-server require-ca dir-link deny", tls_server.sa_std_tls_server_ctx_require_client_cert(h, (grant ++ "/link/cert.pem").ptr, (grant ++ "/link/cert.pem").len), DENY);
        expectCode("tls-server require-ca leaf-link deny", tls_server.sa_std_tls_server_ctx_require_client_cert(h, (grant ++ "/leaf.pem").ptr, (grant ++ "/leaf.pem").len), DENY);
        expectCode("tls-server require-ca outside deny", tls_server.sa_std_tls_server_ctx_require_client_cert(h, (outside ++ "/cert.pem").ptr, (outside ++ "/cert.pem").len), DENY);
        _ = tls_server.sa_std_tls_server_ctx_free(h);
    }

    // DTLS server cert/key (ungated pre-fix)
    expectCode("dtls grant pair ok", dtlsCtx(grant ++ "/cert.pem", grant ++ "/key.pem"), 0);
    expectCode("dtls dir-link cert deny", dtlsCtx(grant ++ "/link/cert.pem", grant ++ "/key.pem"), DENY);
    expectCode("dtls leaf-link key deny", dtlsCtx(grant ++ "/cert.pem", grant ++ "/leafkey.pem"), DENY);
    expectCode("dtls outside direct deny", dtlsCtx(outside ++ "/cert.pem", outside ++ "/key.pem"), DENY);

    // TLS client process-wide CA (ungated pre-fix)
    expectCode("tls-client add-ca grant ok", tls_client.sa_std_tls_client_add_ca_file((grant ++ "/cert.pem").ptr, (grant ++ "/cert.pem").len), 0);
    expectCode("tls-client add-ca dir-link deny", tls_client.sa_std_tls_client_add_ca_file((grant ++ "/link/cert.pem").ptr, (grant ++ "/link/cert.pem").len), DENY);
    expectCode("tls-client add-ca leaf-link deny", tls_client.sa_std_tls_client_add_ca_file((grant ++ "/leaf.pem").ptr, (grant ++ "/leaf.pem").len), DENY);
    expectCode("tls-client add-ca inner-link deny", tls_client.sa_std_tls_client_add_ca_file((grant ++ "/inner/cert.pem").ptr, (grant ++ "/inner/cert.pem").len), DENY);
    expectCode("tls-client add-ca outside deny", tls_client.sa_std_tls_client_add_ca_file((outside ++ "/cert.pem").ptr, (outside ++ "/cert.pem").len), DENY);

    // TLS client config CA (stored path, ungated pre-fix)
    expectCode("tls-config add-ca grant ok", configAddCa(grant ++ "/cert.pem"), 0);
    expectCode("tls-config add-ca dir-link deny", configAddCa(grant ++ "/link/cert.pem"), DENY);
    expectCode("tls-config add-ca leaf-link deny", configAddCa(grant ++ "/leaf.pem"), DENY);
    expectCode("tls-config add-ca outside deny", configAddCa(outside ++ "/cert.pem"), DENY);

    // Shaped profile ca_file / cert_file+key_file (ungated pre-fix;
    // grant-normal reaches handshake against plain listener => IO -5)
    expectCode("shaped ca grant reaches handshake", shapedCa(grant ++ "/cert.pem"), -5);
    expectCode("shaped ca dir-link deny", shapedCa(grant ++ "/link/cert.pem"), DENY);
    expectCode("shaped ca leaf-link deny", shapedCa(grant ++ "/leaf.pem"), DENY);
    expectCode("shaped ca outside deny", shapedCa(outside ++ "/cert.pem"), DENY);
    expectCode("shaped certkey grant reaches handshake", shapedCertKey(grant ++ "/cert.pem", grant ++ "/key.pem"), -5);
    expectCode("shaped certkey dir-link deny", shapedCertKey(grant ++ "/link/cert.pem", grant ++ "/link/key.pem"), DENY);
    expectCode("shaped certkey leaf-link deny", shapedCertKey(grant ++ "/leaf.pem", grant ++ "/key.pem"), DENY);

    // HTTP client CA bundle (ungated pre-fix; status family io=6)
    expectCode("http ca grant ok", @intCast(httpNew(grant ++ "/cert.pem")), 0);
    expectCode("http ca dir-link deny(io)", @intCast(httpNew(grant ++ "/link/cert.pem")), 6);
    expectCode("http ca leaf-link deny(io)", @intCast(httpNew(grant ++ "/leaf.pem")), 6);
    expectCode("http ca outside deny(io)", @intCast(httpNew(outside ++ "/cert.pem")), 6);

    // QUIC cert/key + client CA (ungated pre-fix; ngtcp2 may be absent)
    {
        var sup: u32 = 0;
        _ = @import("src/runtime/sa_quic/q04.zig").sa_std_quic_supported(&sup);
        if (sup == 0) {
            skips += 3;
            std.debug.print("skip quic x3 (unsupported on this host)\n", .{});
        } else {
            var ep: u64 = 0;
            _ = quic.sa_std_quic_endpoint_create(&ep);
            expectCode("quic server dir-link deny", quic.sa_std_quic_server_listen(ep, 0, (grant ++ "/link/cert.pem").ptr, (grant ++ "/link/cert.pem").len, (grant ++ "/link/key.pem").ptr, (grant ++ "/link/key.pem").len), DENY);
            expectCode("quic server outside deny", quic.sa_std_quic_server_listen(ep, 0, (outside ++ "/cert.pem").ptr, (outside ++ "/cert.pem").len, (outside ++ "/key.pem").ptr, (outside ++ "/key.pem").len), DENY);
            var conn: u64 = 0;
            expectCode("quic client ca dir-link deny", quic.sa_std_quic_client_connect(0, "127.0.0.1".ptr, 9, 4433, null, 0, (grant ++ "/link/cert.pem").ptr, (grant ++ "/link/cert.pem").len, null, 0, &conn), DENY);
            _ = quic.sa_std_quic_endpoint_destroy(ep);
        }
    }

    // dl: allow-list (even inside grant) is not unconfined host interop
    {
        var h: u64 = 0;
        expectCode("dl allow-list grant lib deny", dl.sa_dl_open((grant ++ "/libprobe.so").ptr, (grant ++ "/libprobe.so").len, &h), DENY);
        expectCode("dl allow-list system lib deny", dl.sa_dl_open("/lib/x86_64-linux-gnu/libc.so.6".ptr, "/lib/x86_64-linux-gnu/libc.so.6".len, &h), DENY);
    }

    // ---- exact-file grant ----
    const ectx = try makeCtx(a, &.{grant ++ "/cert.pem"});
    sa_policy.installContext(ectx);
    expectCode("tls-client add-ca exact ok", tls_client.sa_std_tls_client_add_ca_file((grant ++ "/cert.pem").ptr, (grant ++ "/cert.pem").len), 0);
    expectCode("tls-client add-ca exact sibling deny", tls_client.sa_std_tls_client_add_ca_file((grant ++ "/key.pem").ptr, (grant ++ "/key.pem").len), DENY);

    // ---- install-root link grant ----
    const rctx = try makeCtx(a, &.{base ++ "/rootlink"});
    sa_policy.installContext(rctx);
    expectCode("tls-client add-ca rootlink deny", tls_client.sa_std_tls_client_add_ca_file((base ++ "/rootlink/cert.pem").ptr, (base ++ "/rootlink/cert.pem").len), DENY);
    expectCode("tls-server rootlink pair deny", serverCtx(base ++ "/rootlink/cert.pem", base ++ "/rootlink/key.pem"), DENY);

    // ---- no context: gated acquisitions deny ----
    sa_policy.clearContext();
    expectCode("noctx tls-client add-ca deny", tls_client.sa_std_tls_client_add_ca_file((grant ++ "/cert.pem").ptr, (grant ++ "/cert.pem").len), DENY);
    expectCode("noctx tls-config add-ca deny", configAddCa(grant ++ "/cert.pem"), DENY);
    expectCode("noctx dtls pair deny", dtlsCtx(grant ++ "/cert.pem", grant ++ "/key.pem"), DENY);
    expectCode("noctx tls-server pair deny", serverCtx(grant ++ "/cert.pem", grant ++ "/key.pem"), DENY);
    expectCode("noctx http ca deny(io)", @intCast(httpNew(grant ++ "/cert.pem")), 6);
    {
        var h: u64 = 0;
        expectCode("noctx dl deny", dl.sa_dl_open("/lib/x86_64-linux-gnu/libc.so.6".ptr, "/lib/x86_64-linux-gnu/libc.so.6".len, &h), DENY);
    }

    // ---- allow-all trusted host: ambient behaviour unchanged ----
    const actx = try a.create(sa_policy.PolicyContext);
    actx.* = sa_policy.PolicyContext.init(a, 2, .{
        .net = .{ .mode = .allow },
        .fs = .{ .mode = .allow },
        .env = .{ .mode = .allow },
        .run = .{ .mode = .allow },
        .time = .{ .mode = .allow },
        .random = .{ .mode = .allow },
    });
    actx.trusted_native = true;
    sa_policy.installContext(actx);
    expectCode("allowall tls-server outside pair ok", serverCtx(outside ++ "/cert.pem", outside ++ "/key.pem"), 0);
    expectCode("allowall tls-server leaf-link ok", serverCtx(grant ++ "/leaf.pem", grant ++ "/leafkey.pem"), 0);
    expectCode("allowall dtls outside pair ok", dtlsCtx(outside ++ "/cert.pem", outside ++ "/key.pem"), 0);
    expectCode("allowall tls-client add-ca outside ok", tls_client.sa_std_tls_client_add_ca_file((outside ++ "/cert.pem").ptr, (outside ++ "/cert.pem").len), 0);
    expectCode("allowall tls-config add-ca outside ok", configAddCa(outside ++ "/cert.pem"), 0);
    expectCode("allowall http ca outside ok", @intCast(httpNew(outside ++ "/cert.pem")), 0);
    {
        var h: u64 = 0;
        const rc = dl.sa_dl_open((grant ++ "/libprobe.so").ptr, (grant ++ "/libprobe.so").len, &h);
        expectCode("allowall dl grant lib ok", rc, 0);
        if (rc == 0) {
            var sym: ?*anyopaque = null;
            expectCode("allowall dl sym ok", dl.sa_dl_sym(h, "probe_answer".ptr, "probe_answer".len, &sym), 0);
            expect("allowall dl sym nonnull", sym != null);
        }
    }
    sa_policy.clearContext();

    std.debug.print("PROBE {s} {d}/{d} fails={d} skips={d}\n", .{ if (fails == 0) "PASS" else "FAIL", total - fails, total, fails, skips });
    if (fails != 0) std.process.exit(1);
}
