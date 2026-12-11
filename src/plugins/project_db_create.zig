//! Create-only publication of a native empty DB catalog. Caller has already
//! authorized every named read/create/write; no path, descriptor or reader
//! callback from the plugin is used for storage access here.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const sio = @import("sio");
const Root = @import("project_root_object.zig").Root;

pub const Request = extern struct {
    table_ptr: [*]const u8,
    table_len: usize,
    schema_sha: [32]u8,
    iface_ptr: [*]const u8,
    iface_len: usize,
    meta_ptr: [*]const u8,
    meta_len: usize,
    manifest_ptr: [*]const u8,
    manifest_len: usize,
};
/// All buffers consumed by catalog validation and publication belong to the
/// invocation. The caller can finish with its legitimate request memory;
/// this proposal does not depend on the foreign allocator or later reuse.
pub fn ownRequest(arena:*std.heap.ArenaAllocator,header:Request)!Request {
    if(header.table_len==0 or header.table_len>128 or header.iface_len==0 or header.iface_len>1024*1024 or
        header.meta_len==0 or header.meta_len>1024*1024 or header.manifest_len==0 or header.manifest_len>32768)return error.BadInput;
    const a=arena.allocator();
    var result=header;
    result.table_ptr=(try a.dupe(u8,header.table_ptr[0..header.table_len])).ptr;
    result.iface_ptr=(try a.dupe(u8,header.iface_ptr[0..header.iface_len])).ptr;
    result.meta_ptr=(try a.dupe(u8,header.meta_ptr[0..header.meta_len])).ptr;
    result.manifest_ptr=(try a.dupe(u8,header.manifest_ptr[0..header.manifest_len])).ptr;
    return result;
}
pub const Response = extern struct { publication: u32 };
pub const Result = enum(u32) { not_published = 0, confirmed = 1, uncertain = 2, already_present = 3 };
pub const Names = [7][]const u8;
const suffixes = [_][]const u8{ ".sadb-schema", ".meta", ".wal", ".write.lock", ".sai", ".meta.0", ".manifest" };

pub fn names(a: std.mem.Allocator, table: []const u8) !Names {
    if (table.len == 0 or table.len > 128 or !(std.ascii.isAlphabetic(table[0]) or table[0] == '_')) return error.BadInput;
    for (table[1..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return error.BadInput;
    var result: Names = undefined;
    for (suffixes, 0..) |suffix, i| result[i] = try std.fmt.allocPrint(a, "{s}{s}", .{ table, suffix });
    return result;
}

fn sameDigest(bytes: []const u8, expected: [32]u8) bool {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.mem.eql(u8, &digest, &expected);
}

pub fn shape(a: std.mem.Allocator, req: *const Request, table: []const u8, paths: Names) !void {
    if (req.iface_len == 0 or req.iface_len > 1024 * 1024 or req.meta_len == 0 or req.meta_len > 1024 * 1024 or
        req.manifest_len == 0 or req.manifest_len > 32 * 1024) return error.BadInput;
    const M = struct { magic: []const u8, version: u32, table_name: []const u8, epoch: u64, meta_path: []const u8, meta_sha256: []const u8, meta_bytes: u64 };
    const header = std.json.parseFromSlice(M, a, req.manifest_ptr[0..req.manifest_len], .{}) catch return error.BadInput;
    defer header.deinit();
    const m = header.value;
    var digest: [32]u8 = undefined;
    const raw = req.meta_ptr[0..req.meta_len];
    std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
    if (!std.mem.eql(u8, m.magic, "sa-db-table-manifest") or m.version != 1 or m.epoch != 0 or !std.mem.eql(u8, m.table_name, table) or
        !std.mem.eql(u8, m.meta_path, paths[5]) or m.meta_bytes != raw.len or !std.mem.eql(u8, m.meta_sha256, &std.fmt.bytesToHex(digest, .lower))) return error.BadInput;
    const Meta = struct { magic: []const u8, version: u32, table_name: []const u8, schema_path: []const u8, schema_hash: []const u8, epoch: u64, row_count: u64, locked: bool, next_segment_id: u64, segments: []const std.json.Value, indexes: []const std.json.Value, dicts: []const std.json.Value, blobs: []const std.json.Value };
    const metadata = std.json.parseFromSlice(Meta, a, raw, .{ .ignore_unknown_fields = true }) catch return error.BadInput;
    defer metadata.deinit();
    const v = metadata.value;
    if (!std.mem.eql(u8, v.magic, "sa-db-table-meta") or v.version != 1 or v.epoch != 0 or v.row_count != 0 or v.locked or v.next_segment_id != 0 or
        v.segments.len != 0 or v.indexes.len != 0 or v.dicts.len != 0 or v.blobs.len != 0 or !std.mem.eql(u8, v.table_name, table) or
        !std.mem.eql(u8, v.schema_path, paths[0]) or !std.mem.eql(u8, v.schema_hash, &std.fmt.bytesToHex(req.schema_sha, .lower))) return error.BadInput;
}

pub fn sync(fd: i32) !void {
    while (true) switch (linux.errno(linux.fsync(fd))) {
        .SUCCESS => return,
        .INTR => continue,
        else => return error.IoFailed,
    };
}

pub fn prepared(parent: i32, bytes: []const u8) !i32 {
    const fd: i32 = while (true) {
        // Prepare anonymously: missing grants or an unsupported filesystem
        // cannot unexpectedly truncate or create a user-visible output.
        const rc = linux.openat(parent, ".", .{ .TMPFILE = true, .DIRECTORY = true, .ACCMODE = .RDWR, .CLOEXEC = true }, 0o600);
        switch (linux.errno(rc)) {
            .SUCCESS => break @intCast(rc),
            .INTR => continue,
            else => return error.IoFailed,
        }
    };
    errdefer _ = linux.close(fd);
    var pos: usize = 0;
    while (pos < bytes.len) {
        const n = linux.write(fd, bytes[pos..].ptr, bytes.len - pos);
        switch (linux.errno(n)) {
            .SUCCESS => {
                if (n == 0 or n > bytes.len - pos) return error.IoFailed;
                pos += n;
            },
            .INTR => continue,
            else => return error.IoFailed,
        }
    }
    try sync(fd);
    return fd;
}

pub fn attachNew(parent: i32, fd: i32, name: [:0]const u8) !bool {
    while (true) switch (linux.errno(linux.linkat(fd, "", parent, name.ptr, linux.AT.EMPTY_PATH))) {
        .SUCCESS => return true,
        .EXIST => return false,
        .INTR => continue,
        else => return error.IoFailed,
    };
}

pub fn publish(root: Root, a: std.mem.Allocator, paths: Names, req: *const Request) !Result {
    const data=[_][]const u8{"",req.iface_ptr[0..req.iface_len],req.meta_ptr[0..req.meta_len],req.manifest_ptr[0..req.manifest_len]};
    return publishFresh(root,a,&paths,3,&data,req.schema_sha);
}

/// The catalogue shape and every grant have already been checked. The first
/// output is the private election and the last the final manifest. No target
/// is replaced; each candidate is fully prepared before the first link.
pub fn publishFresh(root:Root,a:std.mem.Allocator,paths:[]const []const u8,first:usize,data:[]const []const u8,source_sha:[32]u8)!Result{
    if(data.len<4 or data.len>6 or first==0 or first>=paths.len or paths.len-first!=data.len or data[0].len!=0)return error.BadInput;
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const pinned = root.fd orelse return error.PolicyDenied;
    // Fixed "." resolves the already-held directory, not a process cwd.
    const parent: i32 = while (true) {
        const rc = linux.openat(pinned, ".", .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
        switch (linux.errno(rc)) {
            .SUCCESS => break @intCast(rc),
            .INTR => continue,
            else => return error.IoFailed,
        }
    };
    defer _ = linux.close(parent);
    for (paths[1..]) |path| if (try root.hasLeaf(a, path)) return .already_present;
    const source = try root.read(a, paths[0]);
    defer a.free(source);
    if (!sameDigest(source, source_sha)) return error.SourceChanged;
    var fds: [6]i32 = undefined;
    var count: usize = 0;
    defer for (fds[0..count]) |fd| {
        _ = linux.close(fd);
    };
    var leaves: [6][:0]const u8 = undefined;
    for (data, paths[first..], 0..) |bytes, path, i| {
        leaves[i] = try a.dupeSentinel(u8, path, 0);
        fds[i] = try prepared(parent, bytes);
        count += 1;
    }
    // Use the same Linux flock as the native engine, before its new name
    // becomes observable. Existing lock/data files are never replaced.
    const lock: std.Io.File = .{ .handle = fds[0], .flags = .{ .nonblocking = false } };
    try lock.lock(sio.io(), .exclusive);
    defer lock.unlock(sio.io());
    if (!(try attachNew(parent, fds[0], leaves[0]))) return .already_present;
    // At least the election file is visible now. Any further unconfirmed
    // failure leaves a recovery/reconciliation task, not a safe blind retry.
    for (paths[1..], 1..) |path, i| {
        if (i != first and (root.hasLeaf(a, path) catch return .uncertain)) return .uncertain;
    }
    for (1..data.len-1) |i| if (!(attachNew(parent, fds[i], leaves[i]) catch return .uncertain)) return .uncertain;
    sync(parent) catch return .uncertain;
    const latest = root.read(a, paths[0]) catch return .uncertain;
    defer a.free(latest);
    if (!sameDigest(latest, source_sha)) return .uncertain;
    // Manifest is the final publication point; no existing file is replaced.
    if (!(attachNew(parent, fds[data.len-1], leaves[data.len-1]) catch return .uncertain)) return .uncertain;
    sync(parent) catch return .uncertain;
    for (fds[0..count], paths[first..]) |fd, path| if (!(root.stillSameLeaf(a, path, fd) catch return .uncertain)) return .uncertain;
    return .confirmed;
}
