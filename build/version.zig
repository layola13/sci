const std = @import("std");

/// Short HEAD commit (e.g. "aab97520"), for the §7.3 commit stamp.
/// Returns null when git is missing, the tree is not a repo, or the
/// command fails; the caller falls back to a build timestamp + warning.
pub fn shortHeadCommit(allocator: std.mem.Allocator, io: std.Io, cwd: []const u8) ?[]const u8 {
    const argv = [_][]const u8{ "git", "rev-parse", "--short", "HEAD" };
    const result = std.process.run(allocator, io, .{
        .argv = argv[0..],
        .cwd = .{ .path = cwd },
    }) catch return null;
    defer allocator.free(result.stderr);

    switch (result.term) {
        .exited => |code| if (code != 0) {
            allocator.free(result.stdout);
            return null;
        },
        else => {
            allocator.free(result.stdout);
            return null;
        },
    }

    const trimmed = std.mem.trim(u8, result.stdout, " \t\r\n");
    if (trimmed.len == 0) {
        allocator.free(result.stdout);
        return null;
    }
    const owned = allocator.dupe(u8, trimmed) catch {
        allocator.free(result.stdout);
        return null;
    };
    allocator.free(result.stdout);
    return owned;
}

/// Compose the toolchain version string: "<tag>-<short-commit>".
/// A leading 'v' on the tag is stripped so the form matches the
/// install.sh convention ("0.1.8-<commit>"). With no commit (no git),
/// falls back to "<tag>-ts-<unix seconds>" and the caller prints a
/// warning; the stamp then rolls per build, which is the safe direction.
pub fn composeVersion(allocator: std.mem.Allocator, tag: []const u8, commit: ?[]const u8, now_seconds: i64) ![]u8 {
    const body = if (tag.len > 1 and tag[0] == 'v') tag[1..] else tag;
    if (commit) |c| {
        return std.fmt.allocPrint(allocator, "{s}-{s}", .{ body, c });
    }
    return std.fmt.allocPrint(allocator, "{s}-ts-{d}", .{ body, now_seconds });
}

pub fn latestGitTag(allocator: std.mem.Allocator, io: std.Io) ?[]const u8 {
    const argv = [_][]const u8{ "git", "tag", "--sort=-v:refname" };
    const result = std.process.run(allocator, io, .{
        .argv = argv[0..],
    }) catch return null;
    defer allocator.free(result.stderr);

    switch (result.term) {
        .exited => |code| if (code != 0) {
            allocator.free(result.stdout);
            return null;
        },
        else => {
            allocator.free(result.stdout);
            return null;
        },
    }

    const trimmed = std.mem.trim(u8, result.stdout, " \t\r\n");
    if (trimmed.len == 0) {
        allocator.free(result.stdout);
        return null;
    }
    // Skip non-release tags (e.g. zig-0.14.1-freebsd toolchain assets):
    // the embedded version must be a numeric release like 0.1.6.
    var it = std.mem.splitScalar(u8, trimmed, '\n');
    while (it.next()) |line| {
        const tag = std.mem.trim(u8, line, " \t\r");
        if (tag.len == 0) continue;
        const body = if (tag[0] == 'v' and tag.len > 1) tag[1..] else tag;
        if (body.len == 0) continue;
        if (body[0] < '0' or body[0] > '9') continue;
        const owned = allocator.dupe(u8, tag) catch {
            allocator.free(result.stdout);
            return null;
        };
        allocator.free(result.stdout);
        return owned;
    }
    allocator.free(result.stdout);
    return null;
}

test "composeVersion qualifies the tag with the commit" {
    const allocator = std.testing.allocator;
    const v = try composeVersion(allocator, "0.1.10", "aab97520", 1796436000);
    defer allocator.free(v);
    try std.testing.expectEqualStrings("0.1.10-aab97520", v);

    const v2 = try composeVersion(allocator, "v0.1.10", "aab97520", 1796436000);
    defer allocator.free(v2);
    try std.testing.expectEqualStrings("0.1.10-aab97520", v2);

    const v3 = try composeVersion(allocator, "0.1.10", null, 1796436000);
    defer allocator.free(v3);
    try std.testing.expectEqualStrings("0.1.10-ts-1796436000", v3);

    const v4 = try composeVersion(allocator, "0.1.10", "deadbeef", 1796436000);
    defer allocator.free(v4);
    try std.testing.expect(!std.mem.eql(u8, v, v4));
}
