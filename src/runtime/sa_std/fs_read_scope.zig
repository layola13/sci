//! Host-owned path capabilities for metadata and single-entry removal.
//! Never reopen the original grant pathname for a scoped operation.
const std = @import("std");
const builtin = @import("builtin");
const sa_policy = @import("../sa_policy.zig");
const linux = std.os.linux;
/// `label` is the lexical normal form of the policy entry (muse
/// 55204 alignment with the sa_policy fs matcher), owned by the
/// scope allocator. The empty label is the relative-cwd grant
/// (entry "."). Request paths are normalized the same way before
/// suffix matching, so "./", "//" and in-grant ".." forms bind to
/// the same pinned object the matcher authorized; the openat2
/// beneath/no_symlinks resolution below remains the authority.
const Grant = struct { label: []u8, fd: i32, directory: bool, identity: Identity };
const Grants = std.array_list.Managed(Grant);
const Reader = struct { fd: i32, identity: Identity };
const Scope = struct { grants: Grants, write_dirs: Grants, readers: std.array_list.Managed(Reader) };
/// Object identity (muse 55272 ruling): device, mount, inode and
/// type (S_IFMT bits). Tokens and post-open verification bind to
/// this, never to a path string.
pub const Identity = struct {
    dev_major: u32,
    dev_minor: u32,
    mount: u64,
    inode: u64,
    kind: u32,
};

/// A descriptor acquired from the bound layer plus the identity
/// verified on the opened object itself.
pub const BoundObject = struct { fd: i32, identity: Identity };
const How = extern struct { flags: u64, mode: u64 = 0, resolve: u64 };
// Linux UAPI openat2.h. Root acquisition may cross trusted mount boundaries;
// descendant lookup may not cross a mount, follow links or escape its dirfd.
const no_xdev: u64 = 0x01;
const no_magic: u64 = 0x02;
const no_symlinks: u64 = 0x04;
const beneath: u64 = 0x08;

fn callsafe(rc: usize) !usize {
    return switch (linux.errno(rc)) {
        .SUCCESS => rc,
        .NOENT => error.FileNotFound,
        .NOTDIR => error.NotDir,
        .NOMEM => error.OutOfMemory,
        .MFILE, .NFILE => error.ProcessFdQuotaExceeded,
        // Kernel missing required constraints, unsuitable root or denied
        // resolution: do not fall back to a fresh name-based ambient lookup.
        else => error.PolicyDenied,
    };
}

fn openatFd(dir: i32, name: []const u8, flags: linux.O, resolve: u64, a: std.mem.Allocator) !i32 {
    const z = try a.dupeSentinel(u8, name, 0);
    defer a.free(z);
    const how = How{ .flags = @as(u32, @bitCast(flags)), .resolve = resolve };
    return @intCast(try callsafe(linux.syscall4(.openat2, @bitCast(@as(isize, dir)), @intFromPtr(z.ptr), @intFromPtr(&how), @sizeOf(How))));
}

fn metaFd(dir: i32, name: []const u8, resolve: u64, a: std.mem.Allocator) !i32 {
    return openatFd(dir, name, .{ .PATH = true, .CLOEXEC = true }, resolve, a);
}

/// A real readable description for positional reads. Never O_PATH, and never
/// named from the ambient cwd: the parent is always a pinned grant fd.
fn readFd(dir: i32, name: []const u8, resolve: u64, a: std.mem.Allocator) !i32 {
    return openatFd(dir, name, .{ .CLOEXEC = true }, resolve, a);
}

fn fileInfo(fd: i32) !linux.Statx {
    var st: linux.Statx = undefined;
    _ = try callsafe(linux.statx(fd, "", linux.AT.EMPTY_PATH, .{ .TYPE = true, .SIZE = true }, &st));
    if (!st.mask.TYPE or !st.mask.SIZE) return error.PolicyDenied;
    if (!linux.S.ISDIR(st.mode) and !linux.S.ISREG(st.mode)) return error.PolicyDenied;
    return st;
}

fn release(a: std.mem.Allocator, object: *anyopaque) void {
    const scope: *Scope = @ptrCast(@alignCast(object));
    if (comptime builtin.os.tag == .linux) {
        for (scope.grants.items) |g| {
            _ = linux.close(g.fd);
            a.free(g.label);
        }
        for (scope.write_dirs.items) |g| {
            _ = linux.close(g.fd);
            a.free(g.label);
        }
        for (scope.readers.items) |r| _ = linux.close(r.fd);
    }
    scope.grants.deinit();
    scope.write_dirs.deinit();
    scope.readers.deinit();
    a.destroy(scope);
}

fn saneLabel(label: []const u8) bool {
    if (label.len == 0 or std.mem.indexOfScalar(u8, label, 0) != null) return false;
    var parts = std.mem.splitScalar(u8, label, '/');
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return false;
    return true;
}

/// Normal form of a grant label or request path, or null to fail
/// closed. A normalized form still carrying leading ".." (relative
/// escape) is rejected by saneLabel, as before alignment.
fn normalizedLabel(a: std.mem.Allocator, raw: []const u8) !?[]u8 {
    const norm = (try sa_policy.normalizePathAlloc(a, raw, false)) orelse return null;
    if (norm.len > 0 and !saneLabel(norm)) {
        a.free(norm);
        return null;
    }
    return norm;
}

/// Request-path normal form. A trailing slash keeps its old
/// fail-closed meaning (the OS would answer ENOTDIR for a file);
/// alignment covers dot/empty/dotdot components, not that.
fn normalizedRequest(a: std.mem.Allocator, path: []const u8) !?[]u8 {
    if (path.len > 1 and path[path.len - 1] == '/') return null;
    return normalizedLabel(a, path);
}

/// Trusted bootstrap only, before publication. Labels borrow from the
/// context's immutable policy; the scope (including FDs) dies before it.
pub fn install(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext) !void {
    const host_fds = @import("sio").getEnvVarOwned(a, "SA_POLICY_READ_FDS") catch |err| switch (err) {
        error.EnvironmentVariableNotFound => null,
        else => return err,
    };
    defer if (host_fds) |v| a.free(v);
    if (comptime builtin.os.tag != .linux) {
        if (host_fds != null) return error.HostReadersRequireScopedLinux;
        return;
    }
    ctx.fs_read_identity_key = &resolveReadIdentityKey;
    ctx.fs_write_identity_key = &resolveWriteIdentityKey;
    if (ctx.policy.fs.mode != .allow_list) {
        if (host_fds != null) return error.HostReadersRequireScopedLinux;
        return;
    }
    if (ctx.native_metadata_scope != null) return error.AlreadyInstalled;
    const scope = try a.create(Scope);
    scope.* = .{ .grants = .init(a), .write_dirs = .init(a), .readers = .init(a) };
    errdefer release(a, scope);
    try bindList(a, &scope.grants, ctx.policy.fs.read, false);
    try bindList(a, &scope.write_dirs, ctx.policy.fs.write, false);
    if (host_fds) |list| try bindHostReaders(scope, list);
    ctx.native_metadata_scope = .{ .object = scope, .release = release };
}

fn bindList(a: std.mem.Allocator, grants: *Grants, labels: []const []const u8, directories_only: bool) !void {
    for (labels) |raw| {
        const label = (try normalizedLabel(a, raw)) orelse continue;
        // Unavailable roots grant nothing. Never bind a later request to a
        // previously nonexistent or newly substituted root automatically.
        // The empty label (entry ".") pins the cwd itself.
        const open_path = if (label.len == 0) "." else label;
        const fd = metaFd(linux.AT.FDCWD, open_path, no_magic | no_symlinks, a) catch |err| switch (err) {
            error.OutOfMemory, error.ProcessFdQuotaExceeded => {
                a.free(label);
                return err;
            },
            else => {
                a.free(label);
                continue;
            },
        };
        const info = fileInfo(fd) catch {
            _ = linux.close(fd);
            a.free(label);
            continue;
        };
        const directory = linux.S.ISDIR(info.mode);
        if (directories_only and !directory) {
            _ = linux.close(fd);
            a.free(label);
            continue;
        }
        const identity = identityOfFd(fd) catch {
            _ = linux.close(fd);
            a.free(label);
            continue;
        };
        grants.append(.{ .label = label, .fd = fd, .directory = directory, .identity = identity }) catch |err| {
            _ = linux.close(fd);
            a.free(label);
            return err;
        };
    }
}

fn suffix(label: []const u8, path: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, label, path)) return "";
    if (label.len == 0) {
        // Relative-cwd grant: any non-escaping relative path.
        if (path.len != 0 and path[0] == '/') return null;
        return path;
    }
    if (std.mem.eql(u8, label, "/")) {
        if (path.len != 0 and path[0] == '/') return path[1..];
        return null;
    }
    if (path.len > label.len and path[label.len] == '/' and std.mem.startsWith(u8, path, label))
        return path[label.len + 1 ..];
    return null;
}

/// On Linux the checked object itself is stat'ed. A matching label alone is
/// never enough, and a token with no matching installed object is not a path
/// capability. The nearest explicitly granted root wins.
pub fn boundSize(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8) !u64 {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const installed = ctx.native_metadata_scope orelse return error.PolicyDenied;
    const scope: *const Scope = @ptrCast(@alignCast(installed.object));
    var best: ?Grant = null;
    var tail: []const u8 = "";
    for (scope.grants.items) |g| {
        const rest = suffix(g.label, path) orelse continue;
        if (best != null and best.?.label.len >= g.label.len) continue;
        if (rest.len > 0 and !g.directory) continue;
        best = g;
        tail = rest;
    }
    const g = best orelse return error.PolicyDenied;
    if (tail.len == 0) {
        if (path.len > g.label.len and !g.directory) return error.NotDir;
        return (try fileInfo(g.fd)).size;
    }
    // An absolute suffix or unsupported resolution is never ambient-authorized.
    if (tail[0] == '/') return error.PolicyDenied;
    const fd = try metaFd(g.fd, tail, beneath | no_magic | no_symlinks | no_xdev, a);
    defer _ = linux.close(fd);
    return (try fileInfo(fd)).size;
}

/// Remove one named entry in an authorized directory, never the grant itself.
/// Authorization is on the directory/child-name pair, not the target inode.
/// unlinkat does not follow the leaf and the parent never comes from cwd.
pub fn unlinkEntry(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8, empty_directory: bool) !void {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const installed = ctx.native_metadata_scope orelse return error.PolicyDenied;
    const scope: *const Scope = @ptrCast(@alignCast(installed.object));
    var best: ?Grant = null;
    var tail: []const u8 = "";
    for (scope.write_dirs.items) |g| {
        if (!g.directory) continue;
        const rest = suffix(g.label, path) orelse continue;
        if (best != null and best.?.label.len >= g.label.len) continue;
        best = g;
        tail = rest;
    }
    const anchor = best orelse return error.PolicyDenied;
    if (tail.len == 0 or tail[0] == '/' or tail[tail.len - 1] == '/') return error.PolicyDenied;
    const slash = std.mem.lastIndexOfScalar(u8, tail, '/');
    const leaf = if (slash) |i| tail[i + 1 ..] else tail;
    if (std.mem.eql(u8, leaf, ".")) return error.PolicyDenied;
    const parent = if (slash) |i|
        try metaFd(anchor.fd, tail[0..i], beneath | no_magic | no_symlinks | no_xdev, a)
    else
        anchor.fd;
    defer if (slash != null) {
        _ = linux.close(parent);
    };
    if (!linux.S.ISDIR((try fileInfo(parent)).mode)) return error.NotDir;
    const component = try a.dupeSentinel(u8, leaf, 0);
    defer a.free(component);
    const rc = linux.unlinkat(parent, component.ptr, if (empty_directory) linux.AT.REMOVEDIR else 0);
    switch (linux.errno(rc)) {
        .SUCCESS => {},
        .NOENT => return error.FileNotFound,
        .NOTDIR => return error.NotDir,
        .ISDIR => return error.IsDir,
        .NOTEMPTY => return error.DirNotEmpty,
        .ACCES, .PERM => return error.AccessDenied,
        else => return error.InputOutput,
    }
}

fn identityOfFd(fd: i32) !Identity {
    var st: linux.Statx = undefined;
    _ = try callsafe(linux.statx(fd, "", linux.AT.EMPTY_PATH, .{ .TYPE = true, .INO = true, .MNT_ID = true }, &st));
    if (!st.mask.TYPE or !st.mask.INO or !st.mask.MNT_ID) return error.PolicyDenied;
    return .{
        .dev_major = st.dev_major,
        .dev_minor = st.dev_minor,
        .mount = st.mnt_id,
        .inode = st.ino,
        .kind = st.mode & 0o170000, // S_IFMT
    };
}

fn regularIdentity(fd: i32) !Identity {
    const id = try identityOfFd(fd);
    if (id.kind != 0o100000) return error.PolicyDenied; // S_IFREG
    return id;
}

/// Identity of the object `path` currently names, following links
/// (the object a read open would acquire). Host/token use only:
/// guest authorization never rests on this ambient lookup alone;
/// acquisition re-verifies identity on the opened descriptor.
pub fn identityForPath(a: std.mem.Allocator, path: []const u8) !Identity {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const z = try a.dupeSentinel(u8, path, 0);
    defer a.free(z);
    var st: linux.Statx = undefined;
    _ = try callsafe(linux.statx(linux.AT.FDCWD, z.ptr, 0, .{ .TYPE = true, .INO = true, .MNT_ID = true }, &st));
    if (!st.mask.TYPE or !st.mask.INO or !st.mask.MNT_ID) return error.PolicyDenied;
    return .{
        .dev_major = st.dev_major,
        .dev_minor = st.dev_minor,
        .mount = st.mnt_id,
        .inode = st.ino,
        .kind = st.mode & 0o170000,
    };
}

/// Canonical token key for an object identity. The host mints fs
/// read tokens with exactly this string (see identityKeyForPath).
pub fn identityKey(a: std.mem.Allocator, write: bool, id: Identity) ![]u8 {
    return std.fmt.allocPrint(a, "{s}:obj:dev={d}:{d},mnt={d},ino={d},type={o}", .{
        if (write) "write" else "read", id.dev_major, id.dev_minor, id.mount, id.inode, id.kind,
    });
}

pub fn identityKeyForPath(a: std.mem.Allocator, path: []const u8) ![]u8 {
    return identityKey(a, false, try identityForPath(a, path));
}

fn resolveReadIdentityKey(a: std.mem.Allocator, path: []const u8) anyerror![]u8 {
    return identityKeyForPath(a, path);
}

/// The trusted launcher passes ordinary readable files explicitly. An integer
/// alone is not authorization: the two live FDs must identify the same exact
/// already authorized regular file. Guest code cannot call this bootstrap.
fn bindHostReaders(scope: *Scope, raw: []const u8) !void {
    if (raw.len == 0 or raw.len > 384) return error.InvalidHostReadFds;
    var parts = std.mem.splitScalar(u8, raw, ',');
    var count: usize = 0;
    while (parts.next()) |part| {
        if (part.len == 0 or count >= 32) return error.InvalidHostReadFds;
        for (part) |ch| if (ch < '0' or ch > '9') return error.InvalidHostReadFds;
        const source = std.fmt.parseInt(i32, part, 10) catch return error.InvalidHostReadFds;
        if (source < 3) return error.InvalidHostReadFds;
        const fd: i32 = @intCast(try callsafe(linux.fcntl(source, linux.F.DUPFD_CLOEXEC, 3)));
        errdefer _ = linux.close(fd);
        const fl: linux.O = @bitCast(@as(u32, @truncate(try callsafe(linux.fcntl(fd, linux.F.GETFL, 0)))));
        if (fl.PATH or fl.ACCMODE != .RDONLY) return error.InvalidHostReadFds;
        const id = try regularIdentity(fd);
        var permitted = false;
        for (scope.grants.items) |g| {
            if (g.directory) continue;
            const other = regularIdentity(g.fd) catch continue;
            if (std.meta.eql(other, id)) {
                permitted = true;
                break;
            }
        }
        if (!permitted) return error.InvalidHostReadFds;
        for (scope.readers.items) |r| if (std.meta.eql(r.identity, id)) return error.InvalidHostReadFds;
        // The launcher keeps its own FD and offset; do not leak it across exec.
        _ = try callsafe(linux.fcntl(source, linux.F.SETFD, linux.FD_CLOEXEC));
        try scope.readers.append(.{ .fd = fd, .identity = id });
        count += 1;
    }
}

/// Positional whole-file read over an already checked descriptor. Explicit
/// offsets mean a read never moves the launcher's description or shares a
/// cursor between two independent requests.
fn readFdBytes(a: std.mem.Allocator, fd: i32, cap: usize) ![]u8 {
    var result = std.array_list.Managed(u8).init(a);
    errdefer result.deinit();
    var buf: [8192]u8 = undefined;
    while (true) {
        const remaining = cap - result.items.len;
        const want = if (remaining == 0) 1 else @min(buf.len, remaining);
        const pos = std.math.cast(linux.off_t, result.items.len) orelse return error.StreamTooLong;
        const rc = linux.pread(fd, &buf, want, pos);
        if (linux.errno(rc) == .INTR) continue;
        const n = try callsafe(rc);
        if (n == 0) break;
        if (n > remaining) return error.StreamTooLong;
        try result.appendSlice(buf[0..n]);
    }
    return result.toOwnedSlice();
}

pub fn readBoundBytes(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8, cap: usize) ![]u8 {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const installed = ctx.native_metadata_scope orelse return error.PolicyDenied;
    const scope: *const Scope = @ptrCast(@alignCast(installed.object));

    // An exact-file grant keeps its original contract: a label alone never
    // authorizes reading, a broker fd must identify that live object, and a
    // missing broker still denies. An exact match wins over any directory
    // grant so the pre-existing behavior and error semantics stay intact.
    for (scope.grants.items) |g| {
        if (g.directory or !std.mem.eql(u8, g.label, path)) continue;
        const id = try regularIdentity(g.fd);
        for (scope.readers.items) |reader| {
            if (std.meta.eql(id, reader.identity)) return readFdBytes(a, reader.fd, cap);
        }
        return error.PolicyDenied;
    }

    // A granted directory root is a path capability for its descendants.
    // Resolve the suffix with the same openat2 constraints metadata uses:
    // beneath the pinned fd, no links, no mounts, no parent escape. The
    // nearest granted root wins. A fresh read-only description is opened on
    // the resolved object, so no per-file launcher handle is needed and a
    // later host rename of the root cannot retarget the capability.
    var best: ?Grant = null;
    var tail: []const u8 = "";
    for (scope.grants.items) |g| {
        if (!g.directory) continue;
        const rest = suffix(g.label, path) orelse continue;
        if (best != null and best.?.label.len >= g.label.len) continue;
        best = g;
        tail = rest;
    }
    const anchor = best orelse return error.PolicyDenied;
    // The grant itself is a directory, not a readable regular file; an
    // empty or absolute suffix is never an authorized descendant.
    if (tail.len == 0 or tail[0] == '/') return error.PolicyDenied;
    const fd = try readFd(anchor.fd, tail, beneath | no_magic | no_symlinks | no_xdev, a);
    defer _ = linux.close(fd);
    _ = try regularIdentity(fd);
    return readFdBytes(a, fd, cap);
}

// ---------------------------------------------------------------------
// Read-surface bound acquisition (muse 55272). Allow-list read
// entries acquire descriptors here instead of opening the ambient
// path: directory descendants resolve beneath the pinned grant fd
// (beneath|no_magic|no_symlinks|no_xdev, retained per ruling), an
// exact-file grant opens ambiently only to verify the opened object
// is the pinned identity before the descriptor is handed out, and
// every failure is PolicyDenied (denial 10 at the entry surface).
// Write/metadata/dl/TLS surfaces are later phases; Windows has no
// equivalent yet (separate item) and JS registers the residual.

const GrantMatch = struct { grant: Grant, tail: []const u8 };

fn findGrant(grants: []const Grant, path: []const u8, directory_only: bool) ?GrantMatch {
    var best: ?GrantMatch = null;
    for (grants) |g| {
        if (directory_only and !g.directory) continue;
        const rest = suffix(g.label, path) orelse continue;
        if (rest.len > 0 and !g.directory) continue;
        if (best != null and best.?.grant.label.len >= g.label.len) continue;
        best = .{ .grant = g, .tail = rest };
    }
    return best;
}

fn scopeOf(ctx: *sa_policy.PolicyContext) !*const Scope {
    const installed = ctx.native_metadata_scope orelse return error.PolicyDenied;
    return @ptrCast(@alignCast(installed.object));
}

/// Extra open flags a read acquisition may carry. Mutating or
/// descriptor-crippling bits are a policy failure, not a fallback.
fn readOpenFlags(extra: u32) !linux.O {
    const forbidden = @as(u32, @bitCast(linux.O{ .CREAT = true, .TRUNC = true, .APPEND = true, .PATH = true }));
    if (extra & forbidden != 0) return error.PolicyDenied;
    const accmode_mask: u32 = 0x3;
    // NONBLOCK during acquisition so a fifo/device cannot block the
    // open before its type is verified; cleared afterwards unless
    // the caller asked for it.
    var flags: linux.O = @bitCast((extra & ~accmode_mask) | @as(u32, @bitCast(linux.O{ .CLOEXEC = true, .NONBLOCK = true })));
    flags.ACCMODE = .RDONLY;
    return flags;
}

fn finishBoundFd(fd: i32, extra: u32, anchor: Identity, want_dir: bool) !BoundObject {
    errdefer _ = linux.close(fd);
    const id = try identityOfFd(fd);
    const is_dir = id.kind == 0o040000; // S_IFDIR
    const is_reg = id.kind == 0o100000; // S_IFREG
    if (want_dir) {
        if (!is_dir) return error.PolicyDenied;
    } else if (!is_reg and !is_dir) {
        // Fifos, devices and sockets are not readable grant objects.
        return error.PolicyDenied;
    }
    // Post-open identity check: the object must live on the grant's
    // device/mount (no_xdev already enforces this in-kernel; this
    // is the recorded verification the ruling asks for).
    if (id.dev_major != anchor.dev_major or id.dev_minor != anchor.dev_minor or id.mount != anchor.mount)
        return error.PolicyDenied;
    if (extra & @as(u32, @bitCast(linux.O{ .NONBLOCK = true })) == 0) {
        const fl = try callsafe(linux.fcntl(fd, linux.F.GETFL, 0));
        var o: linux.O = @bitCast(@as(u32, @truncate(fl)));
        o.NONBLOCK = false;
        _ = try callsafe(linux.fcntl(fd, linux.F.SETFL, @as(u32, @bitCast(o))));
    }
    return .{ .fd = fd, .identity = id };
}

fn openBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8, extra: u32, want_dir: bool) !BoundObject {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const scope = try scopeOf(ctx);
    const flags = try readOpenFlags(extra);

    // Exact-file grant: the label alone never authorizes; open the
    // named object without following a leaf link and hand out the
    // descriptor only if it is the pinned identity. A swapped-in
    // symlink or a different file is denied before any read.
    if (!want_dir) {
        for (scope.grants.items) |g| {
            if (g.directory or !std.mem.eql(u8, g.label, path)) continue;
            var exact_flags = flags;
            exact_flags.NOFOLLOW = true;
            const fd = try openatFd(linux.AT.FDCWD, path, exact_flags, 0, a);
            const id = identityOfFd(fd) catch |err| {
                _ = linux.close(fd);
                return err;
            };
            if (!std.meta.eql(id, g.identity)) {
                _ = linux.close(fd);
                return error.PolicyDenied;
            }
            return finishBoundFd(fd, extra, g.identity, false);
        }
    }

    const match = findGrant(scope.grants.items, path, true) orelse return error.PolicyDenied;
    const anchor = match.grant;
    // The grant root itself resolves as "." beneath its own pinned
    // fd; descendants resolve by suffix. Neither reopens the label.
    const name = if (match.tail.len == 0) "." else match.tail;
    if (name[0] == '/') return error.PolicyDenied;
    var dir_flags = flags;
    if (want_dir) dir_flags.DIRECTORY = true;
    const fd = try openatFd(anchor.fd, name, dir_flags, beneath | no_magic | no_symlinks | no_xdev, a);
    return finishBoundFd(fd, extra, anchor.identity, want_dir);
}

/// Streaming read descriptor for an allow-list read grant.
pub fn openBoundRead(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, path: []const u8, extra_flags: u32) !BoundObject {
    return openBound(a, ctx, path, extra_flags, false);
}

/// Directory descriptor for read_dir under an allow-list grant.
pub fn openBoundDir(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, path: []const u8) !BoundObject {
    return openBound(a, ctx, path, 0, true);
}

/// Ambient open verified against an expected identity, for the
/// token-authorized path (deny/ask mode): the gate consumed a
/// token bound to `expected`, and the descriptor is handed out
/// only if the opened object is that same identity.
pub fn openAmbientVerified(a: std.mem.Allocator, path: []const u8, extra: u32, expected: Identity, want_dir: bool) !BoundObject {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    var flags = try readOpenFlags(extra);
    flags.NOFOLLOW = true;
    if (want_dir) flags.DIRECTORY = true;
    const fd = try openatFd(linux.AT.FDCWD, path, flags, 0, a);
    const id = identityOfFd(fd) catch |err| {
        _ = linux.close(fd);
        return err;
    };
    if (!std.meta.eql(id, expected)) {
        _ = linux.close(fd);
        return error.PolicyDenied;
    }
    return finishBoundFd(fd, extra, expected, want_dir);
}

/// Canonical path of the bound object itself, via its pinned
/// descriptor; a link component anywhere in the request denies
/// instead of leaking the target path.
pub fn canonicalizeBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8) ![]u8 {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const scope = try scopeOf(ctx);
    var fd: i32 = undefined;
    var anchor: Identity = undefined;
    var exact: ?Identity = null;
    if (findGrant(scope.grants.items, path, false)) |match| {
        anchor = match.grant.identity;
        if (match.tail.len == 0) {
            exact = match.grant.identity;
            fd = @intCast(try callsafe(linux.fcntl(match.grant.fd, linux.F.DUPFD_CLOEXEC, 3)));
        } else {
            if (match.tail[0] == '/') return error.PolicyDenied;
            fd = try metaFd(match.grant.fd, match.tail, beneath | no_magic | no_symlinks | no_xdev, a);
        }
    } else return error.PolicyDenied;
    defer _ = linux.close(fd);
    const id = try identityOfFd(fd);
    if (exact) |want| {
        if (!std.meta.eql(id, want)) return error.PolicyDenied;
    } else if (id.dev_major != anchor.dev_major or id.dev_minor != anchor.dev_minor or id.mount != anchor.mount) {
        return error.PolicyDenied;
    }
    const proc = try std.fmt.allocPrintSentinel(a, "/proc/self/fd/{d}", .{fd}, 0);
    defer a.free(proc);
    var buf: [4096]u8 = undefined;
    const n = linux.readlink(proc.ptr, &buf, buf.len);
    if (linux.errno(n) != .SUCCESS or n == buf.len) return error.PolicyDenied;
    const result = buf[0..n];
    if (std.mem.endsWith(u8, result, " (deleted)")) return error.PolicyDenied;
    return a.dupe(u8, result);
}

/// Read a link's stored target without following it: the parent
/// chain resolves beneath the pinned grant fd, the leaf is read
/// with readlinkat and never followed.
pub fn readLinkBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8) ![]u8 {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const scope = try scopeOf(ctx);
    const match = findGrant(scope.grants.items, path, false) orelse return error.PolicyDenied;
    // The grant root itself was bound only if it is not a link.
    if (match.tail.len == 0) return error.InvalidArgument;
    if (!match.grant.directory) return error.PolicyDenied;
    if (match.tail[0] == '/') return error.PolicyDenied;
    const slash = std.mem.lastIndexOfScalar(u8, match.tail, '/');
    const leaf = if (slash) |i| match.tail[i + 1 ..] else match.tail;
    const parent = if (slash) |i|
        try metaFd(match.grant.fd, match.tail[0..i], beneath | no_magic | no_symlinks | no_xdev, a)
    else
        match.grant.fd;
    defer if (slash != null) {
        _ = linux.close(parent);
    };
    const z = try a.dupeSentinel(u8, leaf, 0);
    defer a.free(z);
    var cap: usize = 4096;
    while (cap <= 65536) : (cap *= 2) {
        const buf = try a.alloc(u8, cap);
        const n = linux.readlinkat(parent, z.ptr, buf.ptr, buf.len);
        switch (linux.errno(n)) {
            .SUCCESS => {
                if (n < buf.len) return a.realloc(buf, n) catch buf[0..n];
                a.free(buf);
            },
            .INVAL => {
                a.free(buf);
                return error.InvalidArgument;
            },
            .NOENT => {
                a.free(buf);
                return error.FileNotFound;
            },
            .NOTDIR => {
                a.free(buf);
                return error.NotDir;
            },
            else => {
                a.free(buf);
                return error.PolicyDenied;
            },
        }
    }
    return error.PolicyDenied;
}

// ---------------------------------------------------------------------
// Write-surface bound acquisition (muse 55322). Allow-list write
// entries acquire/mutate through the pinned grant fd: parent
// directory resolves beneath the grant (beneath|no_magic|
// no_symlinks|no_xdev, retained per ruling), the leaf is operated
// on by name relative to that parent fd and never followed, an
// exact-file grant opens ambiently only to verify the opened
// object is the pinned identity before truncation or any write,
// and every policy failure is PolicyDenied (denial 10 at the entry
// surface). Truncation is deferred until after identity/type
// verification, so a swapped-in link or foreign file is never
// truncated. Metadata/dl/TLS surfaces are later phases; Windows
// has no equivalent yet (separate item) and JS registers the
// residual.

pub const WriteSpec = struct {
    accmode: std.posix.ACCMODE = .WRONLY,
    creat: bool = false,
    trunc: bool = false,
    append: bool = false,
    excl: bool = false,
    mode: u32 = 0o666,
    extra_flags: u32 = 0,
};

pub fn identityKeyForWritePath(a: std.mem.Allocator, path: []const u8) ![]u8 {
    return identityKey(a, true, try identityForPath(a, path));
}

fn resolveWriteIdentityKey(a: std.mem.Allocator, path: []const u8) anyerror![]u8 {
    return identityKeyForWritePath(a, path);
}

/// Write-open errno mapping: ordinary filesystem errors keep their
/// names (ENOENT/EEXIST/EISDIR/ENOTDIR/EACCES), resolution denials
/// (ELOOP/EXDEV/ENXIO and anything unlisted) fail closed as
/// PolicyDenied, mirroring the read surface's callsafe contract.
fn writeCallsafe(rc: usize) !usize {
    return switch (linux.errno(rc)) {
        .SUCCESS => rc,
        .NOENT => error.FileNotFound,
        .EXIST => error.PathAlreadyExists,
        .ISDIR => error.IsDir,
        .NOTDIR => error.NotDir,
        .ACCES, .PERM => error.AccessDenied,
        .NOMEM => error.OutOfMemory,
        .MFILE, .NFILE => error.ProcessFdQuotaExceeded,
        else => error.PolicyDenied,
    };
}

fn writeOpenFlags(spec: WriteSpec) !linux.O {
    // O_PATH cripples the descriptor and O_TMPFILE creates an
    // unnamed object outside the leaf-name contract: both are a
    // policy failure, not a fallback.
    const forbidden = @as(u32, @bitCast(linux.O{ .PATH = true, .TMPFILE = true }));
    if (spec.extra_flags & forbidden != 0) return error.PolicyDenied;
    const accmode_mask: u32 = 0x3;
    // NONBLOCK during acquisition so a fifo/device cannot block the
    // open before its type is verified; cleared afterwards unless
    // the caller asked for it. NOFOLLOW always: a leaf link is
    // never the write target. TRUNC is deferred to finishWriteFd.
    var flags: linux.O = @bitCast((spec.extra_flags & ~accmode_mask) |
        @as(u32, @bitCast(linux.O{ .CLOEXEC = true, .NONBLOCK = true, .NOFOLLOW = true })));
    flags.ACCMODE = spec.accmode;
    flags.CREAT = spec.creat;
    flags.TRUNC = false;
    flags.APPEND = spec.append;
    flags.EXCL = spec.excl;
    return flags;
}

fn openatWrite(dir: i32, name: []const u8, spec: WriteSpec, resolve: u64, a: std.mem.Allocator) !i32 {
    const z = try a.dupeSentinel(u8, name, 0);
    defer a.free(z);
    const flags = try writeOpenFlags(spec);
    const how = How{
        .flags = @as(u32, @bitCast(flags)),
        // openat2 rejects a nonzero mode without O_CREAT/O_TMPFILE.
        .mode = if (flags.CREAT) spec.mode else 0,
        .resolve = resolve,
    };
    return @intCast(try writeCallsafe(linux.syscall4(.openat2, @bitCast(@as(isize, dir)), @intFromPtr(z.ptr), @intFromPtr(&how), @sizeOf(How))));
}

fn finishWriteFd(fd: i32, spec: WriteSpec, anchor: Identity) !BoundObject {
    errdefer _ = linux.close(fd);
    const id = try identityOfFd(fd);
    if (id.kind == 0o040000) return error.IsDir; // S_IFDIR
    if (id.kind != 0o100000) return error.PolicyDenied; // not S_IFREG
    if (id.dev_major != anchor.dev_major or id.dev_minor != anchor.dev_minor or id.mount != anchor.mount)
        return error.PolicyDenied;
    // Truncate only now: the object is verified to be the granted
    // regular file, never a swapped-in link or foreign inode.
    if (spec.trunc) _ = try writeCallsafe(linux.ftruncate(fd, 0));
    if (spec.extra_flags & @as(u32, @bitCast(linux.O{ .NONBLOCK = true })) == 0) {
        const fl = try callsafe(linux.fcntl(fd, linux.F.GETFL, 0));
        var o: linux.O = @bitCast(@as(u32, @truncate(fl)));
        o.NONBLOCK = false;
        _ = try callsafe(linux.fcntl(fd, linux.F.SETFL, @as(u32, @bitCast(o))));
    }
    return .{ .fd = fd, .identity = id };
}

const ParentLeaf = struct {
    parent: i32,
    leaf: []const u8,
    anchor: Identity,
    close_parent: bool,
    path_buf: []u8,

    fn deinit(self: *const ParentLeaf, a: std.mem.Allocator) void {
        if (self.close_parent) _ = linux.close(self.parent);
        a.free(self.path_buf);
    }
};

/// Resolve the parent directory of `raw_path` beneath its pinned
/// write grant and return it with the leaf name. The leaf itself
/// is never resolved or followed here; each operation acts on the
/// (parent fd, leaf) pair in one syscall.
fn parentLeaf(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8) !ParentLeaf {
    const scope = try scopeOf(ctx);
    return parentLeafIn(a, scope.write_dirs.items, raw_path);
}

fn parentLeafIn(a: std.mem.Allocator, grants: []const Grant, raw_path: []const u8) !ParentLeaf {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    errdefer a.free(path);
    const match = findGrant(grants, path, true) orelse return error.PolicyDenied;
    const anchor = match.grant;
    if (match.tail.len == 0 or match.tail[0] == '/') return error.PolicyDenied;
    const slash = std.mem.lastIndexOfScalar(u8, match.tail, '/');
    const leaf = if (slash) |i| match.tail[i + 1 ..] else match.tail;
    if (leaf.len == 0 or std.mem.eql(u8, leaf, ".")) return error.PolicyDenied;
    const parent = if (slash) |i|
        try metaFd(anchor.fd, match.tail[0..i], beneath | no_magic | no_symlinks | no_xdev, a)
    else
        anchor.fd;
    errdefer if (slash != null) {
        _ = linux.close(parent);
    };
    if (!linux.S.ISDIR((try fileInfo(parent)).mode)) return error.NotDir;
    return .{
        .parent = parent,
        .leaf = leaf,
        .anchor = anchor.identity,
        .close_parent = slash != null,
        .path_buf = path,
    };
}

/// Streaming write descriptor for an allow-list write grant.
pub fn openBoundWrite(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8, spec: WriteSpec) !BoundObject {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const scope = try scopeOf(ctx);

    // Exact-file grant wins over any directory grant (read-surface
    // precedent): open the named object without following a leaf
    // link and hand out the descriptor only if it is the pinned
    // identity. Truncation happens in finishWriteFd, after the
    // identity check, so a swapped object is never truncated.
    for (scope.write_dirs.items) |g| {
        if (g.directory or !std.mem.eql(u8, g.label, path)) continue;
        // The pinned object must already exist; never create a
        // replacement inode only to deny it on identity mismatch.
        var exact_spec = spec;
        exact_spec.creat = false;
        exact_spec.excl = false;
        const fd = try openatWrite(linux.AT.FDCWD, path, exact_spec, 0, a);
        const id = identityOfFd(fd) catch |err| {
            _ = linux.close(fd);
            return err;
        };
        if (!std.meta.eql(id, g.identity)) {
            _ = linux.close(fd);
            return error.PolicyDenied;
        }
        return finishWriteFd(fd, spec, g.identity);
    }

    const match = findGrant(scope.write_dirs.items, path, true) orelse return error.PolicyDenied;
    if (match.tail.len == 0) {
        // The grant root itself is a directory: opening it for
        // write answers IsDir, never a writable descriptor.
        const fd = try openatWrite(match.grant.fd, ".", spec, beneath | no_magic | no_symlinks | no_xdev, a);
        return finishWriteFd(fd, spec, match.grant.identity);
    }
    const pl = try parentLeaf(a, ctx, raw_path);
    defer pl.deinit(a);
    const fd = try openatWrite(pl.parent, pl.leaf, spec, beneath | no_magic | no_symlinks | no_xdev, a);
    return finishWriteFd(fd, spec, pl.anchor);
}

/// Ambient write open verified against an expected identity, for
/// the token-authorized path (deny/ask mode): the gate consumed a
/// token bound to `expected`, and the descriptor is handed out
/// (and truncated) only if the opened object is that identity.
pub fn openAmbientVerifiedWrite(a: std.mem.Allocator, path: []const u8, spec: WriteSpec, expected: Identity) !BoundObject {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    var exact_spec = spec;
    exact_spec.creat = false;
    exact_spec.excl = false;
    const fd = try openatWrite(linux.AT.FDCWD, path, exact_spec, 0, a);
    const id = identityOfFd(fd) catch |err| {
        _ = linux.close(fd);
        return err;
    };
    if (!std.meta.eql(id, expected)) {
        _ = linux.close(fd);
        return error.PolicyDenied;
    }
    return finishWriteFd(fd, spec, expected);
}

/// mkdir under a write grant. With `parents`, missing components
/// are created one by one beneath the pinned grant fd (existing
/// components must resolve as real directories, never links);
/// without it, exactly one leaf is created by mkdirat.
pub fn mkdirBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8, mode: u32, parents: bool) !void {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    if (!parents) {
        const pl = try parentLeaf(a, ctx, raw_path);
        defer pl.deinit(a);
        const z = try a.dupeSentinel(u8, pl.leaf, 0);
        defer a.free(z);
        _ = try writeCallsafe(linux.mkdirat(pl.parent, z.ptr, @intCast(mode)));
        return;
    }
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const scope = try scopeOf(ctx);
    const match = findGrant(scope.write_dirs.items, path, true) orelse return error.PolicyDenied;
    if (match.tail.len == 0) return; // grant root exists: idempotent
    if (match.tail[0] == '/') return error.PolicyDenied;
    var cur = match.grant.fd;
    var owned = false;
    defer if (owned) {
        _ = linux.close(cur);
    };
    var it = std.mem.splitScalar(u8, match.tail, '/');
    while (it.next()) |comp| {
        if (comp.len == 0) return error.PolicyDenied;
        const z = try a.dupeSentinel(u8, comp, 0);
        defer a.free(z);
        const rc = linux.mkdirat(cur, z.ptr, @intCast(mode));
        switch (linux.errno(rc)) {
            .SUCCESS, .EXIST => {},
            .NOENT => return error.FileNotFound,
            .NOTDIR => return error.NotDir,
            .ACCES, .PERM => return error.AccessDenied,
            else => return error.PolicyDenied,
        }
        const next = try metaFd(cur, comp, beneath | no_magic | no_symlinks | no_xdev, a);
        if (!linux.S.ISDIR((try fileInfo(next)).mode)) {
            _ = linux.close(next);
            return error.NotDir;
        }
        if (owned) _ = linux.close(cur);
        cur = next;
        owned = true;
    }
}

/// rename between two (parent fd, leaf) pairs, each resolved
/// beneath its own write grant. Leaf links are moved as links,
/// never followed; the grant roots themselves cannot be renamed.
pub fn renameBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_from: []const u8, raw_to: []const u8) !void {
    const from = try parentLeaf(a, ctx, raw_from);
    defer from.deinit(a);
    const to = try parentLeaf(a, ctx, raw_to);
    defer to.deinit(a);
    const fz = try a.dupeSentinel(u8, from.leaf, 0);
    defer a.free(fz);
    const tz = try a.dupeSentinel(u8, to.leaf, 0);
    defer a.free(tz);
    const rc = linux.syscall5(.renameat2, @bitCast(@as(isize, from.parent)), @intFromPtr(fz.ptr), @bitCast(@as(isize, to.parent)), @intFromPtr(tz.ptr), 0);
    switch (linux.errno(rc)) {
        .SUCCESS => {},
        .NOENT => return error.FileNotFound,
        .NOTDIR => return error.NotDir,
        .ISDIR => return error.IsDir,
        .NOTEMPTY, .EXIST => return error.DirNotEmpty,
        .ACCES, .PERM => return error.AccessDenied,
        else => return error.PolicyDenied,
    }
}

/// Create a symlink by (parent fd, leaf); the target is stored
/// verbatim and never resolved or authorized (53197 caliber).
pub fn symlinkBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, target: []const u8, raw_link: []const u8) !void {
    const pl = try parentLeaf(a, ctx, raw_link);
    defer pl.deinit(a);
    const tz = try a.dupeSentinel(u8, target, 0);
    defer a.free(tz);
    const lz = try a.dupeSentinel(u8, pl.leaf, 0);
    defer a.free(lz);
    _ = try writeCallsafe(linux.symlinkat(tz.ptr, pl.parent, lz.ptr));
}

/// Hard link between two (parent fd, leaf) pairs without
/// following the source leaf.
pub fn hardLinkBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_from: []const u8, raw_to: []const u8) !void {
    const from = try parentLeaf(a, ctx, raw_from);
    defer from.deinit(a);
    const to = try parentLeaf(a, ctx, raw_to);
    defer to.deinit(a);
    const fz = try a.dupeSentinel(u8, from.leaf, 0);
    defer a.free(fz);
    const tz = try a.dupeSentinel(u8, to.leaf, 0);
    defer a.free(tz);
    _ = try writeCallsafe(linux.linkat(from.parent, fz.ptr, to.parent, tz.ptr, 0));
}

/// Create a fifo by (parent fd, leaf).
pub fn mkfifoBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8, mode: u32) !void {
    const pl = try parentLeaf(a, ctx, raw_path);
    defer pl.deinit(a);
    const z = try a.dupeSentinel(u8, pl.leaf, 0);
    defer a.free(z);
    _ = try writeCallsafe(linux.mknodat(pl.parent, z.ptr, linux.S.IFIFO | @as(u32, @intCast(mode)), 0));
}

// ---------------------------------------------------------------------
// Metadata-surface bound acquisition (muse 55457). Allow-list
// metadata entries act on the pinned grant object or on a
// (parent fd, leaf name) pair resolved beneath the grant
// (beneath|no_magic|no_symlinks|no_xdev, retained per ruling):
// stat/lchown use AT_SYMLINK_NOFOLLOW so a leaf link is reported /
// owned as itself and never followed out of the grant, while the
// follow-semantics mutations (chmod/times/chown) open the leaf
// beneath the parent with NOFOLLOW and apply f* to the verified
// descriptor, so a leaf link denies instead of mutating its
// target. An exact-file grant verifies the ambient object is the
// pinned identity before any stat result or mutation. Every
// policy failure is PolicyDenied (denial 10 at the entry surface).
// Windows has no equivalent yet (separate item) and JS registers
// the residual.

fn metaCallsafe(rc: usize) !usize {
    return switch (linux.errno(rc)) {
        .SUCCESS => rc,
        .NOENT => error.FileNotFound,
        .NOTDIR => error.NotDir,
        .ACCES, .PERM => error.AccessDenied,
        .INVAL => error.InvalidArgument,
        .NOMEM => error.OutOfMemory,
        .MFILE, .NFILE => error.ProcessFdQuotaExceeded,
        else => error.PolicyDenied,
    };
}

fn statxAt(dir: i32, name: []const u8, flags: u32, a: std.mem.Allocator) !linux.Statx {
    const z = try a.dupeSentinel(u8, name, 0);
    defer a.free(z);
    var mask = linux.STATX.BASIC_STATS;
    mask.MNT_ID = true;
    var st: linux.Statx = undefined;
    _ = try metaCallsafe(linux.statx(dir, z.ptr, flags, mask, &st));
    if (!st.mask.TYPE or !st.mask.MNT_ID) return error.PolicyDenied;
    return st;
}

fn identityOfStatx(st: linux.Statx) Identity {
    return .{
        .dev_major = st.dev_major,
        .dev_minor = st.dev_minor,
        .mount = st.mnt_id,
        .inode = st.ino,
        .kind = st.mode & 0o170000, // S_IFMT
    };
}

/// lstat of the bound object: exact grant verified against its
/// pinned identity, grant root stat'ed on its pinned fd, and
/// descendants stat'ed by (parent fd, leaf) with NOFOLLOW, so the
/// leaf link itself is reported but no parent component can carry
/// the lookup out of the grant.
pub fn metadataBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8) !linux.Statx {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const scope = try scopeOf(ctx);
    for (scope.grants.items) |g| {
        if (g.directory or !std.mem.eql(u8, g.label, path)) continue;
        const st = try statxAt(linux.AT.FDCWD, path, linux.AT.SYMLINK_NOFOLLOW, a);
        if (!std.meta.eql(identityOfStatx(st), g.identity)) return error.PolicyDenied;
        return st;
    }
    const match = findGrant(scope.grants.items, path, false) orelse return error.PolicyDenied;
    if (match.tail.len == 0) {
        const st = try statxAt(match.grant.fd, "", linux.AT.EMPTY_PATH, a);
        if (!std.meta.eql(identityOfStatx(st), match.grant.identity)) return error.PolicyDenied;
        return st;
    }
    if (!match.grant.directory or match.tail[0] == '/') return error.PolicyDenied;
    const slash = std.mem.lastIndexOfScalar(u8, match.tail, '/');
    const leaf = if (slash) |i| match.tail[i + 1 ..] else match.tail;
    if (leaf.len == 0 or std.mem.eql(u8, leaf, ".")) return error.PolicyDenied;
    const parent = if (slash) |i|
        try metaFd(match.grant.fd, match.tail[0..i], beneath | no_magic | no_symlinks | no_xdev, a)
    else
        match.grant.fd;
    defer if (slash != null) {
        _ = linux.close(parent);
    };
    if (!linux.S.ISDIR((try fileInfo(parent)).mode)) return error.NotDir;
    const st = try statxAt(parent, leaf, linux.AT.SYMLINK_NOFOLLOW, a);
    const id = identityOfStatx(st);
    if (id.dev_major != match.grant.identity.dev_major or id.dev_minor != match.grant.identity.dev_minor or id.mount != match.grant.identity.mount)
        return error.PolicyDenied;
    return st;
}

fn openatMeta(dir: i32, name: []const u8, resolve: u64, a: std.mem.Allocator) !i32 {
    const z = try a.dupeSentinel(u8, name, 0);
    defer a.free(z);
    // NONBLOCK so a fifo/device cannot block the open before its
    // type is verified; NOFOLLOW so a leaf link is never the
    // mutation target.
    const flags: linux.O = .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true, .NOFOLLOW = true };
    const how = How{ .flags = @as(u32, @bitCast(flags)), .resolve = resolve };
    return @intCast(try writeCallsafe(linux.syscall4(.openat2, @bitCast(@as(isize, dir)), @intFromPtr(z.ptr), @intFromPtr(&how), @sizeOf(How))));
}

fn finishMetaFd(fd: i32, anchor: Identity) !BoundObject {
    errdefer _ = linux.close(fd);
    const id = try identityOfFd(fd);
    // Only regular files and directories are metadata-mutation
    // targets under a grant; fifos/devices/sockets deny, as on
    // the write surface.
    if (id.kind != 0o100000 and id.kind != 0o040000) return error.PolicyDenied;
    if (id.dev_major != anchor.dev_major or id.dev_minor != anchor.dev_minor or id.mount != anchor.mount)
        return error.PolicyDenied;
    return .{ .fd = fd, .identity = id };
}

/// Descriptor for a follow-semantics metadata mutation under a
/// write grant: exact-file grant identity-verified, grant root
/// opened beneath its pinned fd, descendants opened by
/// (parent fd, leaf) beneath the grant.
pub fn openBoundMeta(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8) !BoundObject {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
    defer a.free(path);
    const scope = try scopeOf(ctx);
    for (scope.write_dirs.items) |g| {
        if (g.directory or !std.mem.eql(u8, g.label, path)) continue;
        const fd = try openatMeta(linux.AT.FDCWD, path, 0, a);
        const id = identityOfFd(fd) catch |err| {
            _ = linux.close(fd);
            return err;
        };
        if (!std.meta.eql(id, g.identity)) {
            _ = linux.close(fd);
            return error.PolicyDenied;
        }
        return finishMetaFd(fd, g.identity);
    }
    const match = findGrant(scope.write_dirs.items, path, true) orelse return error.PolicyDenied;
    if (match.tail.len == 0) {
        const fd = try openatMeta(match.grant.fd, ".", beneath | no_magic | no_symlinks | no_xdev, a);
        return finishMetaFd(fd, match.grant.identity);
    }
    const pl = try parentLeaf(a, ctx, raw_path);
    defer pl.deinit(a);
    const fd = try openatMeta(pl.parent, pl.leaf, beneath | no_magic | no_symlinks | no_xdev, a);
    return finishMetaFd(fd, pl.anchor);
}

/// Ambient metadata descriptor verified against an expected
/// identity, for the token-authorized path (deny/ask mode).
pub fn openAmbientVerifiedMeta(a: std.mem.Allocator, path: []const u8, expected: Identity) !BoundObject {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const fd = try openatMeta(linux.AT.FDCWD, path, 0, a);
    const id = identityOfFd(fd) catch |err| {
        _ = linux.close(fd);
        return err;
    };
    if (!std.meta.eql(id, expected)) {
        _ = linux.close(fd);
        return error.PolicyDenied;
    }
    return finishMetaFd(fd, expected);
}

pub fn chmodBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, path: []const u8, mode: u32) !void {
    const obj = try openBoundMeta(a, ctx, path);
    defer _ = linux.close(obj.fd);
    _ = try metaCallsafe(linux.fchmod(obj.fd, @intCast(mode)));
}

pub fn chmodAmbientVerified(a: std.mem.Allocator, path: []const u8, mode: u32, expected: Identity) !void {
    const obj = try openAmbientVerifiedMeta(a, path, expected);
    defer _ = linux.close(obj.fd);
    _ = try metaCallsafe(linux.fchmod(obj.fd, @intCast(mode)));
}

pub fn utimensBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, path: []const u8, times: *const [2]std.posix.timespec) !void {
    const obj = try openBoundMeta(a, ctx, path);
    defer _ = linux.close(obj.fd);
    _ = try metaCallsafe(linux.futimens(obj.fd, @ptrCast(times)));
}

pub fn utimensAmbientVerified(a: std.mem.Allocator, path: []const u8, times: *const [2]std.posix.timespec, expected: Identity) !void {
    const obj = try openAmbientVerifiedMeta(a, path, expected);
    defer _ = linux.close(obj.fd);
    _ = try metaCallsafe(linux.futimens(obj.fd, @ptrCast(times)));
}

/// chown under a write grant. Follow semantics mutate the verified
/// descriptor; lchown on a descendant acts on the (parent fd,
/// leaf) pair with AT_SYMLINK_NOFOLLOW in one syscall, so the leaf
/// link itself is owned and its target is never touched.
pub fn chownBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8, uid: u32, gid: u32, nofollow: bool) !void {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    if (nofollow) {
        const path = (try normalizedRequest(a, raw_path)) orelse return error.PolicyDenied;
        defer a.free(path);
        const scope = try scopeOf(ctx);
        if (findGrant(scope.write_dirs.items, path, false)) |match| {
            if (match.tail.len > 0 and match.grant.directory) {
                const pl = try parentLeaf(a, ctx, raw_path);
                defer pl.deinit(a);
                const z = try a.dupeSentinel(u8, pl.leaf, 0);
                defer a.free(z);
                const rc = linux.syscall5(.fchownat, @as(usize, @bitCast(@as(isize, pl.parent))), @intFromPtr(z.ptr), uid, gid, linux.AT.SYMLINK_NOFOLLOW);
                _ = try metaCallsafe(rc);
                return;
            }
        }
    }
    const obj = try openBoundMeta(a, ctx, raw_path);
    defer _ = linux.close(obj.fd);
    _ = try metaCallsafe(linux.fchown(obj.fd, uid, gid));
}

pub fn chownAmbientVerified(a: std.mem.Allocator, path: []const u8, uid: u32, gid: u32, expected: Identity) !void {
    const obj = try openAmbientVerifiedMeta(a, path, expected);
    defer _ = linux.close(obj.fd);
    _ = try metaCallsafe(linux.fchown(obj.fd, uid, gid));
}

// ---------------------------------------------------------------------
// Scoped recursive removal (muse 59426). Descriptor-based walker
// restoring the scoped feature RT-02 deferred: the target tree is
// resolved beneath the pinned write-grant fd (parentLeaf), then
// walked directory-fd by directory-fd with openat2
// beneath|no_magic|no_symlinks|no_xdev. Entries are stat'ed
// NOFOLLOW, so a symlink inside the tree is unlinked as a link and
// its target is never followed out of the grant; a mount crossing
// anywhere in the tree refuses the whole operation in a validate
// pass before anything is deleted. The grant root itself is never
// unlinked (parentLeaf rejects an empty tail), and an exact-file
// grant confers no parent authority. Delete-phase races stay
// inside the grant because every step is fd-relative; an entry
// that vanishes mid-walk is already gone. Windows/JS keep their
// registered scoped-denial residuals.

const walk_resolve = beneath | no_magic | no_symlinks | no_xdev;
const max_walk_depth = 128;

fn unlinkAt(parent: i32, leaf: []const u8, removedir: bool, a: std.mem.Allocator) !void {
    const z = try a.dupeSentinel(u8, leaf, 0);
    defer a.free(z);
    const rc = linux.unlinkat(parent, z.ptr, if (removedir) linux.AT.REMOVEDIR else 0);
    switch (linux.errno(rc)) {
        .SUCCESS => {},
        .NOENT => return error.FileNotFound,
        .NOTDIR => return error.NotDir,
        .ISDIR => return error.IsDir,
        .NOTEMPTY => return error.DirNotEmpty,
        .ACCES, .PERM => return error.AccessDenied,
        else => return error.InputOutput,
    }
}

fn openWalkDir(parent: i32, leaf: []const u8, a: std.mem.Allocator) !i32 {
    // NOFOLLOW plus the resolve set: a swapped-in link or mount at
    // any level denies (callsafe) instead of carrying the walk out.
    return openatFd(parent, leaf, .{
        .ACCMODE = .RDONLY,
        .DIRECTORY = true,
        .CLOEXEC = true,
        .NOFOLLOW = true,
    }, walk_resolve, a);
}

fn checkWalkAnchor(fd: i32, anchor: Identity) !void {
    const id = try identityOfFd(fd);
    if (id.dev_major != anchor.dev_major or id.dev_minor != anchor.dev_minor or id.mount != anchor.mount)
        return error.PolicyDenied;
}

fn listWalkEntries(a: std.mem.Allocator, dir_fd: i32) ![][]u8 {
    var names = std.array_list.Managed([]u8).init(a);
    errdefer {
        for (names.items) |n| a.free(n);
        names.deinit();
    }
    const buf = try a.alloc(u8, 32768);
    defer a.free(buf);
    // The validate pass shares this descriptor with the delete
    // pass; rewind the getdents cursor so each listing is whole.
    if (linux.errno(linux.lseek(dir_fd, 0, 0)) != .SUCCESS) return error.InputOutput;
    while (true) {
        const rc = linux.getdents64(dir_fd, buf.ptr, @intCast(buf.len));
        switch (linux.errno(rc)) {
            .SUCCESS => {},
            .INTR => continue,
            else => return error.InputOutput,
        }
        if (rc == 0) break;
        var index: usize = 0;
        while (index < rc) {
            // dirent64 header is 19 bytes; a malformed record fails
            // closed rather than guessing entry boundaries.
            if (rc - index < 19) return error.PolicyDenied;
            const entry = @as(*align(1) linux.dirent64, @ptrCast(&buf[index]));
            if (entry.reclen < 20 or index + entry.reclen > rc) return error.PolicyDenied;
            const raw = buf[index + 19 .. index + entry.reclen];
            const name = std.mem.sliceTo(@as([*:0]u8, @ptrCast(raw.ptr)), 0);
            if (name.len == 0 or name.len > raw.len) return error.PolicyDenied;
            index += entry.reclen;
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            try names.append(try a.dupe(u8, name));
        }
    }
    return names.toOwnedSlice();
}

fn freeWalkEntries(a: std.mem.Allocator, names: [][]u8) void {
    for (names) |n| a.free(n);
    a.free(names);
}

/// Validate pass: every entry must live on the grant's device and
/// mount, and every subdirectory must open beneath its parent fd.
/// Nothing is deleted here, so a mount crossing or link-shaped
/// directory anywhere in the tree refuses the whole operation
/// with the tree intact.
fn validateWalkTree(a: std.mem.Allocator, dir_fd: i32, anchor: Identity, depth: usize) !void {
    if (depth > max_walk_depth) return error.PolicyDenied;
    const names = try listWalkEntries(a, dir_fd);
    defer freeWalkEntries(a, names);
    for (names) |name| {
        const st = statxAt(dir_fd, name, linux.AT.SYMLINK_NOFOLLOW, a) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        const id = identityOfStatx(st);
        if (id.dev_major != anchor.dev_major or id.dev_minor != anchor.dev_minor or id.mount != anchor.mount)
            return error.PolicyDenied;
        if (linux.S.ISDIR(st.mode)) {
            const child = try openWalkDir(dir_fd, name, a);
            defer _ = linux.close(child);
            try checkWalkAnchor(child, anchor);
            try validateWalkTree(a, child, anchor, depth + 1);
        }
    }
}

fn deleteWalkTree(a: std.mem.Allocator, dir_fd: i32, anchor: Identity, depth: usize) !void {
    if (depth > max_walk_depth) return error.PolicyDenied;
    const names = try listWalkEntries(a, dir_fd);
    defer freeWalkEntries(a, names);
    for (names) |name| {
        const st = statxAt(dir_fd, name, linux.AT.SYMLINK_NOFOLLOW, a) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        if (linux.S.ISDIR(st.mode)) {
            const child = openWalkDir(dir_fd, name, a) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return err,
            };
            const walked = blk: {
                defer _ = linux.close(child);
                try checkWalkAnchor(child, anchor);
                break :blk deleteWalkTree(a, child, anchor, depth + 1);
            };
            try walked;
            unlinkAt(dir_fd, name, true, a) catch |err| switch (err) {
                error.FileNotFound => {},
                else => return err,
            };
        } else {
            // Files, links, fifos and devices are unlinked by name;
            // a link's target is never followed.
            unlinkAt(dir_fd, name, false, a) catch |err| switch (err) {
                error.FileNotFound => {},
                else => return err,
            };
        }
    }
}

/// Recursive removal of one descendant tree under a write grant.
/// A non-directory leaf keeps remove_path semantics (unlinked by
/// name); a directory leaf is validated whole, emptied bottom-up
/// and finally removed from its bound parent.
pub fn removeTreeBound(a: std.mem.Allocator, ctx: *sa_policy.PolicyContext, raw_path: []const u8) !void {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const pl = try parentLeaf(a, ctx, raw_path);
    defer pl.deinit(a);
    const st = try statxAt(pl.parent, pl.leaf, linux.AT.SYMLINK_NOFOLLOW, a);
    const id = identityOfStatx(st);
    if (id.dev_major != pl.anchor.dev_major or id.dev_minor != pl.anchor.dev_minor or id.mount != pl.anchor.mount)
        return error.PolicyDenied;
    if (!linux.S.ISDIR(st.mode)) {
        try unlinkAt(pl.parent, pl.leaf, false, a);
        return;
    }
    const fd = try openWalkDir(pl.parent, pl.leaf, a);
    defer _ = linux.close(fd);
    // The walked object must be the stat'ed one, on the grant mount.
    const opened = try identityOfFd(fd);
    if (!std.meta.eql(opened, id)) return error.PolicyDenied;
    try validateWalkTree(a, fd, pl.anchor, 0);
    try deleteWalkTree(a, fd, pl.anchor, 0);
    try unlinkAt(pl.parent, pl.leaf, true, a);
}
