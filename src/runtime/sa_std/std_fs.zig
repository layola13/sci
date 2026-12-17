const std = @import("std");
const sa_std = @import("../sa_std.zig");
const SA_STD_ERR_INVALID_ARGUMENT = @import("../sa_std.zig").SA_STD_ERR_INVALID_ARGUMENT;
const SA_STD_ERR_INVALID_HANDLE = @import("../sa_std.zig").SA_STD_ERR_INVALID_HANDLE;
const SA_STD_ERR_PERMISSION_DENIED = @import("../sa_std.zig").SA_STD_ERR_PERMISSION_DENIED;
const SA_STD_ERR_TRUNCATED = @import("../sa_std.zig").SA_STD_ERR_TRUNCATED;
const SA_STD_OK = @import("../sa_std.zig").SA_STD_OK;
const constBytes = @import("../sa_std.zig").constBytes;
const fileGetPos = @import("../sa_std.zig").fileGetPos;
const filePread = @import("../sa_std.zig").filePread;
const filePreadAll = @import("../sa_std.zig").filePreadAll;
const filePwrite = @import("../sa_std.zig").filePwrite;
const filePwriteAll = @import("../sa_std.zig").filePwriteAll;
const fileSeekBy = @import("../sa_std.zig").fileSeekBy;
const fileSeekFromEnd = @import("../sa_std.zig").fileSeekFromEnd;
const finish = @import("../sa_std.zig").finish;
const finishErr = @import("../sa_std.zig").finishErr;
const getResourceLocked = @import("../sa_std.zig").getResourceLocked;
const mutBytes = @import("../sa_std.zig").mutBytes;
const pathBytes = @import("../sa_std.zig").pathBytes;
const policyAllows = @import("../sa_std.zig").policyAllows;
const registerResource = @import("../sa_std.zig").registerResource;
const registerResourceLocked = @import("../sa_std.zig").registerResourceLocked;
const saFsOpenFile = @import("../sa_std.zig").saFsOpenFile;
const sa_fs_metadata = @import("../sa_std.zig").sa_fs_metadata;
const sa_fs_metadata_json = @import("../sa_std.zig").sa_fs_metadata_json;
const sa_fs_read_dir_entries = @import("../sa_std.zig").sa_fs_read_dir_entries;
const sa_fs_read_dir_json = @import("../sa_std.zig").sa_fs_read_dir_json;
const sa_fs_read_file = @import("../sa_std.zig").sa_fs_read_file;
const sa_fs_read_file_base64 = @import("../sa_std.zig").sa_fs_read_file_base64;
const sa_fs_read_to_string = @import("../sa_std.zig").sa_fs_read_to_string;
const sa_std_close = @import("../sa_std.zig").sa_std_close;
const sa_std_read = @import("../sa_std.zig").sa_std_read;
const sa_std_write = @import("../sa_std.zig").sa_std_write;
const sio = @import("../sa_std.zig").sio;
const RawStat = @import("../sa_std.zig").RawStat;
const Timespec = @import("../sa_std.zig").Timespec;
const chownAmbient = @import("../sa_std.zig").chownAmbient;
const chownId = @import("../sa_std.zig").chownId;
const groupId = @import("../sa_std.zig").groupId;
const lxFchmodat = @import("../sa_std.zig").lxFchmodat;
const lxFutimens = @import("../sa_std.zig").lxFutimens;
const lxStatxNoFollow = @import("../sa_std.zig").lxStatxNoFollow;
const rawStatFromStatx = @import("../sa_std.zig").rawStatFromStatx;

pub export fn sa_std_fs_open_read(path_ptr: ?[*]const u8, path_len: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    const file = openReadFileForPath(path, 0) catch |err| return finishErr(err);
    errdefer file.close();
    const handle = registerResource(.{ .file = file }) catch |err| return finishErr(err);
    handle_ptr.* = handle;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_open_write(path_ptr: ?[*]const u8, path_len: u64, truncate: u32, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    // Write-surface bound acquisition (muse 55322).
    const file = openWriteFileForPath(path, .{ .accmode = .RDWR, .creat = true, .trunc = truncate != 0 }) catch |err| return finishErr(err);
    errdefer file.close();
    const handle = registerResource(.{ .file = file }) catch |err| return finishErr(err);
    handle_ptr.* = handle;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_remove(path_ptr: ?[*]const u8, path_len: u64) i32 {
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    removePath(path, .file) catch |err| return finishErr(err);
    return finish(SA_STD_OK);
}

pub const RemoveKind = enum { file, empty_dir, recursive };

pub fn removePath(path: []const u8, kind: RemoveKind) !void {
    const ctx = try fsPathContext(path, true);
    switch (ctx.policy.fs.mode) {
        .allow, .audit => switch (kind) {
            .file => try sio.cwd().deleteFile(path),
            .empty_dir => try sio.cwd().deleteDir(path),
            .recursive => try sio.cwd().deleteTree(path),
        },
        else => {
            // Scoped recursive removal walks descriptor-by-descriptor
            // beneath the pinned write grant (muse 59426); without an
            // installed scope (deny/ask token mode) it denies, as the
            // single-entry form does. Never a cwd-based tree walker.
            if (kind == .recursive)
                return @import("fs_read_scope.zig").removeTreeBound(std.heap.page_allocator, ctx, path);
            try @import("fs_read_scope.zig").unlinkEntry(std.heap.page_allocator, ctx, path, kind == .empty_dir);
        },
    }
}

fn fsPathContext(path: []const u8, write: bool) !*@import("../sa_policy.zig").PolicyContext {
    const p = @import("../sa_policy.zig");
    if (comptime @import("builtin").cpu.arch.isWasm()) @import("policy.zig").policyBootstrap();
    const ctx = p.active_context orelse return error.PolicyDenied;
    const now: i64 = @intCast(std.Io.Clock.awake.now(sio.io()).toNanoseconds());
    if (!p.gateInContext(ctx, std.heap.page_allocator, .{ .fs = .{ .path = path, .write = write } }, now))
        return error.PolicyDenied;
    return ctx;
}

const bound_scope = @import("fs_read_scope.zig");

fn fileFromFd(fd: i32) sio.File {
    return .{ .inner = .{ .handle = @as(std.posix.fd_t, @intCast(fd)), .flags = .{ .nonblocking = false } } };
}

/// Read-surface acquisition (muse 55272): allow/audit keep the
/// ambient host grant; allow-list acquires through the bound layer
/// (link escape denies with PolicyDenied = 10); deny/ask can only
/// have passed the gate on an identity-bound one-time token, so the
/// ambient open is verified against the identity captured before
/// the gate consumed that token.
pub fn openReadFileForPath(path: []const u8, extra_flags: u32) !sio.File {
    const a = std.heap.page_allocator;
    const linux = comptime @import("builtin").os.tag == .linux;
    // Identity pre-capture only where a token could authorize the
    // call (deny/ask); allow/audit/allow-list never consult it.
    const peek = @import("../sa_policy.zig").active_context;
    const token_path = linux and peek != null and peek.?.policy.fs.mode != .allow and peek.?.policy.fs.mode != .audit and peek.?.policy.fs.mode != .allow_list;
    const expected = if (token_path) bound_scope.identityForPath(a, path) catch null else null;
    const ctx = try fsPathContext(path, false);
    switch (ctx.policy.fs.mode) {
        .allow, .audit => {
            if (extra_flags != 0) return saFsOpenFile(path, 1, 0o666, extra_flags);
            return sio.cwd().openFile(path, .{ .mode = .read_only });
        },
        .allow_list => {
            const obj = try bound_scope.openBoundRead(a, ctx, path, extra_flags);
            return fileFromFd(obj.fd);
        },
        else => {
            if (comptime !linux) return sio.cwd().openFile(path, .{ .mode = .read_only });
            const want = expected orelse return error.PolicyDenied;
            const obj = try bound_scope.openAmbientVerified(a, path, extra_flags, want, false);
            return fileFromFd(obj.fd);
        },
    }
}

/// Directory descriptor for read_dir, same routing as above.
pub fn openDirFdForRead(path: []const u8) !i32 {
    if (comptime @import("builtin").os.tag != .linux) return error.Unsupported;
    const a = std.heap.page_allocator;
    const peek = @import("../sa_policy.zig").active_context;
    const token_path = peek != null and peek.?.policy.fs.mode != .allow and peek.?.policy.fs.mode != .audit and peek.?.policy.fs.mode != .allow_list;
    const expected = if (token_path) bound_scope.identityForPath(a, path) catch null else null;
    const ctx = try fsPathContext(path, false);
    switch (ctx.policy.fs.mode) {
        .allow, .audit => {
            const z = try a.dupeSentinel(u8, path, 0);
            defer a.free(z);
            const rc = std.os.linux.open(z.ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
            switch (std.os.linux.errno(rc)) {
                .SUCCESS => return @intCast(rc),
                .NOTDIR => return error.NotDir,
                .ACCES, .PERM => return error.AccessDenied,
                else => return error.FileNotFound,
            }
        },
        .allow_list => return (try bound_scope.openBoundDir(a, ctx, path)).fd,
        else => {
            const want = expected orelse return error.PolicyDenied;
            return (try bound_scope.openAmbientVerified(a, path, 0, want, true)).fd;
        },
    }
}

pub fn readWholeFile(path: []const u8, cap: usize) ![]u8 {
    const ctx = try fsPathContext(path, false);
    // smp, not page: per-file buffers must not mmap a page each;
    // callers record this allocator in the buffer resource.
    const a = std.heap.smp_allocator;
    switch (ctx.policy.fs.mode) {
        .allow, .audit => {
            const file = try sio.cwd().openFile(path, .{ .mode = .read_only });
            defer file.close();
            return file.readToEndAlloc(a, cap);
        },
        else => return @import("fs_read_scope.zig").readBoundBytes(a, ctx, path, cap),
    }
}

// Returns metadata only for the authorized object. Global fs.allow/audit
// deliberately remains an unconfined host grant, with its usual semantics.
fn metadataSize(path: []const u8) !u64 {
    const ctx = try fsPathContext(path, false);
    const a = std.heap.page_allocator;
    return switch (ctx.policy.fs.mode) {
        .allow, .audit => (try sio.cwd().statFile(path)).size,
        else => @import("fs_read_scope.zig").boundSize(a, ctx, path),
    };
}

pub export fn sa_std_fs_exists(path_ptr: ?[*]const u8, path_len: u64) i32 {
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    _ = metadataSize(path) catch |err| return finishErr(err);
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_try_exists(path_ptr: ?[*]const u8, path_len: u64, out_exists: ?*u8) i32 {
    const exists_ptr = out_exists orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    exists_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    _ = metadataSize(path) catch |err| switch (err) {
        error.FileNotFound => return finish(SA_STD_OK),
        else => return finishErr(err),
    };
    exists_ptr.* = 1;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_len(path_ptr: ?[*]const u8, path_len: u64, out_len: ?*u64) i32 {
    const len_ptr = out_len orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    len_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    len_ptr.* = metadataSize(path) catch |err| return finishErr(err);
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_open_options(path_ptr: ?[*]const u8, path_len: u64, flags: u32, create_mode: u32, custom_flags: u32, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    // Flags 2/4/8/16 (write/create/truncate/append) mutate the file;
    // a read-only open (flags == 1) is a read. Same central gate as
    // sa_std_fs_open_read / sa_std_fs_open_write.
    const wants_write = (flags & (2 | 4 | 8 | 16)) != 0;
    if (!wants_write) {
        // Read-only open is read-surface acquisition (muse 55272).
        const file = openReadFileForPath(path, custom_flags) catch |err| return finishErr(err);
        const handle = registerResource(.{ .file = file }) catch |err| {
            file.close();
            return finishErr(err);
        };
        handle_ptr.* = handle;
        return finish(SA_STD_OK);
    }
    // Write branch is write-surface bound acquisition (muse 55322).
    const file = openWriteFileForPath(path, .{
        .accmode = if ((flags & 1) != 0 and (flags & (2 | 16)) != 0) .RDWR else if ((flags & (2 | 16)) != 0) .WRONLY else .RDONLY,
        .creat = (flags & 4) != 0,
        .trunc = (flags & 8) != 0,
        .append = (flags & 16) != 0,
        .mode = create_mode,
        .extra_flags = custom_flags,
    }) catch |err| return finishErr(err);
    const handle = registerResource(.{ .file = file }) catch |err| {
        file.close();
        return finishErr(err);
    };
    handle_ptr.* = handle;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_open_create_excl(path_ptr: ?[*]const u8, path_len: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    const file = openWriteFileForPath(path, .{ .accmode = .RDWR, .creat = true, .excl = true }) catch |err| return finishErr(err);
    const handle = registerResource(.{ .file = file }) catch |err| {
        file.close();
        return finishErr(err);
    };
    handle_ptr.* = handle;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_file_from_raw_fd(fd: i32, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    if (!sa_std.sa_policy.allowsUnconfinedHostInterop()) return finish(sa_std.SA_STD_ERR_PERMISSION_DENIED);
    if (fd < 0) return finish(SA_STD_ERR_INVALID_ARGUMENT);

    const file = sio.File{ .inner = .{ .handle = @as(std.posix.fd_t, @intCast(fd)), .flags = .{ .nonblocking = false } } };
    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer sa_std.registry_mutex.unlock();
    const handle = registerResourceLocked(.{ .file = file }) catch |err| {
        file.close();
        return finishErr(err);
    };
    handle_ptr.* = handle;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_file_read(handle: u64, out: ?[*]u8, cap: u64, out_read: ?*u64) i32 {
    return sa_std_read(handle, out, cap, out_read);
}

pub export fn sa_std_fs_file_read_at(handle: u64, out: ?[*]u8, cap: u64, offset: u64, out_read: ?*u64) i32 {
    if (out_read) |ptr| ptr.* = 0;
    const out_ptr = out_read orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    const buffer = mutBytes(out, cap) catch |err| return finishErr(err);
    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(handle) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    return switch (resource.*) {
        .file => |f| {
            const read_len = filePread(f, buffer, offset) catch |err| return finishErr(err);
            out_ptr.* = @as(u64, @intCast(read_len));
            return finish(SA_STD_OK);
        },
        else => finish(SA_STD_ERR_INVALID_HANDLE),
    };
}

pub export fn sa_std_fs_file_read_exact_at(handle: u64, out: ?[*]u8, len: u64, offset: u64) i32 {
    const buffer = mutBytes(out, len) catch |err| return finishErr(err);
    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(handle) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    return switch (resource.*) {
        .file => |f| {
            const read_len = filePreadAll(f, buffer, offset) catch |err| return finishErr(err);
            if (read_len != buffer.len) return finish(SA_STD_ERR_TRUNCATED);
            return finish(SA_STD_OK);
        },
        else => finish(SA_STD_ERR_INVALID_HANDLE),
    };
}

pub export fn sa_std_fs_file_write(handle: u64, out: ?[*]const u8, len: u64, out_written: ?*u64) i32 {
    return sa_std_write(handle, out, len, out_written);
}

pub export fn sa_std_fs_file_write_at(handle: u64, out: ?[*]const u8, len: u64, offset: u64, out_written: ?*u64) i32 {
    if (out_written) |ptr| ptr.* = 0;
    const out_ptr = out_written orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    const buffer = constBytes(out, len) catch |err| return finishErr(err);
    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(handle) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    return switch (resource.*) {
        .file => |f| {
            const write_len = filePwrite(f, buffer, offset) catch |err| return finishErr(err);
            out_ptr.* = @as(u64, @intCast(write_len));
            return finish(SA_STD_OK);
        },
        else => finish(SA_STD_ERR_INVALID_HANDLE),
    };
}

pub export fn sa_std_fs_file_write_all_at(handle: u64, out: ?[*]const u8, len: u64, offset: u64) i32 {
    const buffer = constBytes(out, len) catch |err| return finishErr(err);
    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(handle) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    return switch (resource.*) {
        .file => |f| {
            filePwriteAll(f, buffer, offset) catch |err| return finishErr(err);
            return finish(SA_STD_OK);
        },
        else => finish(SA_STD_ERR_INVALID_HANDLE),
    };
}

pub export fn sa_std_fs_file_seek(handle: u64, whence: u32, offset: i64, out_pos: ?*u64) i32 {
    const pos_ptr = out_pos orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    pos_ptr.* = 0;
    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(handle) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    return switch (resource.*) {
        .file => |f| {
            const seek_result = switch (whence) {
                0 => f.seekTo(@as(u64, @intCast(offset))),
                1 => fileSeekBy(f, offset),
                2 => fileSeekFromEnd(f, offset),
                else => return finish(SA_STD_ERR_INVALID_ARGUMENT),
            };
            seek_result catch |err| return finishErr(err);
            pos_ptr.* = fileGetPos(f) catch |err| return finishErr(err);
            return finish(SA_STD_OK);
        },
        else => finish(SA_STD_ERR_INVALID_HANDLE),
    };
}

pub export fn sa_std_fs_read_file(path_ptr: ?[*]const u8, path_len: u64, max_bytes: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const result = sa_fs_read_file(path_ptr, path_len, max_bytes);
    if (result.status != SA_STD_OK) return finish(result.status);
    handle_ptr.* = result.value;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_read_to_string(path_ptr: ?[*]const u8, path_len: u64, max_bytes: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const result = sa_fs_read_to_string(path_ptr, path_len, max_bytes);
    if (result.status != SA_STD_OK) return finish(result.status);
    handle_ptr.* = result.value;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_read_file_base64(path_ptr: ?[*]const u8, path_len: u64, max_bytes: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const result = sa_fs_read_file_base64(path_ptr, path_len, max_bytes);
    if (result.status != SA_STD_OK) return finish(result.status);
    handle_ptr.* = result.value;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_read_dir_json(path_ptr: ?[*]const u8, path_len: u64, max_entries: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const result = sa_fs_read_dir_json(path_ptr, path_len, max_entries);
    if (result.status != SA_STD_OK) return finish(result.status);
    handle_ptr.* = result.value;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_read_dir_entries(path_ptr: ?[*]const u8, path_len: u64, max_entries: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const result = sa_fs_read_dir_entries(path_ptr, path_len, max_entries);
    if (result.status != SA_STD_OK) return finish(result.status);
    handle_ptr.* = result.value;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_dir_entries_get(handle: u64, index: u64, out_entry_handle: ?*u64) i32 {
    const out_handle_ptr = out_entry_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    out_handle_ptr.* = 0;

    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(handle) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    return switch (resource.*) {
        .dir_entries => |*entries| blk: {
            const idx = std.math.cast(usize, index) orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
            if (idx >= entries.entries.len) return finish(SA_STD_ERR_INVALID_ARGUMENT);
            const snapshot = entries.entries[idx];
            const owned_name = std.heap.smp_allocator.dupe(u8, snapshot.name) catch |err| return finishErr(err);
            const entry_handle = registerResourceLocked(.{ .dir_entry = .{
                .allocator = std.heap.smp_allocator,
                .name = owned_name,
                .kind = snapshot.kind,
                .ino = snapshot.ino,
            } }) catch |err| {
                std.heap.smp_allocator.free(owned_name);
                return finishErr(err);
            };
            out_handle_ptr.* = entry_handle;
            break :blk finish(SA_STD_OK);
        },
        else => finish(SA_STD_ERR_INVALID_HANDLE),
    };
}

pub export fn sa_std_fs_metadata(path_ptr: ?[*]const u8, path_len: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const result = sa_fs_metadata(path_ptr, path_len);
    if (result.status != SA_STD_OK) return finish(result.status);
    handle_ptr.* = result.value;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_metadata_json(path_ptr: ?[*]const u8, path_len: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const result = sa_fs_metadata_json(path_ptr, path_len);
    if (result.status != SA_STD_OK) return finish(result.status);
    handle_ptr.* = result.value;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_metadata_free(handle: u64) i32 {
    return sa_std_close(handle);
}

pub export fn sa_std_fs_canonicalize(path_ptr: ?[*]const u8, path_len: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    // muse 55061: canonicalize leaks the real path/link target; read gate.
    // muse 55272: allow-list canonicalizes the bound object, so a
    // link component denies instead of leaking the target path.
    const ctx = fsPathContext(path, false) catch |err| return finishErr(err);
    const bytes = switch (ctx.policy.fs.mode) {
        .allow_list => bound_scope.canonicalizeBound(std.heap.page_allocator, ctx, path) catch |err| return finishErr(err),
        else => sio.cwd().realpathAlloc(std.heap.page_allocator, path) catch |err| return finishErr(err),
    };
    const handle = registerResource(.{ .buffer = .{ .allocator = std.heap.page_allocator, .bytes = bytes } }) catch |err| {
        std.heap.page_allocator.free(bytes);
        return finishErr(err);
    };
    handle_ptr.* = handle;
    return finish(SA_STD_OK);
}

pub export fn sa_std_fs_read_link(path_ptr: ?[*]const u8, path_len: u64, out_handle: ?*u64) i32 {
    const handle_ptr = out_handle orelse return finish(SA_STD_ERR_INVALID_ARGUMENT);
    handle_ptr.* = 0;
    const path = pathBytes(path_ptr, path_len) catch |err| return finishErr(err);
    // muse 55272: allow-list reads the leaf link under the pinned
    // parent; the parent chain cannot escape through a link.
    const ctx = fsPathContext(path, false) catch |err| return finishErr(err);
    const bytes = switch (ctx.policy.fs.mode) {
        .allow_list => bound_scope.readLinkBound(std.heap.page_allocator, ctx, path) catch |err| return finishErr(err),
        else => blk: {
            var stack_buf: [sio.max_path_bytes]u8 = undefined;
            const target = sio.cwd().readLink(path, stack_buf[0..]) catch |err| return finishErr(err);
            break :blk std.heap.page_allocator.dupe(u8, target) catch |err| return finishErr(err);
        },
    };
    const handle = registerResource(.{ .buffer = .{ .allocator = std.heap.page_allocator, .bytes = bytes } }) catch |err| {
        std.heap.page_allocator.free(bytes);
        return finishErr(err);
    };
    handle_ptr.* = handle;
    return finish(SA_STD_OK);
}

// ---------------------------------------------------------------------
// Write-surface acquisition (muse 55322), mirroring the read
// surface: allow/audit keep the ambient host grant; allow-list
// acquires/mutates through the bound layer (parent fd + leaf name,
// link escape denies with PolicyDenied = 10); deny/ask can only
// have passed the gate on an identity-bound one-time token, so an
// ambient write open is verified against the identity captured
// before the gate consumed that token. Non-open mutations in
// deny/ask execute ambiently after the identity-token gate (the
// object must already exist for a token to match, so creation of
// a new object cannot be token-authorized; the check-use window
// is registered, as with canonicalize/read_link on the read side).

pub const WriteSpec = bound_scope.WriteSpec;

fn ambientWriteFile(path: []const u8, spec: WriteSpec) !sio.File {
    if (comptime @import("builtin").os.tag == .linux) {
        const linux = std.os.linux;
        const a = std.heap.page_allocator;
        const z = try a.dupeSentinel(u8, path, 0);
        defer a.free(z);
        var flags: linux.O = @bitCast(spec.extra_flags & ~@as(u32, 0x3));
        flags.ACCMODE = spec.accmode;
        flags.CREAT = spec.creat;
        flags.TRUNC = spec.trunc;
        flags.APPEND = spec.append;
        flags.EXCL = spec.excl;
        flags.CLOEXEC = true;
        const rc = linux.open(z.ptr, flags, @intCast(spec.mode));
        switch (linux.errno(rc)) {
            .SUCCESS => return fileFromFd(@intCast(rc)),
            .NOENT => return error.FileNotFound,
            .EXIST => return error.PathAlreadyExists,
            .ISDIR => return error.IsDir,
            .NOTDIR => return error.NotDir,
            .ACCES, .PERM => return error.AccessDenied,
            else => return error.InputOutput,
        }
    }
    // Non-Linux host grant (Windows bound is a separate item):
    // preserve the previous createFile/openFile behaviour.
    if (spec.creat) {
        return sio.cwd().createFile(path, .{
            .read = spec.accmode != .WRONLY,
            .truncate = spec.trunc,
            .exclusive = spec.excl,
        });
    }
    return sio.cwd().openFile(path, .{
        .mode = if (spec.accmode == .WRONLY) .write_only else .read_write,
    });
}

pub fn openWriteFileForPath(path: []const u8, spec: WriteSpec) !sio.File {
    const a = std.heap.page_allocator;
    const linux = comptime @import("builtin").os.tag == .linux;
    const peek = @import("../sa_policy.zig").active_context;
    const token_path = linux and peek != null and peek.?.policy.fs.mode != .allow and peek.?.policy.fs.mode != .audit and peek.?.policy.fs.mode != .allow_list;
    const expected = if (token_path) bound_scope.identityForPath(a, path) catch null else null;
    const ctx = try fsPathContext(path, true);
    switch (ctx.policy.fs.mode) {
        .allow, .audit => return ambientWriteFile(path, spec),
        .allow_list => {
            if (comptime !linux) return ambientWriteFile(path, spec);
            const obj = try bound_scope.openBoundWrite(a, ctx, path, spec);
            return fileFromFd(obj.fd);
        },
        else => {
            if (comptime !linux) return ambientWriteFile(path, spec);
            const want = expected orelse return error.PolicyDenied;
            const obj = try bound_scope.openAmbientVerifiedWrite(a, path, spec, want);
            return fileFromFd(obj.fd);
        },
    }
}

/// Whole-file write (create/truncate) through write acquisition.
pub fn writeWholeFile(path: []const u8, bytes: []const u8) !void {
    const file = try openWriteFileForPath(path, .{ .accmode = .RDWR, .creat = true, .trunc = true });
    defer file.close();
    try file.writeAll(bytes);
}

pub const MkdirKind = enum { make_path, make_path_mode, mkdir_p, create_dir, create_dir_mode };

pub fn mkdirForPath(path: []const u8, mode: u32, kind: MkdirKind) !void {
    const ctx = try fsPathContext(path, true);
    const parents = kind == .make_path or kind == .make_path_mode or kind == .mkdir_p;
    if (ctx.policy.fs.mode == .allow_list and comptime @import("builtin").os.tag == .linux) {
        return bound_scope.mkdirBound(std.heap.page_allocator, ctx, path, mode, parents);
    }
    switch (kind) {
        .make_path => try sio.cwd().makePath(path),
        .make_path_mode => try @import("../sa_std.zig").mkdirPathWithMode(path, @intCast(mode)),
        .mkdir_p => try @import("../sa_std.zig").mkdirP(path),
        .create_dir => try sio.cwd().makeDir(path),
        .create_dir_mode => try @import("../sa_std.zig").lxMkdirat(std.posix.AT.FDCWD, path, @intCast(mode)),
    }
}

pub fn renameForPath(from: []const u8, to: []const u8) !void {
    const ctx = try fsPathContext(from, true);
    _ = try fsPathContext(to, true);
    if (ctx.policy.fs.mode == .allow_list and comptime @import("builtin").os.tag == .linux) {
        return bound_scope.renameBound(std.heap.page_allocator, ctx, from, to);
    }
    try sio.cwd().rename(from, sio.cwd(), to);
}

pub fn symlinkForPath(target: []const u8, link: []const u8) !void {
    const ctx = try fsPathContext(link, true);
    if (ctx.policy.fs.mode == .allow_list and comptime @import("builtin").os.tag == .linux) {
        return bound_scope.symlinkBound(std.heap.page_allocator, ctx, target, link);
    }
    try sio.cwd().symLink(target, link, .{});
}

pub fn hardLinkForPath(from: []const u8, to: []const u8) !void {
    const ctx = try fsPathContext(from, true);
    _ = try fsPathContext(to, true);
    if (ctx.policy.fs.mode == .allow_list and comptime @import("builtin").os.tag == .linux) {
        return bound_scope.hardLinkBound(std.heap.page_allocator, ctx, from, to);
    }
    try @import("../sa_std.zig").lxLink(from, to);
}

pub fn mkfifoForPath(path: []const u8, mode: u32) !void {
    const ctx = try fsPathContext(path, true);
    if (ctx.policy.fs.mode == .allow_list and comptime @import("builtin").os.tag == .linux) {
        return bound_scope.mkfifoBound(std.heap.page_allocator, ctx, path, mode);
    }
    if (comptime @import("builtin").os.tag == .linux) {
        const linux = std.os.linux;
        const a = std.heap.page_allocator;
        const z = try a.dupeSentinel(u8, path, 0);
        defer a.free(z);
        const rc = linux.mknodat(linux.AT.FDCWD, z.ptr, linux.S.IFIFO | mode, 0);
        switch (linux.errno(rc)) {
            .SUCCESS => return,
            .EXIST => return error.PathAlreadyExists,
            .NOENT => return error.FileNotFound,
            .ACCES, .PERM => return error.AccessDenied,
            else => return error.InputOutput,
        }
    }
    return error.Unsupported;
}

/// Copy through bound acquisition on both ends: the source is
/// read-acquired first (a link-escape source denies before the
/// destination is created or truncated), the destination is
/// write-acquired, bytes stream descriptor to descriptor, and
/// the source permission bits are applied to the destination.
pub fn copyFileForPath(from: []const u8, to: []const u8) !void {
    const src = try openReadFileForPath(from, 0);
    defer src.close();
    const dst = try openWriteFileForPath(to, .{ .accmode = .RDWR, .creat = true, .trunc = true });
    defer dst.close();
    var buf: [8192]u8 = undefined;
    while (true) {
        const n = try src.read(&buf);
        if (n == 0) break;
        try dst.writeAll(buf[0..n]);
    }
    if (comptime @import("builtin").os.tag == .linux) {
        const linux = std.os.linux;
        var st: linux.Statx = undefined;
        const rc = linux.statx(src.inner.handle, "", linux.AT.EMPTY_PATH, .{ .MODE = true }, &st);
        if (linux.errno(rc) == .SUCCESS and st.mask.MODE) {
            _ = linux.fchmod(dst.inner.handle, @intCast(st.mode & 0o7777));
        }
    }
}

// ---------------------------------------------------------------------
// Metadata-surface acquisition (muse 55457), mirroring the read and
// write surfaces: allow/audit keep the ambient host grant;
// allow-list acts through the bound layer (parent fd + leaf name /
// pinned identity, link escape denies with PolicyDenied = 10);
// deny/ask follow-semantics mutations can only have passed the
// gate on an identity-bound one-time token, so the ambient
// descriptor is verified against the identity captured before the
// gate consumed that token. Non-open metadata reads (lstat,
// lchown) execute ambiently after the identity-token gate, as
// with canonicalize/read_link on the read side; the check-use
// window is registered.

fn tokenExpectedIdentity(path: []const u8) ?bound_scope.Identity {
    const linux = comptime @import("builtin").os.tag == .linux;
    const peek = @import("../sa_policy.zig").active_context;
    const token_path = linux and peek != null and peek.?.policy.fs.mode != .allow and peek.?.policy.fs.mode != .audit and peek.?.policy.fs.mode != .allow_list;
    if (!token_path) return null;
    return bound_scope.identityForPath(std.heap.page_allocator, path) catch null;
}

pub fn metadataForPath(path: []const u8) !RawStat {
    const ctx = try fsPathContext(path, false);
    if (ctx.policy.fs.mode == .allow_list and comptime @import("builtin").os.tag == .linux) {
        return rawStatFromStatx(try bound_scope.metadataBound(std.heap.page_allocator, ctx, path));
    }
    return lxStatxNoFollow(path);
}

pub fn setPermissionsForPath(path: []const u8, mode: u32) !void {
    const expected = tokenExpectedIdentity(path);
    const ctx = try fsPathContext(path, true);
    const linux = comptime @import("builtin").os.tag == .linux;
    switch (ctx.policy.fs.mode) {
        .allow, .audit => try lxFchmodat(std.posix.AT.FDCWD, path, @as(std.posix.mode_t, @intCast(mode))),
        .allow_list => {
            if (comptime !linux) return lxFchmodat(std.posix.AT.FDCWD, path, @as(std.posix.mode_t, @intCast(mode)));
            try bound_scope.chmodBound(std.heap.page_allocator, ctx, path, mode);
        },
        else => {
            if (comptime !linux) return lxFchmodat(std.posix.AT.FDCWD, path, @as(std.posix.mode_t, @intCast(mode)));
            const want = expected orelse return error.PolicyDenied;
            try bound_scope.chmodAmbientVerified(std.heap.page_allocator, path, mode, want);
        },
    }
}

fn ambientSetTimes(path: []const u8, times: *const [2]Timespec) !void {
    const file = try sio.cwd().openFile(path, .{ .mode = .read_only });
    defer file.close();
    try lxFutimens(file.inner.handle, times);
}

pub fn setTimesForPath(path: []const u8, accessed: Timespec, modified: Timespec) !void {
    const expected = tokenExpectedIdentity(path);
    const ctx = try fsPathContext(path, true);
    const linux = comptime @import("builtin").os.tag == .linux;
    var times = [2]Timespec{ accessed, modified };
    switch (ctx.policy.fs.mode) {
        .allow, .audit => try ambientSetTimes(path, &times),
        .allow_list => {
            if (comptime !linux) return ambientSetTimes(path, &times);
            try bound_scope.utimensBound(std.heap.page_allocator, ctx, path, &times);
        },
        else => {
            if (comptime !linux) return ambientSetTimes(path, &times);
            const want = expected orelse return error.PolicyDenied;
            try bound_scope.utimensAmbientVerified(std.heap.page_allocator, path, &times, want);
        },
    }
}

pub fn chownForPath(path: []const u8, uid: u32, gid: u32, has_uid: u32, has_gid: u32, nofollow: bool) !void {
    const expected = if (nofollow) null else tokenExpectedIdentity(path);
    const ctx = try fsPathContext(path, true);
    const linux = comptime @import("builtin").os.tag == .linux;
    const uid_v: u32 = @intCast(chownId(uid, has_uid));
    const gid_v: u32 = @intCast(groupId(gid, has_gid));
    switch (ctx.policy.fs.mode) {
        .allow, .audit => try chownAmbient(path, uid_v, gid_v, nofollow),
        .allow_list => {
            if (comptime !linux) return chownAmbient(path, uid_v, gid_v, nofollow);
            try bound_scope.chownBound(std.heap.page_allocator, ctx, path, uid_v, gid_v, nofollow);
        },
        else => {
            // lchown is a non-open mutation: ambient after the
            // identity-token gate (registered window, as above).
            if (nofollow or comptime !linux) return chownAmbient(path, uid_v, gid_v, nofollow);
            const want = expected orelse return error.PolicyDenied;
            try bound_scope.chownAmbientVerified(std.heap.page_allocator, path, uid_v, gid_v, want);
        },
    }
}
