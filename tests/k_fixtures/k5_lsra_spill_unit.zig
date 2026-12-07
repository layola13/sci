const std = @import("std");
const lsra = @import("lsra");

// SEG-98 K5 fixture: six concurrent scalar intervals over the five-register
// scratch pool. Straight-line only: no call, no EXPAND, no branch. The
// farthest-next-use victim must lose its register assignment when spilled;
// mod.zig:140-143 only clears `owner`, leaving `slot_reg[victim]` pointing at
// the register now owned by the new interval.
test "K5: a spilled interval does not keep its register assignment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const ivs = try a.alloc(lsra.Interval, 6);
    const uses = try a.alloc([]const usize, 6);
    for (ivs, 0..) |*iv, i| {
        iv.* = .{ .first = 0, .last = 10 };
        const u = try a.alloc(usize, 1);
        u[0] = 10;
        uses[i] = u;
    }

    const res = (try lsra.allocate(a, ivs, uses, true)).?;
    defer lsra.deinit(a, res);

    try std.testing.expectEqual(@as(usize, 1), res.spills);
    // The victim (slot 0, first in scan order) must be on the slot path.
    try std.testing.expect(res.slot_reg[0] == null);
}
