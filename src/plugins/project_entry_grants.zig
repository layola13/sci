//! Caller authority over a single named entry of its bound project directory.
//! Neither dev mode, write access nor a plugin manifest creates these grants.
const std = @import("std");

pub const Op = enum { create, delete };
pub const Entry = struct { op: Op, leaf: []const u8 };
pub const Set = struct {
    entries: std.ArrayList(Entry) = .empty,

    pub fn deinit(self: *Set, a: std.mem.Allocator) void {
        for (self.entries.items) |entry| a.free(entry.leaf);
        self.entries.deinit(a);
        self.* = .{};
    }
    pub fn permits(self: *const Set, op: Op, leaf: []const u8) bool {
        for (self.entries.items) |entry| {
            if (entry.op == op and std.mem.eql(u8, entry.leaf, leaf)) return true;
        }
        return false;
    }
    pub fn add(self: *Set, a: std.mem.Allocator, op: Op, leaf: []const u8) !void {
        if (leaf.len == 0 or leaf.len > 255 or std.mem.eql(u8, leaf, ".") or std.mem.eql(u8, leaf, "..")) return error.InvalidArgument;
        for (leaf) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-' and c != '.') return error.InvalidArgument;
        if (self.permits(op, leaf)) return;
        if (self.entries.items.len >= 64) return error.InvalidArgument;
        const copy = try a.dupe(u8, leaf);
        errdefer a.free(copy);
        try self.entries.append(a, .{ .op = op, .leaf = copy });
    }
    /// Only exact project-entry options. No bare switch, global grant or pattern.
    pub fn parseOption(self: *Set, a: std.mem.Allocator, arg: []const u8) !bool {
        inline for (.{ .{ "--allow-create", Op.create }, .{ "--allow-delete", Op.delete } }) |v| {
            if (std.mem.eql(u8, arg, v[0])) return error.InvalidArgument;
            if (std.mem.startsWith(u8, arg, v[0] ++ "=")) {
                const prefix = v[0] ++ "=$PROJECT/";
                if (!std.mem.startsWith(u8, arg, prefix)) return error.InvalidArgument;
                try self.add(a, v[1], arg[prefix.len..]);
                return true;
            }
        }
        return false;
    }
};

test "project entry grants separate exact create and replacement authority" {
    const t = std.testing;
    var s: Set = .{};
    defer s.deinit(t.allocator);
    try t.expect(!(try s.parseOption(t.allocator, "--allow-write")));
    try t.expect(try s.parseOption(t.allocator, "--allow-create=$PROJECT/Orders.sai"));
    try t.expect(try s.parseOption(t.allocator, "--allow-create=$PROJECT/Orders.sai"));
    try t.expect(s.permits(.create, "Orders.sai"));
    try t.expect(!s.permits(.delete, "Orders.sai"));
    try t.expect(!s.permits(.create, "Totals.sai"));
    try t.expect(try s.parseOption(t.allocator, "--allow-delete=$PROJECT/Totals.sai"));
    try t.expect(!s.permits(.delete, "Orders.sai"));
    try t.expect(s.permits(.delete, "Totals.sai"));
    try t.expectEqual(@as(usize, 2), s.entries.items.len);
}

test "project entry options require a bounded exact leaf" {
    const t = std.testing;
    var s: Set = .{};
    defer s.deinit(t.allocator);
    for ([_][]const u8{ "--allow-create", "--allow-delete", "--allow-create=$PROJECT/", "--allow-create=$PROJECT/*", "--allow-delete=$PROJECT/sub/Orders.sai" }) |arg|
        try t.expectError(error.InvalidArgument, s.parseOption(t.allocator, arg));
    try t.expectEqual(@as(usize, 0), s.entries.items.len);
    for (0..64) |i| {
        var buf: [32]u8 = undefined;
        try s.add(t.allocator, .create, try std.fmt.bufPrint(&buf, "Orders{d}.sai", .{i}));
    }
    try s.add(t.allocator, .create, "Orders0.sai");
    try t.expectError(error.InvalidArgument, s.add(t.allocator, .delete, "Orders0.sai"));
    try t.expect(s.permits(.create, "Orders0.sai"));
    try t.expect(!s.permits(.delete, "Orders0.sai"));
}
