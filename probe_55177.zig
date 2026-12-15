// muse 55177 path-normalization probe. Compiles against both the
// pre-fix tree (fsListAllowsFor absent: falls back to the raw byte
// prefix matcher for every case) and the post-fix tree (explicit
// windows/POSIX semantics variant), so fail-before and pass-after run
// the identical case table.
const std = @import("std");
const sa_policy = @import("src/runtime/sa_policy.zig");

const Case = struct {
    label: []const u8,
    entry: []const u8,
    path: []const u8,
    windows: bool,
    expected: bool,
    subset: bool = false,
    residual: bool = false,
};

const cases = [_]Case{
    // POSIX controls and dot segments
    .{ .label = "posix plain child", .entry = "/srv/data", .path = "/srv/data/file", .windows = false, .expected = true },
    .{ .label = "posix dotdot escape", .entry = "/srv/data", .path = "/srv/data/../secret", .windows = false, .expected = false },
    .{ .label = "posix dotdot deep escape", .entry = "/srv/data", .path = "/srv/data/sub/../../secret", .windows = false, .expected = false },
    .{ .label = "posix dotdot stays inside", .entry = "/srv/data", .path = "/srv/data/sub/../file", .windows = false, .expected = true },
    .{ .label = "posix entry trailing slash", .entry = "/srv/data/", .path = "/srv/data/file", .windows = false, .expected = true },
    .{ .label = "posix path trailing slash", .entry = "/srv/data", .path = "/srv/data/", .windows = false, .expected = true },
    .{ .label = "posix double slash", .entry = "/srv/data", .path = "/srv//data//file", .windows = false, .expected = true },
    .{ .label = "posix dot segment before", .entry = "/srv/data", .path = "/srv/./data/file", .windows = false, .expected = true },
    .{ .label = "posix dot segment inside", .entry = "/srv/data", .path = "/srv/data/./file", .windows = false, .expected = true },
    .{ .label = "posix case sensitive", .entry = "/srv/data", .path = "/SRV/DATA/file", .windows = false, .expected = false },
    .{ .label = "posix backslash is filename char", .entry = "/srv/data", .path = "/srv/data\\file", .windows = false, .expected = false },
    .{ .label = "posix prefix boundary", .entry = "/srv/data", .path = "/srv/database/file", .windows = false, .expected = false },
    .{ .label = "posix relative child", .entry = "data", .path = "data/file", .windows = false, .expected = true },
    .{ .label = "posix relative dotdot escape", .entry = "data", .path = "data/../secret", .windows = false, .expected = false },
    .{ .label = "posix relative dot prefix", .entry = "data", .path = "./data/file", .windows = false, .expected = true },
    .{ .label = "posix relative leading dotdot", .entry = "data", .path = "../data/file", .windows = false, .expected = false },
    .{ .label = "posix root entry", .entry = "/", .path = "/etc/passwd", .windows = false, .expected = true },
    .{ .label = "posix root entry vs relative", .entry = "/", .path = "../etc/passwd", .windows = false, .expected = false },
    .{ .label = "posix empty entry grants nothing", .entry = "", .path = "/etc/passwd", .windows = false, .expected = false },
    .{ .label = "posix empty path", .entry = "/srv/data", .path = "", .windows = false, .expected = false },
    .{ .label = "posix dotdot above root clamps", .entry = "/srv/data", .path = "/../srv/data/file", .windows = false, .expected = true },
    .{ .label = "posix entry dotdot resolves", .entry = "/srv/data/..", .path = "/srv/secret", .windows = false, .expected = true },
    .{ .label = "posix symlink lexical only (residual)", .entry = "/srv/data", .path = "/srv/data/link/secret", .windows = false, .expected = true, .residual = true },
    // Narrowing / subset derivation
    .{ .label = "subset child inside", .entry = "/srv/data", .path = "/srv/data/inbox", .windows = false, .expected = true, .subset = true },
    .{ .label = "subset dotdot widening", .entry = "/srv/data", .path = "/srv/data/../secret", .windows = false, .expected = false, .subset = true },
    .{ .label = "subset dot form inside", .entry = "/srv/data", .path = "/srv/./data/inbox", .windows = false, .expected = true, .subset = true },
    // Windows semantics
    .{ .label = "win backslash child", .entry = "C:\\data", .path = "C:\\data\\file", .windows = true, .expected = true },
    .{ .label = "win mixed separators", .entry = "C:/data", .path = "C:\\data\\file", .windows = true, .expected = true },
    .{ .label = "win case and drive fold", .entry = "C:\\data", .path = "c:/DATA/File", .windows = true, .expected = true },
    .{ .label = "win dotdot escape", .entry = "C:/data", .path = "C:/data/../secret", .windows = true, .expected = false },
    .{ .label = "win dotdot backslash escape", .entry = "C:\\data", .path = "C:\\data\\..\\secret", .windows = true, .expected = false },
    .{ .label = "win other drive", .entry = "C:\\data", .path = "D:\\data\\file", .windows = true, .expected = false },
    .{ .label = "win drive root entry", .entry = "C:\\", .path = "c:\\windows\\file", .windows = true, .expected = true },
    .{ .label = "win unc child", .entry = "\\\\server\\share\\data", .path = "\\\\server\\share\\data\\file", .windows = true, .expected = true },
    .{ .label = "win unc slash and case form", .entry = "//server/share/data", .path = "\\\\SERVER\\SHARE\\data\\file", .windows = true, .expected = true },
    .{ .label = "win unc dotdot escape", .entry = "\\\\server\\share\\data", .path = "\\\\server\\share\\data\\..\\secret", .windows = true, .expected = false },
    .{ .label = "win unc other share", .entry = "\\\\server\\share\\data", .path = "\\\\server\\other\\data\\file", .windows = true, .expected = false },
    .{ .label = "win drive-relative vs absolute", .entry = "C:\\data", .path = "C:data\\file", .windows = true, .expected = false },
    .{ .label = "win drive-relative child", .entry = "C:data", .path = "c:data\\file", .windows = true, .expected = true },
    .{ .label = "win root-relative vs drive", .entry = "C:\\data", .path = "\\data\\file", .windows = true, .expected = false },
    .{ .label = "win root-relative child", .entry = "\\data", .path = "/data/file", .windows = true, .expected = true },
    .{ .label = "win verbatim drive prefix", .entry = "C:\\data", .path = "\\\\?\\C:\\data\\file", .windows = true, .expected = true },
    .{ .label = "win verbatim unc prefix", .entry = "\\\\server\\share\\data", .path = "\\\\?\\UNC\\server\\share\\data\\file", .windows = true, .expected = true },
    .{ .label = "win device namespace no match", .entry = "C:\\data", .path = "\\\\.\\C:\\data\\file", .windows = true, .expected = false },
    .{ .label = "win trailing slash entry", .entry = "C:\\data\\", .path = "C:\\data\\file", .windows = true, .expected = true },
    .{ .label = "win subset dotdot widening", .entry = "C:\\data", .path = "C:\\data\\..\\secret", .windows = true, .expected = false, .subset = true },
};

fn runCase(c: Case) bool {
    if (c.subset) {
        if (@hasDecl(sa_policy, "fsEntriesSubsetFor")) {
            return sa_policy.fsEntriesSubsetFor(&.{c.path}, &.{c.entry}, c.windows);
        }
        return sa_policy.fsEntriesSubset(&.{c.path}, &.{c.entry});
    }
    if (@hasDecl(sa_policy, "fsListAllowsFor")) {
        return sa_policy.fsListAllowsFor(&.{c.entry}, c.path, c.windows);
    }
    return sa_policy.fsListAllows(&.{c.entry}, c.path);
}

pub fn main() void {
    var fails: usize = 0;
    var residual: usize = 0;
    for (cases) |c| {
        const actual = runCase(c);
        const ok = actual == c.expected;
        if (c.residual) residual += 1;
        if (!ok) fails += 1;
        std.debug.print("{s} [{s}] entry={s} path={s} windows={} expected={} actual={}\n", .{
            if (ok) "OK  " else "FAIL",
            c.label,
            c.entry,
            c.path,
            c.windows,
            c.expected,
            actual,
        });
    }
    std.debug.print("cases={d} fails={d} residual={d}\n", .{ cases.len, fails, residual });
    if (fails != 0) std.process.exit(1);
    std.debug.print("PROBE PASS\n", .{});
}
