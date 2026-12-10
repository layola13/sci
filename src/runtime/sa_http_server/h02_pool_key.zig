const std = @import("std");

/// Caller holds recycled_mutex. A snapshot keeps the address for comparison
/// only; only a live pointer from the protected pool is dereferenced.
pub fn findCurrent(comptime T: type, live: []const *T, hint: usize, saved: *T, generation: u64) ?*T {
    if (hint < live.len and live[hint] == saved) {
        return if (live[hint].pool_generation == generation) live[hint] else null;
    }
    for (live) |item| {
        if (item == saved) return if (item.pool_generation == generation) item else null;
    }
    return null;
}

test "poll result follows a live pool entry across reorder, not its former slot" {
    const Entry = struct { pool_generation: u64 };
    var first: Entry = .{ .pool_generation = 4 };
    var second: Entry = .{ .pool_generation = 5 };
    const swapped = [_]*Entry{ &second, &first };
    try std.testing.expectEqual(&first, findCurrent(Entry, &swapped, 0, &first, 4).?);
    try std.testing.expect(findCurrent(Entry, swapped[0..1], 0, &first, 4) == null);
    first.pool_generation = 6;
    try std.testing.expect(findCurrent(Entry, &swapped, 1, &first, 4) == null);
    try std.testing.expectEqual(&first, findCurrent(Entry, &swapped, 1, &first, 6).?);
}
