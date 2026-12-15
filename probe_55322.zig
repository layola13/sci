// muse 55322 probe: write-surface bound-object acquisition
// (parent fd + leaf name). Compiles against the pre-fix tree
// (bound write entry absent: helpers reproduce current entry
// behaviour, lexical gate + ambient open, so symlink write-through
// is demonstrated) and the post-fix tree (helpers call the bound
// acquisition layer), so fail-before / pass-after share one table.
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

const base = "/media/vdb/ruili/55322/probe-fs";
const grant = base ++ "/grant";
const outside = base ++ "/outside";
const secret = outside ++ "/secret.txt";

const Spec = struct {
    rdwr: bool = true,
    creat: bool = false,
    trunc: bool = false,
    append: bool = false,
    excl: bool = false,
};

fn dupeList(a: std.mem.Allocator, items: []const []const u8) ![][]u8 {
    const out = try a.alloc([]u8, items.len);
    for (items, 0..) |s, i| out[i] = try a.dupe(u8, s);
    return out;
}

fn makeCtx(a: std.mem.Allocator, write: []const []const u8) !*sa_policy.PolicyContext {
    const ctx = try a.create(sa_policy.PolicyContext);
    ctx.* = sa_policy.PolicyContext.init(a, 1, .{ .fs = .{
        .mode = .allow_list,
        .read = try dupeList(a, &.{}),
        .write = try dupeList(a, write),
    } });
    try scope.install(a, ctx);
    return ctx;
}

// Host-side ambient helpers (probe setup / verification only).
fn writeAmbient(path: []const u8, content: []const u8) void {
    var buf: [512]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{path}, 0) catch return;
    const rc = linux.open(z.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o666);
    if (linux.errno(rc) != .SUCCESS) return;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    _ = linux.write(fd, content.ptr, content.len);
}

fn readAmbient(a: std.mem.Allocator, path: []const u8) []const u8 {
    var buf: [512]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{path}, 0) catch return "";
    const rc = linux.open(z.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return "";
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var out = std.array_list.Managed(u8).init(a);
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = linux.read(fd, &chunk, chunk.len);
        if (linux.errno(n) != .SUCCESS or n == 0) break;
        out.appendSlice(chunk[0..n]) catch break;
    }
    return out.toOwnedSlice() catch "";
}

fn existsAmbient(path: []const u8) bool {
    var buf: [512]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{path}, 0) catch return false;
    const rc = linux.open(z.ptr, .{ .PATH = true, .CLOEXEC = true, .NOFOLLOW = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return false;
    _ = linux.close(@intCast(rc));
    return true;
}

/// Open for write through the surface under test and write content.
/// Returns error name, or "ok".
fn openWrite(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, write_list: []const []const u8, path: []const u8, spec: Spec, content: []const u8) []const u8 {
    const fd = openWriteFd(a, ctx, write_list, path, spec) catch |err| return @errorName(err);
    defer _ = linux.close(fd);
    var off: usize = 0;
    while (off < content.len) {
        const n = linux.write(fd, content.ptr + off, content.len - off);
        if (linux.errno(n) != .SUCCESS) return "WriteFailed";
        off += n;
    }
    return "ok";
}

fn openWriteFd(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, write_list: []const []const u8, path: []const u8, spec: Spec) !i32 {
    if (@hasDecl(scope, "openBoundWrite")) {
        const obj = try scope.openBoundWrite(a, ctx, path, .{
            .accmode = if (spec.rdwr) .RDWR else .WRONLY,
            .creat = spec.creat,
            .trunc = spec.trunc,
            .append = spec.append,
            .excl = spec.excl,
            .mode = 0o666,
            .extra_flags = 0,
        });
        return obj.fd;
    }
    // Pre-fix entry behaviour: lexical gate, then ambient open.
    if (!sa_policy.fsListAllows(write_list, path)) return error.PolicyDenied;
    const z = try a.dupeSentinel(u8, path, 0);
    const rc = linux.open(z.ptr, .{
        .ACCMODE = if (spec.rdwr) .RDWR else .WRONLY,
        .CREAT = spec.creat,
        .TRUNC = spec.trunc,
        .APPEND = spec.append,
        .EXCL = spec.excl,
        .CLOEXEC = true,
        .NONBLOCK = true,
    }, 0o666);
    switch (linux.errno(rc)) {
        .SUCCESS => return @intCast(rc),
        .NOENT => return error.FileNotFound,
        .EXIST => return error.PathAlreadyExists,
        .ISDIR => return error.IsDir,
        .NOTDIR => return error.NotDir,
        else => return error.OpenFailed,
    }
}


// Parent-fd + leaf-name mutation primitives under test. Pre-fix
// fallbacks reproduce current entry behaviour (lexical gate +
// ambient path operation).
fn errName(result: anytype) []const u8 {
    result catch |err| return @errorName(err);
    return "ok";
}

fn mkdirOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, path: []const u8, parents: bool) []const u8 {
    if (@hasDecl(scope, "mkdirBound")) {
        return errName(scope.mkdirBound(a, ctx, path, 0o777, parents));
    }
    if (!sa_policy.fsListAllows(wl, path)) return "PolicyDenied";
    if (parents) {
        var i: usize = 1;
        while (i <= path.len) : (i += 1) {
            if (i != path.len and path[i] != 47) continue;
            const z = a.dupeSentinel(u8, path[0..i], 0) catch return "OutOfMemory";
            const rc = linux.mkdir(z.ptr, 0o777);
            switch (linux.errno(rc)) {
                .SUCCESS, .EXIST => {},
                .NOENT => return "FileNotFound",
                .NOTDIR => return "NotDir",
                else => return "MkdirFailed",
            }
        }
        return "ok";
    }
    const z = a.dupeSentinel(u8, path, 0) catch return "OutOfMemory";
    const rc = linux.mkdir(z.ptr, 0o777);
    return switch (linux.errno(rc)) {
        .SUCCESS => "ok",
        .EXIST => "PathAlreadyExists",
        .NOENT => "FileNotFound",
        .NOTDIR => "NotDir",
        else => "MkdirFailed",
    };
}

fn renameOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, from: []const u8, to: []const u8) []const u8 {
    if (@hasDecl(scope, "renameBound")) {
        return errName(scope.renameBound(a, ctx, from, to));
    }
    if (!sa_policy.fsListAllows(wl, from) or !sa_policy.fsListAllows(wl, to)) return "PolicyDenied";
    const fz = a.dupeSentinel(u8, from, 0) catch return "OutOfMemory";
    const tz = a.dupeSentinel(u8, to, 0) catch return "OutOfMemory";
    const rc = linux.rename(fz.ptr, tz.ptr);
    return switch (linux.errno(rc)) {
        .SUCCESS => "ok",
        .NOENT => "FileNotFound",
        .NOTDIR => "NotDir",
        .ISDIR => "IsDir",
        else => "RenameFailed",
    };
}

fn symlinkOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, target: []const u8, link: []const u8) []const u8 {
    if (@hasDecl(scope, "symlinkBound")) {
        return errName(scope.symlinkBound(a, ctx, target, link));
    }
    if (!sa_policy.fsListAllows(wl, link)) return "PolicyDenied";
    const tz = a.dupeSentinel(u8, target, 0) catch return "OutOfMemory";
    const lz = a.dupeSentinel(u8, link, 0) catch return "OutOfMemory";
    const rc = linux.symlink(tz.ptr, lz.ptr);
    return switch (linux.errno(rc)) {
        .SUCCESS => "ok",
        .EXIST => "PathAlreadyExists",
        .NOENT => "FileNotFound",
        else => "SymlinkFailed",
    };
}

fn hardLinkOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, from: []const u8, to: []const u8) []const u8 {
    if (@hasDecl(scope, "hardLinkBound")) {
        return errName(scope.hardLinkBound(a, ctx, from, to));
    }
    if (!sa_policy.fsListAllows(wl, from) or !sa_policy.fsListAllows(wl, to)) return "PolicyDenied";
    const fz = a.dupeSentinel(u8, from, 0) catch return "OutOfMemory";
    const tz = a.dupeSentinel(u8, to, 0) catch return "OutOfMemory";
    const rc = linux.link(fz.ptr, tz.ptr);
    return switch (linux.errno(rc)) {
        .SUCCESS => "ok",
        .EXIST => "PathAlreadyExists",
        .NOENT => "FileNotFound",
        else => "LinkFailed",
    };
}

fn mkfifoOp(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, wl: []const []const u8, path: []const u8) []const u8 {
    if (@hasDecl(scope, "mkfifoBound")) {
        return errName(scope.mkfifoBound(a, ctx, path, 0o666));
    }
    if (!sa_policy.fsListAllows(wl, path)) return "PolicyDenied";
    const z = a.dupeSentinel(u8, path, 0) catch return "OutOfMemory";
    const rc = linux.mknod(z.ptr, linux.S.IFIFO | 0o666, 0);
    return switch (linux.errno(rc)) {
        .SUCCESS => "ok",
        .EXIST => "PathAlreadyExists",
        .NOENT => "FileNotFound",
        else => "MknodFailed",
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
    // rootlink->grant. Each mutating escape case resets secret.
    const ctx = try makeCtx(a, &.{grant});
    const wl = [_][]const u8{grant};

    // Legitimate scoped writes keep working.
    expect("grant create new ok", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/new.txt", .{ .creat = true, .trunc = true }, "new"), "ok"), true);
    expect("grant create content", std.mem.eql(u8, readAmbient(a, grant ++ "/new.txt"), "new"), true);
    expect("grant truncate ok", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/file.txt", .{ .creat = true, .trunc = true }, "hi"), "ok"), true);
    expect("grant truncate content", std.mem.eql(u8, readAmbient(a, grant ++ "/file.txt"), "hi"), true);
    writeAmbient(grant ++ "/file.txt", "hello");
    expect("grant append ok", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/sub/inner.txt", .{ .append = true }, "!"), "ok"), true);
    expect("grant append content", std.mem.eql(u8, readAmbient(a, grant ++ "/sub/inner.txt"), "inner!"), true);
    writeAmbient(grant ++ "/sub/inner.txt", "inner");
    expect("grant sub create ok", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/sub/deep.txt", .{ .creat = true, .trunc = true }, "deep"), "ok"), true);

    // Link escapes: denial must be PolicyDenied(=10) and the
    // outside file must be untouched.
    writeAmbient(secret, "secret");
    expect("dir link trunc denied", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/link/secret.txt", .{ .creat = true, .trunc = true }, "PWNED"), "PolicyDenied"), true);
    expect("dir link outside untouched", std.mem.eql(u8, readAmbient(a, secret), "secret"), true);
    writeAmbient(secret, "secret");
    expect("leaf link trunc denied", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/linkfile", .{ .creat = true, .trunc = true }, "PWNED"), "PolicyDenied"), true);
    expect("leaf link outside untouched", std.mem.eql(u8, readAmbient(a, secret), "secret"), true);
    writeAmbient(secret, "secret");
    expect("leaf link append denied", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/linkfile", .{ .append = true }, "PWNED"), "PolicyDenied"), true);
    expect("leaf link append untouched", std.mem.eql(u8, readAmbient(a, secret), "secret"), true);
    expect("dir link create denied", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/link/newfile.txt", .{ .creat = true, .trunc = true }, "PWNED"), "PolicyDenied"), true);
    expect("dir link create absent outside", existsAmbient(outside ++ "/newfile.txt"), false);
    expect("parent link component denied", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/link/sub2/x.txt", .{ .creat = true, .trunc = true }, "PWNED"), "PolicyDenied"), true);
    expect("parent link create absent", existsAmbient(outside ++ "/sub2/x.txt"), false);
    expect("inner link denied (no_symlinks kept)", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/innerlink/new2.txt", .{ .creat = true, .trunc = true }, "x"), "PolicyDenied"), true);
    expect("inner link create absent", existsAmbient(grant ++ "/sub/new2.txt"), false);

    // Lexical / scope boundaries.
    writeAmbient(secret, "secret");
    expect("dotdot escape denied", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/sub/../../outside/secret.txt", .{ .creat = true, .trunc = true }, "PWNED"), "PolicyDenied"), true);
    expect("dotdot outside untouched", std.mem.eql(u8, readAmbient(a, secret), "secret"), true);
    expect("outside direct denied", std.mem.eql(u8, openWrite(a, ctx, &wl, secret, .{ .creat = true, .trunc = true }, "PWNED"), "PolicyDenied"), true);
    expect("outside direct untouched", std.mem.eql(u8, readAmbient(a, secret), "secret"), true);
    expect("fifo write denied (type check)", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/pipe", .{}, "x"), "PolicyDenied"), true);
    expect("grant root dir write IsDir", std.mem.eql(u8, openWrite(a, ctx, &wl, grant, .{ .creat = true, .trunc = true }, "x"), "IsDir"), true);
    expect("missing parent FileNotFound", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/nope/x.txt", .{ .creat = true, .trunc = true }, "x"), "FileNotFound"), true);
    expect("excl existing PathAlreadyExists", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/file.txt", .{ .creat = true, .excl = true }, "x"), "PathAlreadyExists"), true);
    expect("excl new ok", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/excl.txt", .{ .creat = true, .excl = true }, "e"), "ok"), true);

    // Hardlink inherent boundary (registered, allowed).
    writeAmbient(secret, "secret");
    expect("hardlink boundary allowed (registered)", std.mem.eql(u8, openWrite(a, ctx, &wl, grant ++ "/hard.txt", .{ .append = true }, "!"), "ok"), true);
    writeAmbient(secret, "secret");

    // Install root is a symlink: binding refused, writes denied.
    {
        const rootlink = base ++ "/rootlink";
        const ctx2 = try makeCtx(a, &.{rootlink});
        const wl2 = [_][]const u8{rootlink};
        expect("install root link refused", std.mem.eql(u8, openWrite(a, ctx2, &wl2, rootlink ++ "/rootnew.txt", .{ .creat = true, .trunc = true }, "x"), "PolicyDenied"), true);
        expect("install root link created nothing", existsAmbient(grant ++ "/rootnew.txt"), false);
    }

    // Exact-file write grant: trunc ok; swapped to a symlink the
    // identity verification must deny before any truncation.
    {
        const exact = grant ++ "/exact.txt";
        const ctx3 = try makeCtx(a, &.{exact});
        const wl3 = [_][]const u8{exact};
        expect("exact file trunc ok", std.mem.eql(u8, openWrite(a, ctx3, &wl3, exact, .{ .creat = true, .trunc = true }, "exact2"), "ok"), true);
        expect("exact sibling denied", std.mem.eql(u8, openWrite(a, ctx3, &wl3, grant ++ "/other.txt", .{ .creat = true, .trunc = true }, "x"), "PolicyDenied"), true);
        writeAmbient(secret, "secret");
        _ = linux.rename(grant ++ "/exact.txt", grant ++ "/exact.txt.bak");
        _ = linux.symlink(secret, grant ++ "/exact.txt");
        expect("exact swapped to link denied", std.mem.eql(u8, openWrite(a, ctx3, &wl3, exact, .{ .creat = true, .trunc = true }, "PWNED"), "PolicyDenied"), true);
        expect("exact swapped outside untouched", std.mem.eql(u8, readAmbient(a, secret), "secret"), true);
        _ = linux.unlink(grant ++ "/exact.txt");
        _ = linux.rename(grant ++ "/exact.txt.bak", grant ++ "/exact.txt");
        writeAmbient(exact, "exact");
    }


    // Parent-fd + leaf-name mutations (mkdir/rename/symlink/
    // hardlink/mkfifo): legitimate in-grant ops keep working,
    // link-component escapes deny and create/move nothing outside.
    expect("mkdir grant ok", std.mem.eql(u8, mkdirOp(a, ctx, &wl, grant ++ "/newdir", false), "ok"), true);
    expect("mkdir existing PathAlreadyExists", std.mem.eql(u8, mkdirOp(a, ctx, &wl, grant ++ "/newdir", false), "PathAlreadyExists"), true);
    expect("mkdir via dir link denied", std.mem.eql(u8, mkdirOp(a, ctx, &wl, grant ++ "/link/evil", false), "PolicyDenied"), true);
    expect("mkdir via dir link absent outside", existsAmbient(outside ++ "/evil"), false);
    expect("mkdir_p grant ok", std.mem.eql(u8, mkdirOp(a, ctx, &wl, grant ++ "/a/b/c", true), "ok"), true);
    expect("mkdir_p existing ok", std.mem.eql(u8, mkdirOp(a, ctx, &wl, grant ++ "/a/b/c", true), "ok"), true);
    expect("mkdir_p via dir link denied", std.mem.eql(u8, mkdirOp(a, ctx, &wl, grant ++ "/link/x/y", true), "PolicyDenied"), true);
    expect("mkdir_p via dir link absent outside", existsAmbient(outside ++ "/x"), false);
    writeAmbient(grant ++ "/file.txt", "hello");
    expect("rename grant ok", std.mem.eql(u8, renameOp(a, ctx, &wl, grant ++ "/file.txt", grant ++ "/renamed.txt"), "ok"), true);
    expect("rename grant content", std.mem.eql(u8, readAmbient(a, grant ++ "/renamed.txt"), "hello"), true);
    _ = linux.rename(grant ++ "/renamed.txt", grant ++ "/file.txt");
    writeAmbient(grant ++ "/sub/inner.txt", "inner");
    expect("rename out via dir link denied", std.mem.eql(u8, renameOp(a, ctx, &wl, grant ++ "/sub/inner.txt", grant ++ "/link/stolen.txt"), "PolicyDenied"), true);
    expect("rename out source intact", std.mem.eql(u8, readAmbient(a, grant ++ "/sub/inner.txt"), "inner"), true);
    expect("rename out absent outside", existsAmbient(outside ++ "/stolen.txt"), false);
    writeAmbient(secret, "secret");
    expect("rename in via dir link denied", std.mem.eql(u8, renameOp(a, ctx, &wl, grant ++ "/link/secret.txt", grant ++ "/stolen2.txt"), "PolicyDenied"), true);
    expect("rename in secret intact", std.mem.eql(u8, readAmbient(a, secret), "secret"), true);
    expect("symlink in grant ok (target stored)", std.mem.eql(u8, symlinkOp(a, ctx, &wl, "../outside/secret.txt", grant ++ "/newlink"), "ok"), true);
    expect("symlink via dir link denied", std.mem.eql(u8, symlinkOp(a, ctx, &wl, "x", grant ++ "/link/evil_link"), "PolicyDenied"), true);
    expect("symlink via dir link absent outside", existsAmbient(outside ++ "/evil_link"), false);
    expect("hardlink grant ok", std.mem.eql(u8, hardLinkOp(a, ctx, &wl, grant ++ "/file.txt", grant ++ "/file2.txt"), "ok"), true);
    expect("hardlink out via dir link denied", std.mem.eql(u8, hardLinkOp(a, ctx, &wl, grant ++ "/file.txt", grant ++ "/link/hard_out.txt"), "PolicyDenied"), true);
    expect("hardlink out absent outside", existsAmbient(outside ++ "/hard_out.txt"), false);
    expect("mkfifo grant ok", std.mem.eql(u8, mkfifoOp(a, ctx, &wl, grant ++ "/newpipe"), "ok"), true);
    expect("mkfifo via dir link denied", std.mem.eql(u8, mkfifoOp(a, ctx, &wl, grant ++ "/link/evilpipe"), "PolicyDenied"), true);
    expect("mkfifo via dir link absent outside", existsAmbient(outside ++ "/evilpipe"), false);

    // Write token identity binding (mirror of read surface).
    {
        const ctx4 = try a.create(sa_policy.PolicyContext);
        ctx4.* = sa_policy.PolicyContext.init(a, 4, .{ .fs = .{ .mode = .deny } });
        try scope.install(a, ctx4);
        const id_key = if (@hasDecl(scope, "identityKeyForWritePath"))
            try scope.identityKeyForWritePath(a, secret)
        else
            try std.fmt.allocPrint(a, "write:{s}", .{secret});
        try ctx4.mintToken(a, .fs, id_key, 1_000, sa_policy.default_token_ttl_ns);
        const via_link = grant ++ "/link/secret.txt";
        expect("write token identity matches via other path", sa_policy.gateInContext(ctx4, a, .{ .fs = .{ .path = via_link, .write = true } }, 2_000), true);
        expect("write token consumed once", sa_policy.gateInContext(ctx4, a, .{ .fs = .{ .path = secret, .write = true } }, 3_000), false);
        const path_key = try std.fmt.allocPrint(a, "write:{s}", .{secret});
        try ctx4.mintToken(a, .fs, path_key, 1_000, sa_policy.default_token_ttl_ns);
        expect("path-key token no longer matches write", sa_policy.gateInContext(ctx4, a, .{ .fs = .{ .path = secret, .write = true } }, 2_000), false);
    }

    std.debug.print("PROBE {s} total={d} fails={d}\n", .{ if (fails == 0) "PASS" else "FAIL", total, fails });
    if (fails != 0) std.process.exit(1);
}
