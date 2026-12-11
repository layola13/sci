//! A structural hint, not permission, checksum verification or replay. The
//! writer revalidates BOTH complete slices under its pinned exclusive lock.
const std = @import("std");
const Frame = struct { p: []const u8, next: usize };
fn frame(data: []const u8, at: usize) ?Frame {
    if (at > data.len or data.len - at < 13) return null;
    const n: usize = std.mem.readInt(u32, data[at..][0..4], .little);
    if (n == 0 or n > data.len - at - 12) return null;
    return .{ .p = data[at + 4 ..][0..n], .next = at + n + 12 };
}
fn begin(p: []const u8) ?u64 {
    if (p.len != 17 or p[0] != 1) return null;
    return std.mem.readInt(u64, p[9..17], .little);
}
pub const Candidate = struct { start_rows: u64, start_epoch: u64, offset: usize };
pub fn olderPrefix(raw: []const u8, published_epoch: u64) !?Candidate {
    const head = frame(raw, 0) orelse return null;
    const e = begin(head.p) orelse return null;
    if (e >= published_epoch) return null;
    const row = frame(raw, head.next) orelse return error.Unsupported;
    if (row.p.len < 10 or row.p[0] != 2 or row.p[1] != 1) return error.Unsupported;
    const first = std.mem.readInt(u64, row.p[2..10], .little);
    var offset = row.next;
    while (offset < raw.len) {
        const next = frame(raw, offset) orelse return error.Unsupported;
        if (begin(next.p)) |base| if (base >= published_epoch) break;
        offset = next.next;
    }
    return .{ .start_rows = first, .start_epoch = e, .offset = offset };
}
