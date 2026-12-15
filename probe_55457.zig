// muse 55457 probe: metadata-surface bound-object acquisition
// (parent fd + leaf name / object identity). Compiles against the
// pre-fix tree (bound metadata entries absent: helpers reproduce
// current entry behaviour, lexical gate + ambient operation, so
// symlink metadata escapes are demonstrated) and the post-fix tree
// (helpers call the bound layer), so fail-before / pass-after
// share one table.
const std = @import("std");
const builtin = @import("builtin");
const sa_policy = @import("src/runtime/sa_policy.zig");
const scope = @import("src/runtime/sa_std/fs_read_scope.zig");
const linux = std.os.linux;

var fails: usize = 0;
var total: usize = 0;

fn expect(label: []const u8, got: bool) void {
    total += 1;
    if (!got) {
        fails += 1;
        std.debug.print("FAIL {s}\n", .{label});
    } else {
        std.debug.print("ok   {s}\n", .{label});
    }
}

const base = "/media/vdb/ruili/55457/probe-fs";
const grant = base ++ "/grant";
const outside = base ++ "/outside";
const secret = outside ++ "/secret.txt";

fn dupeList(a: std.mem.Allocator, items: []const []const u8) ![][]u8 {
    const out = try a.alloc([]u8, items.len);
    for (items, 0..) |s, i| out[i] = try a.dupe(u8, s);
    return out;
}

fn makeCtx(a: std.mem.Allocator, read: []const []const u8, write: []const []const u8) !*sa_policy.PolicyContext {
    const ctx = try a.create(sa_policy.PolicyContext);
    ctx.* = sa_policy.PolicyContext.init(a, 1, .{ .fs = .{
        .mode = .allow_list,
        .read = try dupeList(a, read),
        .write = try dupeList(a, write),
    } });
    try scope.install(a, ctx);
    return ctx;
}

// Host-side ambient helpers (probe setup / verification only).
fn zpath(a: std.mem.Allocator, path: []const u8) [:0]u8 {
    return a.dupeSentinel(u8, path, 0) catch unreachable;
}

fn ambientStatx(a: std.mem.Allocator, path: []const u8) ?linux.Statx {
    var st: linux.Statx = undefined;
    const rc = linux.statx(linux.AT.FDCWD, zpath(a, path).ptr, linux.AT.SYMLINK_NOFOLLOW, linux.STATX.BASIC_STATS, &st);
    if (linux.errno(rc) != .SUCCESS) return null;
    return st;
}

fn modeOf(a: std.mem.Allocator, path: []const u8) u32 {
    const st = ambientStatx(a, path) orelse return 0;
    return st.mode & 0o7777;
}

fn uidOf(a: std.mem.Allocator, path: []const u8) u32 {
    const st = ambientStatx(a, path) orelse return 999999;
    return st.uid;
}

fn mtimeOf(a: std.mem.Allocator, path: []const u8) i64 {
    const st = ambientStatx(a, path) orelse return -1;
    return st.mtime.sec;
}

fn setModeAmbient(a: std.mem.Allocator, path: []const u8, mode: u32) void {
    _ = linux.fchmodat(linux.AT.FDCWD, zpath(a, path).ptr, @intCast(mode));
}

fn setUidAmbient(a: std.mem.Allocator, path: []const u8, uid: u32, nofollow: bool) void {
    _ = linux.syscall5(.fchownat, @as(usize, @bitCast(@as(isize, linux.AT.FDCWD))), @intFromPtr(zpath(a, path).ptr), uid, @as(u32, 0xffffffff), if (nofollow) linux.AT.SYMLINK_NOFOLLOW else 0);
}

fn setTimesAmbient(a: std.mem.Allocator, path: []const u8, sec: i64) void {
    const times = [2]linux.timespec{ .{ .sec = sec, .nsec = 0 }, .{ .sec = sec, .nsec = 0 } };
    _ = linux.utimensat(linux.AT.FDCWD, zpath(a, path).ptr, &times, 0);
}

fn kindName(mode: u16) []const u8 {
    return switch (mode & 0o170000) {
        0o100000 => "file",
        0o040000 => "dir",
        0o120000 => "link",
        0o010000 => "fifo",
        else => "other",
    };
}

fn errName(result: anytype) []const u8 {
    result catch |err| return @errorName(err);
    return "ok";
}

// Surface under test. Pre-fix fallbacks reproduce current entry
// behaviour (lexical gate + ambient path operation).
fn metadataOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, rl: []const []const u8, path: []const u8) []const u8 {
    if (@hasDecl(scope, "metadataBound")) {
        const st = scope.metadataBound(a, ctx, path) catch |err| return @errorName(err);
        return std.fmt.allocPrint(a, "ok:{s}:{d}", .{ kindName(st.mode), st.size }) catch "OutOfMemory";
    }
    if (!sa_policy.fsListAllows(rl, path)) return "PolicyDenied";
    var st: linux.Statx = undefined;
    const rc = linux.statx(linux.AT.FDCWD, zpath(a, path).ptr, linux.AT.SYMLINK_NOFOLLOW, linux.STATX.BASIC_STATS, &st);
    return switch (linux.errno(rc)) {
        .SUCCESS => std.fmt.allocPrint(a, "ok:{s}:{d}", .{ kindName(st.mode), st.size }) catch "OutOfMemory",
        .NOENT => "FileNotFound",
        .NOTDIR => "NotDir",
        else => "StatFailed",
    };
}

fn chmodOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, path: []const u8, mode: u32) []const u8 {
    if (@hasDecl(scope, "chmodBound")) {
        return errName(scope.chmodBound(a, ctx, path, mode));
    }
    if (!sa_policy.fsListAllows(wl, path)) return "PolicyDenied";
    const rc = linux.fchmodat(linux.AT.FDCWD, zpath(a, path).ptr, @intCast(mode));
    return switch (linux.errno(rc)) {
        .SUCCESS => "ok",
        .NOENT => "FileNotFound",
        .NOTDIR => "NotDir",
        else => "ChmodFailed",
    };
}

fn utimensOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, path: []const u8, sec: i64) []const u8 {
    const times = [2]std.posix.timespec{ .{ .sec = sec, .nsec = 0 }, .{ .sec = sec, .nsec = 0 } };
    if (@hasDecl(scope, "utimensBound")) {
        return errName(scope.utimensBound(a, ctx, path, &times));
    }
    if (!sa_policy.fsListAllows(wl, path)) return "PolicyDenied";
    // Current entry: ambient read-only open (follows links) + futimens.
    const rc = linux.open(zpath(a, path).ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true }, 0);
    switch (linux.errno(rc)) {
        .SUCCESS => {},
        .NOENT => return "FileNotFound",
        .NOTDIR => return "NotDir",
        else => return "OpenFailed",
    }
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    const ltimes = [2]linux.timespec{ .{ .sec = sec, .nsec = 0 }, .{ .sec = sec, .nsec = 0 } };
    const rc2 = linux.futimens(fd, &ltimes);
    return switch (linux.errno(rc2)) {
        .SUCCESS => "ok",
        else => "UtimensFailed",
    };
}

fn chownOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, path: []const u8, uid: u32, nofollow: bool) []const u8 {
    if (@hasDecl(scope, "chownBound")) {
        return errName(scope.chownBound(a, ctx, path, uid, 0xffffffff, nofollow));
    }
    if (!sa_policy.fsListAllows(wl, path)) return "PolicyDenied";
    const rc = linux.syscall5(.fchownat, @as(usize, @bitCast(@as(isize, linux.AT.FDCWD))), @intFromPtr(zpath(a, path).ptr), uid, @as(u32, 0xffffffff), if (nofollow) linux.AT.SYMLINK_NOFOLLOW else 0);
    return switch (linux.errno(rc)) {
        .SUCCESS => "ok",
        .NOENT => "FileNotFound",
        .NOTDIR => "NotDir",
        else => "ChownFailed",
    };
}

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const a = arena.allocator();
    if (builtin.os.tag != .linux) {
        std.debug.print("probe skipped (non-linux)\n", .{});
        return;
    }
    // Tree prepared by the segment shell script:
    // grant/{file.txt=hello,sub/inner.txt=inner,exact.txt=exact,
    //        link->../outside,linkfile->../outside/secret.txt,
    //        innerlink->sub,hard.txt(hardlink outside/secret.txt),
    //        pipe(fifo)} outside/{secret.txt=secret,sub2/}
    // rootlink->grant. Mutating escape cases reset the outside file.
    const ctx = try makeCtx(a, &.{grant}, &.{grant});
    const rl = [_][]const u8{grant};
    const wl = [_][]const u8{grant};
    const eq = std.mem.eql;

    // metadata read: legitimate in-grant objects, leaf link itself.
    expect("metadata grant file ok", eq(u8, metadataOp(a, ctx, &rl, grant ++ "/file.txt"), "ok:file:5"));
    expect("metadata grant sub file ok", eq(u8, metadataOp(a, ctx, &rl, grant ++ "/sub/inner.txt"), "ok:file:5"));
    expect("metadata grant root dir ok", std.mem.startsWith(u8, metadataOp(a, ctx, &rl, grant), "ok:dir:"));
    expect("metadata leaf link is link itself", std.mem.startsWith(u8, metadataOp(a, ctx, &rl, grant ++ "/linkfile"), "ok:link:"));
    expect("metadata dir link is link itself", std.mem.startsWith(u8, metadataOp(a, ctx, &rl, grant ++ "/link"), "ok:link:"));
    expect("metadata fifo ok", eq(u8, metadataOp(a, ctx, &rl, grant ++ "/pipe"), "ok:fifo:0"));
    expect("metadata hardlink boundary ok (registered)", eq(u8, metadataOp(a, ctx, &rl, grant ++ "/hard.txt"), "ok:file:6"));
    // metadata read escapes.
    expect("metadata via dir link denied", eq(u8, metadataOp(a, ctx, &rl, grant ++ "/link/secret.txt"), "PolicyDenied"));
    expect("metadata via inner link denied (no_symlinks kept)", eq(u8, metadataOp(a, ctx, &rl, grant ++ "/innerlink/inner.txt"), "PolicyDenied"));
    expect("metadata outside direct denied", eq(u8, metadataOp(a, ctx, &rl, secret), "PolicyDenied"));
    expect("metadata missing FileNotFound", eq(u8, metadataOp(a, ctx, &rl, grant ++ "/nope.txt"), "FileNotFound"));

    // set_permissions: legitimate, then link escapes.
    setModeAmbient(a, grant ++ "/file.txt", 0o644);
    expect("chmod grant file ok", eq(u8, chmodOp(a, ctx, &wl, grant ++ "/file.txt", 0o600), "ok"));
    expect("chmod grant file mode applied", modeOf(a, grant ++ "/file.txt") == 0o600);
    setModeAmbient(a, grant ++ "/file.txt", 0o644);
    expect("chmod grant root dir ok", eq(u8, chmodOp(a, ctx, &wl, grant, 0o750), "ok"));
    expect("chmod grant root dir mode applied", modeOf(a, grant) == 0o750);
    setModeAmbient(a, grant, 0o755);
    setModeAmbient(a, secret, 0o644);
    expect("chmod leaf link denied", eq(u8, chmodOp(a, ctx, &wl, grant ++ "/linkfile", 0o777), "PolicyDenied"));
    expect("chmod leaf link outside untouched", modeOf(a, secret) == 0o644);
    expect("chmod via dir link denied", eq(u8, chmodOp(a, ctx, &wl, grant ++ "/link/secret.txt", 0o777), "PolicyDenied"));
    expect("chmod via dir link outside untouched", modeOf(a, secret) == 0o644);
    setModeAmbient(a, grant ++ "/sub/inner.txt", 0o644);
    expect("chmod via inner link denied", eq(u8, chmodOp(a, ctx, &wl, grant ++ "/innerlink/inner.txt", 0o777), "PolicyDenied"));
    expect("chmod via inner link untouched", modeOf(a, grant ++ "/sub/inner.txt") == 0o644);
    expect("chmod outside direct denied", eq(u8, chmodOp(a, ctx, &wl, secret, 0o777), "PolicyDenied"));
    expect("chmod missing FileNotFound", eq(u8, chmodOp(a, ctx, &wl, grant ++ "/nope.txt", 0o600), "FileNotFound"));
    expect("chmod fifo denied (type check)", eq(u8, chmodOp(a, ctx, &wl, grant ++ "/pipe", 0o600), "PolicyDenied"));
    setModeAmbient(a, secret, 0o644);
    expect("chmod hardlink boundary ok (registered)", eq(u8, chmodOp(a, ctx, &wl, grant ++ "/hard.txt", 0o640), "ok"));
    setModeAmbient(a, secret, 0o644);

    // set_times: legitimate, then link escapes.
    expect("utimens grant file ok", eq(u8, utimensOp(a, ctx, &wl, grant ++ "/file.txt", 1_000_000), "ok"));
    expect("utimens grant file mtime applied", mtimeOf(a, grant ++ "/file.txt") == 1_000_000);
    expect("utimens grant root dir ok", eq(u8, utimensOp(a, ctx, &wl, grant, 1_100_000), "ok"));
    setTimesAmbient(a, secret, 2_000_000);
    expect("utimens leaf link denied", eq(u8, utimensOp(a, ctx, &wl, grant ++ "/linkfile", 3_000_000), "PolicyDenied"));
    expect("utimens leaf link outside untouched", mtimeOf(a, secret) == 2_000_000);
    expect("utimens via dir link denied", eq(u8, utimensOp(a, ctx, &wl, grant ++ "/link/secret.txt", 3_000_000), "PolicyDenied"));
    expect("utimens via dir link outside untouched", mtimeOf(a, secret) == 2_000_000);
    setTimesAmbient(a, grant ++ "/sub/inner.txt", 2_100_000);
    expect("utimens via inner link denied", eq(u8, utimensOp(a, ctx, &wl, grant ++ "/innerlink/inner.txt", 3_000_000), "PolicyDenied"));
    expect("utimens via inner link untouched", mtimeOf(a, grant ++ "/sub/inner.txt") == 2_100_000);
    expect("utimens fifo denied (type check)", eq(u8, utimensOp(a, ctx, &wl, grant ++ "/pipe", 3_000_000), "PolicyDenied"));

    // chown (follow): legitimate, then link escapes.
    setUidAmbient(a, grant ++ "/file.txt", 0, false);
    expect("chown grant file ok", eq(u8, chownOp(a, ctx, &wl, grant ++ "/file.txt", 1000, false), "ok"));
    expect("chown grant file uid applied", uidOf(a, grant ++ "/file.txt") == 1000);
    setUidAmbient(a, grant ++ "/file.txt", 0, false);
    setUidAmbient(a, secret, 0, false);
    expect("chown leaf link denied", eq(u8, chownOp(a, ctx, &wl, grant ++ "/linkfile", 1000, false), "PolicyDenied"));
    expect("chown leaf link outside untouched", uidOf(a, secret) == 0);
    expect("chown via dir link denied", eq(u8, chownOp(a, ctx, &wl, grant ++ "/link/secret.txt", 1000, false), "PolicyDenied"));
    expect("chown via dir link outside untouched", uidOf(a, secret) == 0);
    setUidAmbient(a, grant ++ "/sub/inner.txt", 0, false);
    expect("chown via inner link denied", eq(u8, chownOp(a, ctx, &wl, grant ++ "/innerlink/inner.txt", 1000, false), "PolicyDenied"));
    expect("chown via inner link untouched", uidOf(a, grant ++ "/sub/inner.txt") == 0);

    // lchown: leaf link itself is in-grant; parent link escapes.
    setUidAmbient(a, grant ++ "/linkfile", 0, true);
    setUidAmbient(a, secret, 0, false);
    expect("lchown leaf link ok (link itself)", eq(u8, chownOp(a, ctx, &wl, grant ++ "/linkfile", 1000, true), "ok"));
    expect("lchown leaf link uid applied to link", uidOf(a, grant ++ "/linkfile") == 1000);
    expect("lchown leaf link outside untouched", uidOf(a, secret) == 0);
    setUidAmbient(a, grant ++ "/linkfile", 0, true);
    expect("lchown via dir link denied", eq(u8, chownOp(a, ctx, &wl, grant ++ "/link/secret.txt", 1000, true), "PolicyDenied"));
    expect("lchown via dir link outside untouched", uidOf(a, secret) == 0);
    setUidAmbient(a, grant ++ "/sub/inner.txt", 0, false);
    expect("lchown via inner link denied", eq(u8, chownOp(a, ctx, &wl, grant ++ "/innerlink/inner.txt", 1000, true), "PolicyDenied"));
    expect("lchown via inner link untouched", uidOf(a, grant ++ "/sub/inner.txt") == 0);
    expect("lchown grant file ok", eq(u8, chownOp(a, ctx, &wl, grant ++ "/file.txt", 1000, true), "ok"));
    setUidAmbient(a, grant ++ "/file.txt", 0, false);

    // Install root is a symlink: binding refused, all denied.
    {
        const rootlink = base ++ "/rootlink";
        const ctx2 = try makeCtx(a, &.{rootlink}, &.{rootlink});
        const l2 = [_][]const u8{rootlink};
        expect("install root link metadata denied", eq(u8, metadataOp(a, ctx2, &l2, rootlink ++ "/file.txt"), "PolicyDenied"));
        setModeAmbient(a, grant ++ "/file.txt", 0o644);
        expect("install root link chmod denied", eq(u8, chmodOp(a, ctx2, &l2, rootlink ++ "/file.txt", 0o777), "PolicyDenied"));
        expect("install root link chmod untouched", modeOf(a, grant ++ "/file.txt") == 0o644);
    }

    // Exact-file grants: metadata/chmod on the pinned object ok,
    // sibling denied, swapped to a symlink denied before mutation.
    {
        const exact = grant ++ "/exact.txt";
        const ctx3 = try makeCtx(a, &.{exact}, &.{exact});
        const l3 = [_][]const u8{exact};
        expect("exact metadata ok", eq(u8, metadataOp(a, ctx3, &l3, exact), "ok:file:5"));
        expect("exact metadata sibling denied", eq(u8, metadataOp(a, ctx3, &l3, grant ++ "/file.txt"), "PolicyDenied"));
        setModeAmbient(a, exact, 0o644);
        expect("exact chmod ok", eq(u8, chmodOp(a, ctx3, &l3, exact, 0o600), "ok"));
        expect("exact chmod mode applied", modeOf(a, exact) == 0o600);
        setModeAmbient(a, exact, 0o644);
        setModeAmbient(a, secret, 0o644);
        _ = linux.rename(zpath(a, exact).ptr, zpath(a, grant ++ "/exact.txt.bak").ptr);
        _ = linux.symlink(zpath(a, secret).ptr, zpath(a, exact).ptr);
        expect("exact swapped metadata denied", eq(u8, metadataOp(a, ctx3, &l3, exact), "PolicyDenied"));
        expect("exact swapped chmod denied", eq(u8, chmodOp(a, ctx3, &l3, exact, 0o777), "PolicyDenied"));
        expect("exact swapped outside untouched", modeOf(a, secret) == 0o644);
        _ = linux.unlink(zpath(a, exact).ptr);
        _ = linux.rename(zpath(a, grant ++ "/exact.txt.bak").ptr, zpath(a, exact).ptr);
    }

    std.debug.print("PROBE {s} total={d} fails={d}\n", .{ if (fails == 0) "PASS" else "FAIL", total, fails });
    if (fails != 0) std.process.exit(1);
}
