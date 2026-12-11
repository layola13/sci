// Normal owned fixtures only. Run this entry point with the named sio module.
const std = @import("std");
const sio = @import("sio");
const br = @import("plugins/broker.zig");
const types = @import("plugins/plugin_types.zig");
const runtime = @import("plugins/broker_runtime.zig");
fn read(b: *types.RuntimeBroker, name: []const u8, output: []u8, len: *usize) u32 {
    const req = br.BrokerFsReadRequest{ .path_ptr = name.ptr, .path_len = name.len, .value_ptr = output.ptr, .value_cap = output.len };
    var resp = br.BrokerFsReadResponse{ .value_len = 87 };
    const status = runtime.runtimeBrokerCall(b, @intFromEnum(br.BrokerOp.project_read_leaf), &req, &resp);
    len.* = resp.value_len;
    return status;
}
test "project leaf content uses both grants and the live directory object" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var base: sio.Dir = .{ .inner = tmp.dir };
    try base.makeDir("work");
    try base.writeFile(.{ .sub_path = "work/Orders.sadb-schema", .data = "orders original" });
    try base.writeFile(.{ .sub_path = "work/Notes", .data = "private" });
    const path = try base.realpathAlloc(a, "work");
    defer a.free(path);
    var auth = try types.RuntimeHostAuthorization.init(a, .{ .project_root = path, .allow_read = &.{"$PROJECT/Orders.sadb-schema"} });
    defer auth.deinit(a);
    var policy: types.RuntimePermissionPolicy = .{};
    defer policy.deinit(a);
    var broker = types.RuntimeBroker{ .allocator = a, .policy = &policy, .authorization = &auth };
    var buf: [32]u8 = undefined;
    @memset(&buf, '!');
    var len: usize = 99;
    // No manifest grant: no contents, no output modification.
    try std.testing.expectEqual(@intFromEnum(br.BrokerStatus.denied), read(&broker, "Orders.sadb-schema", &buf, &len));
    try std.testing.expectEqual(@as(usize, 0), len);
    try std.testing.expectEqual(@as(u8, '!'), buf[0]);
    try policy.fs_permissions.append(a, .{ .op = .read, .path = try a.dupe(u8, "$PROJECT/**") });
    try std.testing.expectEqual(@intFromEnum(br.BrokerStatus.denied), read(&broker, "Notes", &buf, &len));
    try std.testing.expectEqual(@as(usize, 0), len);
    try std.testing.expectEqual(@as(u8, '!'), buf[0]);
    try std.testing.expectEqual(@intFromEnum(br.BrokerStatus.insufficient_buffer), read(&broker, "Orders.sadb-schema", buf[0..2], &len));
    try std.testing.expectEqual(@as(usize, 15), len);
    try std.testing.expectEqual(@as(u8, '!'), buf[0]);
    // Harmless project relocation. A namesake directory is a different object.
    try base.rename("work", base, "archived");
    try base.makeDir("work");
    try base.writeFile(.{ .sub_path = "work/Orders.sadb-schema", .data = "other project" });
    try std.testing.expectEqual(@intFromEnum(br.BrokerStatus.ok), read(&broker, "Orders.sadb-schema", &buf, &len));
    try std.testing.expectEqualStrings("orders original", buf[0..len]);
    auth.project_root_object.close();
    try std.testing.expectEqual(@intFromEnum(br.BrokerStatus.denied), read(&broker, "Orders.sadb-schema", &buf, &len));
    try std.testing.expectEqual(@as(usize, 0), len);
}
