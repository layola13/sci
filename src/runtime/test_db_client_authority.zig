//! No server, DNS, confidential values or socket needed for these contracts.
const std = @import("std");
const policy = @import("sa_policy.zig");
const gate = @import("db_client_net.zig");
const pg = @import("sa_pg.zig");
const mysql = @import("sa_mysql_client.zig");

test "SQL client preflight checks the real host context and exact connect endpoint" {
    const a = std.testing.allocator;
    const old = policy.active_context;
    defer if (old) |previous| policy.installContext(previous) else policy.clearContext();
    policy.clearContext();
    try std.testing.expect(!gate.allowsConnect("127.0.0.1", 5432));

    const spec = try policy.parsePolicyJson(a,
        \\{"permissions":{"net":{"mode":"allow-list","allow":["connect:127.0.0.1:5432","listen:127.0.0.1:3306"]}}}
    );
    var ctx = policy.PolicyContext.init(a, 12, spec);
    defer ctx.deinit(a);
    policy.installContext(&ctx);
    try std.testing.expect(gate.allowsConnect("127.0.0.1", 5432));
    try std.testing.expect(!gate.allowsConnect("127.0.0.1", 3306));
    try std.testing.expect(!gate.allowsConnect("127.0.0.1", 5433));

    // Both real entrypoints must return a specific policy decision before
    // dialing. A transport/configuration refusal must leave the handle empty.
    var handle: u64 = 99;
    const host = "127.0.0.1";
    const user = "orders";
    const db = "business";
    const ps = pg.sa_pg_connect(host.ptr,host.len,5433,user.ptr,user.len,null,0,db.ptr,db.len,1000,0,&handle);
    try std.testing.expectEqual(pg.ERR_PERMISSION_DENIED, ps);
    try std.testing.expectEqual(@as(u64,0), handle);
    handle = 99;
    const ms = mysql.sa_mysql_connect(host.ptr,host.len,3306,user.ptr,user.len,null,0,db.ptr,db.len,&handle);
    try std.testing.expectEqual(mysql.SA_MYSQL_ERR_PERMISSION_DENIED, ms);
    try std.testing.expectEqual(@as(u64,0), handle);

    // This machine does not implement verified TLS. The allowed PG endpoint
    // and a secure MySQL request must not silently turn into plaintext.
    // Unsupported transport is configuration, not a failed dial: even a
    // one-use connect grant is left available to a supported operation.
    try ctx.mintToken(a, .net, "connect:127.0.0.1:3306", 1, 100);
    const tokens_before = ctx.tokens.items.len;
    handle = 99;
    try std.testing.expectEqual(pg.ERR_UNSUPPORTED, pg.sa_pg_connect(host.ptr,host.len,5432,user.ptr,user.len,null,0,db.ptr,db.len,1000,1,&handle));
    try std.testing.expectEqual(@as(u64,0), handle);
    handle = 99;
    try std.testing.expectEqual(mysql.SA_MYSQL_ERR_UNSUPPORTED_TRANSPORT, mysql.sa_mysql_connect_with_transport(host.ptr,host.len,3306,user.ptr,user.len,null,0,db.ptr,db.len,1,&handle));
    try std.testing.expectEqual(@as(u64,0), handle);
    try std.testing.expectEqual(tokens_before, ctx.tokens.items.len);
}
