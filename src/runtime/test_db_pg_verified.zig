//! Local-only probe for tests/check_pg_verified.py. Never installed.
const std = @import("std");
const sio = @import("sio");
const pg = @import("sa_pg.zig");
const policy = @import("sa_policy.zig");

pub fn main(init: std.process.Init) !void {
    var it = std.process.Args.Iterator.init(init.minimal.args);
    defer it.deinit();
    _ = it.next();
    const port = try std.fmt.parseInt(u16, it.next() orelse return error.Port, 10);
    const ca_path = it.next() orelse return error.Anchor;
    const scenario = it.next() orelse return error.Scenario;
    const a = std.heap.page_allocator;
    const root = try sio.cwd().readFileAlloc(a, ca_path, 65536);
    defer a.free(root);
    var buf: [160]u8 = undefined;
    const rules = if (std.mem.eql(u8, scenario, "deny"))
        "{\"permissions\":{\"net\":{\"mode\":\"deny\"}}}"
    else
        try std.fmt.bufPrint(&buf, "{{\"permissions\":{{\"net\":{{\"mode\":\"allow-list\",\"allow\":[\"connect:localhost:{d}\"]}}}}}}", .{port});
    var ctx = policy.PolicyContext.init(a, 12, try policy.parsePolicyJson(a, rules));
    defer ctx.deinit(a);
    policy.installContext(&ctx);
    defer policy.clearContext();
    const host = "localhost";
    const user = "alice";
    const db = "orders";
    var legacy: u64 = 99;
    if (pg.sa_pg_connect(host.ptr, host.len, port, user.ptr, user.len, null, 0, db.ptr, db.len, 5000, 1, &legacy) != pg.ERR_UNSUPPORTED or legacy != 0) return error.LegacyChanged;
    const id = pg.connectVerified(host, port, user, "wonderland", db, 5000, root) catch |err| {
        if (std.mem.eql(u8, scenario, "deny") and err == error.PermissionDenied) return;
        if (std.mem.eql(u8, scenario, "no-tls") and err == error.Unsupported) return;
        if (std.mem.eql(u8, scenario, "name") and err == error.CertificateHostMismatch) return;
        if (std.mem.eql(u8, scenario, "trust") and err == error.TlsCertificateNotVerified) return;
        return err;
    };
    defer _ = pg.sa_pg_close(id);
    if (!std.mem.eql(u8, scenario, "verified")) return error.UnexpectedAdmission;
    const conn = pg.lookupConn(id) orelse return error.MissingHandle;
    const secure = conn.verified orelse return error.Unverified;
    if (!std.mem.allEqual(u8, &secure.plain_out, 0)) return error.ScratchNotCleared;
    const sql = "SELECT 420";
    if (pg.sa_pg_exec(id, sql.ptr, sql.len) != pg.OK) return error.Query;
    var count: u64 = 0;
    var result: i64 = 0;
    if (pg.sa_pg_result_rows(id, &count) != pg.OK or count != 1 or
        pg.sa_pg_cell_i64(id, 0, 0, &result) != pg.OK or result != 420) return error.Result;
}
