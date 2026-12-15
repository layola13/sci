// muse 55272 probe: read-surface bound-object acquisition.
// Compiles against the pre-fix tree (bound read entries absent:
// helpers reproduce the current entry behaviour, lexical gate +
// ambient open, so the symlink escape is demonstrated) and the
// post-fix tree (helpers call the bound acquisition layer), so
// fail-before / pass-after share one case table.
const std = @import("std");
const builtin = @import("builtin");
const sa_policy = @import("src/runtime/sa_policy.zig");
const scope = @import("src/runtime/sa_std/fs_read_scope.zig");
const linux = std.os.linux;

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

const base = "/media/vdb/ruili/55272/probe-fs";
const grant = base ++ "/grant";
const outside = base ++ "/outside";

fn dupeList(a: std.mem.Allocator, items: []const []const u8) ![][]u8 {
    const out = try a.alloc([]u8, items.len);
    for (items, 0..) |s, i| out[i] = try a.dupe(u8, s);
    return out;
}

fn makeCtx(a: std.mem.Allocator, read: []const []const u8) !*sa_policy.PolicyContext {
    const ctx = try a.create(sa_policy.PolicyContext);
    ctx.* = sa_policy.PolicyContext.init(a, 1, .{ .fs = .{
        .mode = .allow_list,
        .read = try dupeList(a, read),
        .write = try dupeList(a, &.{}),
    } });
    try scope.install(a, ctx);
    return ctx;
}

fn readFdAll(a: std.mem.Allocator, fd: i32) ![]u8 {
    var out = std.array_list.Managed(u8).init(a);
    var buf: [4096]u8 = undefined;
    while (true) {
        const rc = linux.read(fd, &buf, buf.len);
        if (linux.errno(rc) == .INTR) continue;
        if (linux.errno(rc) != .SUCCESS) return error.ReadFailed;
        if (rc == 0) break;
        try out.appendSlice(buf[0..rc]);
    }
    return out.toOwnedSlice();
}

/// Current-entry behaviour pre-fix: lexical gate, then ambient open.
/// Post-fix: bound acquisition. Returns file content or error.
fn openRead(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, read_list: []const []const u8, path: []const u8) ![]u8 {
    if (@hasDecl(scope, "openBoundRead")) {
        const obj = try scope.openBoundRead(a, ctx, path, 0);
        defer _ = linux.close(obj.fd);
        return readFdAll(a, obj.fd);
    }
    if (!sa_policy.fsListAllows(read_list, path)) return error.PolicyDenied;
    const z = try a.dupeSentinel(u8, path, 0);
    const rc = linux.open(z.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return error.OpenFailed;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    return readFdAll(a, fd);
}

fn openReadErrName(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, read_list: []const []const u8, path: []const u8) []const u8 {
    _ = openRead(a, ctx, read_list, path) catch |err| return @errorName(err);
    return "ok";
}

fn listDir(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, read_list: []const []const u8, path: []const u8) ![]u8 {
    var fd: i32 = undefined;
    if (@hasDecl(scope, "openBoundDir")) {
        const obj = try scope.openBoundDir(a, ctx, path);
        fd = obj.fd;
    } else {
        if (!sa_policy.fsListAllows(read_list, path)) return error.PolicyDenied;
        const z = try a.dupeSentinel(u8, path, 0);
        const rc = linux.open(z.ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return error.OpenFailed;
        fd = @intCast(rc);
    }
    defer _ = linux.close(fd);
    var out = std.array_list.Managed(u8).init(a);
    var buf: [8192]u8 = undefined;
    while (true) {
        const rc = linux.getdents64(fd, &buf, buf.len);
        if (linux.errno(rc) != .SUCCESS) return error.ReadFailed;
        if (rc == 0) break;
        var index: usize = 0;
        while (index < rc) {
            const entry = @as(*align(1) linux.dirent64, @ptrCast(&buf[index]));
            index += entry.reclen;
            const name = std.mem.sliceTo(@as([*:0]u8, @ptrCast(&entry.name)), 0);
            try out.appendSlice(name);
            try out.append('\n');
        }
    }
    return out.toOwnedSlice();
}

fn canonicalize(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, read_list: []const []const u8, path: []const u8) ![]u8 {
    if (@hasDecl(scope, "canonicalizeBound")) {
        return scope.canonicalizeBound(a, ctx, path);
    }
    if (!sa_policy.fsListAllows(read_list, path)) return error.PolicyDenied;
    var buf: [4096]u8 = undefined;
    const z = try a.dupeSentinel(u8, path, 0);
    const rc = linux.readlink(z.ptr, &buf, buf.len);
    // Ambient realpath equivalent: open then /proc/self/fd.
    const orc = linux.open(z.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true }, 0);
    if (linux.errno(orc) != .SUCCESS) return error.OpenFailed;
    const fd: i32 = @intCast(orc);
    defer _ = linux.close(fd);
    _ = rc;
    const proc = try std.fmt.allocPrintSentinel(a, "/proc/self/fd/{d}", .{fd}, 0);
    const n = linux.readlink(proc.ptr, &buf, buf.len);
    if (linux.errno(n) != .SUCCESS) return error.ReadFailed;
    return a.dupe(u8, buf[0..n]);
}

fn readLink(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, read_list: []const []const u8, path: []const u8) ![]u8 {
    if (@hasDecl(scope, "readLinkBound")) {
        return scope.readLinkBound(a, ctx, path);
    }
    if (!sa_policy.fsListAllows(read_list, path)) return error.PolicyDenied;
    var buf: [4096]u8 = undefined;
    const z = try a.dupeSentinel(u8, path, 0);
    const n = linux.readlink(z.ptr, &buf, buf.len);
    if (linux.errno(n) != .SUCCESS) return error.ReadFailed;
    return a.dupe(u8, buf[0..n]);
}

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const a = arena.allocator();
    if (builtin.os.tag != .linux) {
        std.debug.print("probe skipped (non-linux)\n", .{});
        return;
    }
    // Tree is prepared by the segment shell script:
    // grant/{file.txt,sub/inner.txt,link->../outside,
    //        linkfile->../outside/secret.txt,innerlink->sub,
    //        hard.txt (hardlink to outside/secret.txt),pipe (fifo)}
    // outside/secret.txt, rootlink->grant, grant/bindmnt (bind of
    // outside, only when the shell could mount it).
    const ctx = try makeCtx(a, &.{grant});
    const rl = [_][]const u8{grant};

    expect("grant file read", std.mem.eql(u8, openRead(a, ctx, &rl, grant ++ "/file.txt") catch "", "hello"), true);
    expect("grant sub file read", std.mem.eql(u8, openRead(a, ctx, &rl, grant ++ "/sub/inner.txt") catch "", "inner"), true);
    expect("escape via dir link denied", if (openRead(a, ctx, &rl, grant ++ "/link/secret.txt")) |_| false else |_| true, true);
    expect("escape denial is PolicyDenied(=10)", std.mem.eql(u8, openReadErrName(a, ctx, &rl, grant ++ "/link/secret.txt"), "PolicyDenied"), true);
    expect("escape via file link denied", if (openRead(a, ctx, &rl, grant ++ "/linkfile")) |_| false else |_| true, true);
    expect("inner link denied (no_symlinks kept)", if (openRead(a, ctx, &rl, grant ++ "/innerlink/inner.txt")) |_| false else |_| true, true);
    expect("fifo denied (type check)", if (openRead(a, ctx, &rl, grant ++ "/pipe")) |_| false else |_| true, true);
    expect("hardlink boundary allowed (registered)", std.mem.eql(u8, openRead(a, ctx, &rl, grant ++ "/hard.txt") catch "", "secret"), true);
    expect("canonicalize grant root", std.mem.endsWith(u8, canonicalize(a, ctx, &rl, grant) catch "", "/grant"), true);

    const listing = listDir(a, ctx, &rl, grant) catch "";
    expect("read_dir grant lists file.txt", std.mem.indexOf(u8, listing, "file.txt") != null, true);
    expect("read_dir escape denied", if (listDir(a, ctx, &rl, grant ++ "/link")) |_| false else |_| true, true);
    expect("read_dir sub ok", std.mem.indexOf(u8, listDir(a, ctx, &rl, grant ++ "/sub") catch "", "inner.txt") != null, true);

    // Bind mount (no_xdev): only when the shell mounted it.
    const mounts = readFdAll(a, blk: {
        const rc = linux.open("/proc/mounts", .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
        break :blk @as(i32, @intCast(rc));
    }) catch "";
    if (std.mem.indexOf(u8, mounts, grant ++ "/bindmnt") != null) {
        expect("bind mount escape denied (no_xdev kept)", if (openRead(a, ctx, &rl, grant ++ "/bindmnt/secret.txt")) |_| false else |_| true, true);
    } else {
        std.debug.print("skip bind mount case (not mounted)\n", .{});
    }

    const canon = canonicalize(a, ctx, &rl, grant ++ "/file.txt") catch "";
    expect("canonicalize grant file", std.mem.endsWith(u8, canon, "/grant/file.txt"), true);
    expect("canonicalize escape denied", if (canonicalize(a, ctx, &rl, grant ++ "/link/secret.txt")) |_| false else |_| true, true);
    expect("read_link leaf not followed", std.mem.eql(u8, readLink(a, ctx, &rl, grant ++ "/link") catch "", "../outside"), true);
    expect("read_link through link denied", if (readLink(a, ctx, &rl, grant ++ "/link/secret.txt")) |_| false else |_| true, true);

    // Install root is a symlink: binding refused, reads denied.
    {
        const rootlink = base ++ "/rootlink";
        const ctx2 = try makeCtx(a, &.{rootlink});
        const rl2 = [_][]const u8{rootlink};
        expect("install root link refused", if (openRead(a, ctx2, &rl2, rootlink ++ "/file.txt")) |_| false else |_| true, true);
    }

    // Exact-file grant: plain read ok; after the path is swapped for
    // a symlink to outside, identity verification must deny. The
    // shell restores file.txt after the probe.
    {
        const exact = grant ++ "/file.txt";
        const ctx3 = try makeCtx(a, &.{exact});
        const rl3 = [_][]const u8{exact};
        expect("exact file read ok", std.mem.eql(u8, openRead(a, ctx3, &rl3, exact) catch "", "hello"), true);
        _ = linux.rename(grant ++ "/file.txt", grant ++ "/file.txt.bak");
        _ = linux.symlink(outside ++ "/secret.txt", grant ++ "/file.txt");
        expect("exact file swapped to link denied", if (openRead(a, ctx3, &rl3, exact)) |_| false else |_| true, true);
        _ = linux.unlink(grant ++ "/file.txt");
        _ = linux.rename(grant ++ "/file.txt.bak", grant ++ "/file.txt");
    }

    // Token identity binding: a token minted for the secret object's
    // identity matches a request naming it through another path;
    // a path-keyed token no longer matches on the read surface.
    {
        const ctx4 = try a.create(sa_policy.PolicyContext);
        ctx4.* = sa_policy.PolicyContext.init(a, 4, .{ .fs = .{ .mode = .deny } });
        try scope.install(a, ctx4);
        const secret = outside ++ "/secret.txt";
        const id_key = if (@hasDecl(scope, "identityKeyForPath"))
            try scope.identityKeyForPath(a, secret)
        else
            try std.fmt.allocPrint(a, "read:{s}", .{secret});
        try ctx4.mintToken(a, .fs, id_key, 1_000, sa_policy.default_token_ttl_ns);
        const via_link = grant ++ "/link/secret.txt";
        expect("token identity matches via other path", sa_policy.gateInContext(ctx4, a, .{ .fs = .{ .path = via_link, .write = false } }, 2_000), true);
        expect("token consumed once", sa_policy.gateInContext(ctx4, a, .{ .fs = .{ .path = secret, .write = false } }, 3_000), false);
        const path_key = try std.fmt.allocPrint(a, "read:{s}", .{secret});
        try ctx4.mintToken(a, .fs, path_key, 1_000, sa_policy.default_token_ttl_ns);
        expect("path-key token no longer matches read", sa_policy.gateInContext(ctx4, a, .{ .fs = .{ .path = secret, .write = false } }, 2_000), false);
    }

    std.debug.print("PROBE {s} total={d} fails={d}\n", .{ if (fails == 0) "PASS" else "FAIL", total, fails });
    if (fails != 0) std.process.exit(1);
}
