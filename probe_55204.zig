// muse 55204 probe: run-path normalization, fs_read_scope label
// alignment, and the bound-object symlink minimal probe. Compiles
// against the pre-fix tree (runListAllowsFor absent: exact-match
// fallback; label cases run the real bound layer either way) and the
// post-fix tree, so fail-before / pass-after share one case table.
const std = @import("std");
const builtin = @import("builtin");
const sa_policy = @import("src/runtime/sa_policy.zig");
const scope = @import("src/runtime/sa_std/fs_read_scope.zig");

var fails: usize = 0;
var total: usize = 0;

fn expect(label: []const u8, got: bool, want: bool) void {
    total += 1;
    if (got != want) {
        fails += 1;
        std.debug.print("FAIL {s}: got={} want={}\n", .{ label, got, want });
    } else {
        std.debug.print("ok   {s}\n", .{label});
    }
}

const RunCase = struct { label: []const u8, entry: []const u8, prog: []const u8, windows: bool, want: bool };

const run_cases = [_]RunCase{
    .{ .label = "run posix plain", .entry = "/bin/sh", .prog = "/bin/sh", .windows = false, .want = true },
    .{ .label = "run posix dot segment", .entry = "/bin/sh", .prog = "/bin/./sh", .windows = false, .want = true },
    .{ .label = "run posix double slash", .entry = "/bin/sh", .prog = "/bin//sh", .windows = false, .want = true },
    .{ .label = "run posix dotdot resolves", .entry = "/bin/sh", .prog = "/usr/../bin/sh", .windows = false, .want = true },
    .{ .label = "run posix entry variant", .entry = "/bin/./sh", .prog = "/bin/sh", .windows = false, .want = true },
    .{ .label = "run posix case sensitive", .entry = "/bin/sh", .prog = "/bin/SH", .windows = false, .want = false },
    .{ .label = "run posix backslash filename", .entry = "/bin/sh", .prog = "/bin\\sh", .windows = false, .want = false },
    .{ .label = "run posix bare name", .entry = "sh", .prog = "sh", .windows = false, .want = true },
    .{ .label = "run posix bare vs cwd", .entry = "sh", .prog = "./sh", .windows = false, .want = false },
    .{ .label = "run posix cwd vs bare", .entry = "./sh", .prog = "sh", .windows = false, .want = false },
    .{ .label = "run posix cwd variants", .entry = "./sh", .prog = "x/../sh", .windows = false, .want = true },
    .{ .label = "run posix relative vs absolute", .entry = "/bin/sh", .prog = "bin/sh", .windows = false, .want = false },
    .{ .label = "run posix empty entry", .entry = "", .prog = "", .windows = false, .want = false },
    .{ .label = "run posix other program", .entry = "/bin/sh", .prog = "/bin/bash", .windows = false, .want = false },
    .{ .label = "run win slash case fold", .entry = "C:\\Tools\\Foo.exe", .prog = "c:/tools/foo.exe", .windows = true, .want = true },
    .{ .label = "run win dot segment", .entry = "C:\\tools\\foo.exe", .prog = "C:\\tools\\.\\foo.exe", .windows = true, .want = true },
    .{ .label = "run win dotdot resolves", .entry = "C:\\tools\\foo.exe", .prog = "C:\\tools\\sub\\..\\foo.exe", .windows = true, .want = true },
    .{ .label = "run win exe not appended", .entry = "C:\\tools\\foo.exe", .prog = "C:\\tools\\foo", .windows = true, .want = false },
    .{ .label = "run win bare vs cwd", .entry = "foo.exe", .prog = ".\\foo.exe", .windows = true, .want = false },
    .{ .label = "run win cwd vs bare", .entry = ".\\foo.exe", .prog = "foo.exe", .windows = true, .want = false },
    .{ .label = "run win unc fold", .entry = "\\\\srv\\share\\foo.exe", .prog = "//SRV/share/foo.exe", .windows = true, .want = true },
    .{ .label = "run win drive relative", .entry = "C:foo.exe", .prog = "c:.\\foo.exe", .windows = true, .want = true },
    .{ .label = "run win root relative distinct", .entry = "C:\\foo.exe", .prog = "\\foo.exe", .windows = true, .want = false },
};

const SubCase = struct { label: []const u8, child: []const u8, parent: []const u8, windows: bool, want: bool };

const sub_cases = [_]SubCase{
    .{ .label = "run subset variant narrows", .child = "/bin/./sh", .parent = "/bin/sh", .windows = false, .want = true },
    .{ .label = "run subset cwd not bare", .child = "./sh", .parent = "sh", .windows = false, .want = false },
    .{ .label = "run subset other denied", .child = "/bin/other", .parent = "/bin/sh", .windows = false, .want = false },
    .{ .label = "run subset win fold", .child = "c:/tools/foo.exe", .parent = "C:\\Tools\\Foo.exe", .windows = true, .want = true },
};

fn runAllows(entry: []const u8, prog: []const u8, windows: bool) bool {
    if (@hasDecl(sa_policy, "runListAllowsFor"))
        return sa_policy.runListAllowsFor(&.{entry}, prog, windows);
    return sa_policy.stringListHas(&.{entry}, prog);
}

fn runSubset(child: []const u8, parent: []const u8, windows: bool) bool {
    if (@hasDecl(sa_policy, "runEntriesSubsetFor"))
        return sa_policy.runEntriesSubsetFor(&.{child}, &.{parent}, windows);
    return sa_policy.listSubset(&.{child}, &.{parent});
}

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

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const a = arena.allocator();

    for (run_cases) |c| expect(c.label, runAllows(c.entry, c.prog, c.windows), c.want);
    for (sub_cases) |c| expect(c.label, runSubset(c.child, c.parent, c.windows), c.want);

    if (builtin.os.tag != .linux) {
        std.debug.print("label cases skipped (non-linux)\n", .{});
    } else {
        // Real bound layer over a real tree:
        //   <base>/grant/{file.txt,sub/file2.txt,del.txt,link->../outside}
        //   <base>/outside/secret.txt
        const base = "/media/vdb/ruili/55204/probe-fs";
        const grant = base ++ "/grant";
        const linux = std.os.linux;
        const mkdir = struct {
            fn f(path: [:0]const u8) void {
                _ = linux.mkdir(path.ptr, 0o755);
            }
        }.f;
        const write = struct {
            fn f(path: [:0]const u8, data: []const u8) !void {
                const fd_rc = linux.open(path.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644);
                if (linux.errno(fd_rc) != .SUCCESS) return error.OpenFailed;
                const fd: i32 = @intCast(fd_rc);
                defer _ = linux.close(fd);
                _ = linux.write(fd, data.ptr, data.len);
            }
        }.f;
        _ = linux.unlink(grant ++ "/link");
        _ = linux.unlink(grant ++ "/del.txt");
        mkdir(base);
        mkdir(grant);
        mkdir(grant ++ "/sub");
        mkdir(base ++ "/outside");
        try write(grant ++ "/file.txt", "hello");
        try write(grant ++ "/sub/file2.txt", "world!");
        try write(grant ++ "/del.txt", "bye");
        try write(base ++ "/outside/secret.txt", "secret");
        _ = linux.symlink(base ++ "/outside", grant ++ "/link");

        // Plain grant label, variant request paths.
        {
            const ctx = try makeCtx(a, &.{grant}, &.{grant});
            expect("label double slash path", (scope.boundSize(a, ctx, grant ++ "//file.txt") catch 0) == 5, true);
            expect("label dotdot inside path", (scope.boundSize(a, ctx, grant ++ "/sub/../file.txt") catch 0) == 5, true);
            expect("label dotdot escape denied", if (scope.boundSize(a, ctx, grant ++ "/../outside/secret.txt")) |_| false else |_| true, true);
            expect("label trailing slash denied", if (scope.boundSize(a, ctx, grant ++ "/file.txt/")) |_| false else |_| true, true);
            const bytes = scope.readBoundBytes(a, ctx, grant ++ "//file.txt", 64) catch "";
            expect("label read double slash", std.mem.eql(u8, bytes, "hello"), true);
            // Bound-object minimal probe: lexical layer allows the
            // symlink path (residual), bound layer denies it.
            expect("symlink lexical residual allows", sa_policy.fsListAllows(&.{grant}, grant ++ "/link/secret.txt"), true);
            expect("symlink bound layer denies", if (scope.boundSize(a, ctx, grant ++ "/link/secret.txt")) |_| false else |_| true, true);
            expect("symlink bound read denies", if (scope.readBoundBytes(a, ctx, grant ++ "/link/secret.txt", 64)) |_| false else |_| true, true);
            // unlink through a variant path.
            const unlinked = if (scope.unlinkEntry(a, ctx, grant ++ "//del.txt", false)) true else |_| false;
            expect("label unlink double slash", unlinked, true);
        }
        // Variant grant label, plain request path.
        {
            const ctx = try makeCtx(a, &.{grant ++ "/./sub/.."}, &.{});
            expect("label variant grant binds", (scope.boundSize(a, ctx, grant ++ "/file.txt") catch 0) == 5, true);
        }
        {
            const ctx = try makeCtx(a, &.{grant ++ "//sub"}, &.{});
            expect("label double slash grant binds", (scope.boundSize(a, ctx, grant ++ "/sub/file2.txt") catch 0) == 6, true);
        }
        // Exact-file grant, variant request path (metadata).
        {
            const ctx = try makeCtx(a, &.{grant ++ "/file.txt"}, &.{});
            expect("label exact file variant path", (scope.boundSize(a, ctx, grant ++ "/./file.txt") catch 0) == 5, true);
        }
    }

    std.debug.print("PROBE {s} total={d} fails={d}\n", .{ if (fails == 0) "PASS" else "FAIL", total, fails });
    if (fails != 0) std.process.exit(1);
}
