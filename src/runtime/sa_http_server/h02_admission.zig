const std = @import("std");

/// Only mixed polls need coordination. Alternate which class gets first
/// choice so continuous keep-alive traffic cannot exclude new clients, or
/// a stream of arrivals exclude existing clients. A stale first choice
/// still falls through to the other class.
pub const Admission = struct {
    turn: std.atomic.Value(u32) = .init(0),

    pub fn freshFirst(self: *Admission, listener: bool, recycled: bool) bool {
        if (!listener or !recycled) return false;
        return (self.turn.fetchAdd(1, .monotonic) & 1) == 0;
    }
};

test "alternate contested admissions without consuming turns for single-class polls" {
    var a: Admission = .{};
    try std.testing.expect(a.freshFirst(true, true));
    try std.testing.expect(!a.freshFirst(true, false));
    try std.testing.expect(!a.freshFirst(false, true));
    try std.testing.expect(!a.freshFirst(true, true));
    try std.testing.expect(a.freshFirst(true, true));
}
