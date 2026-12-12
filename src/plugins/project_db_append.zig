//! A conditional, single plain-row append on a fixed table namespace. No user
//! pathname or raw descriptor crosses the broker ABI. Invalid/stale views do
//! not write any business data; a possibly published row never gets a zero-risk retry.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const sio = @import("sio");
const Root = @import("project_root_object.zig").Root;
const catalog = @import("project_db_create.zig");
pub const Request = extern struct {
    table_ptr: [*]const u8,
    table_len: usize,
    disk_epoch: u64,
    before_rows: u64,
    before_epoch: u64,
    wal_len: u64,
    wal_present: u32,
    manifest_sha: [32]u8,
    meta_sha: [32]u8,
    wal_sha: [32]u8,
    frame_ptr: [*]const u8,
    frame_len: usize,
};
pub const Response = extern struct { state: u32, rows: u64, epoch: u64 };
pub const State = enum(u32) { not_published = 0, confirmed = 1, uncertain = 2, stale = 3, unsupported = 4, busy = 5, constraint = 6 };
pub const Names = [9][]const u8;
pub fn names(a: std.mem.Allocator, table: []const u8, epoch: u64) !Names {
    if (table.len == 0 or table.len > 128 or !(std.ascii.isAlphabetic(table[0]) or table[0] == '_')) return error.BadInput;
    for (table[1..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return error.BadInput;
    const next = std.math.add(u64, epoch, 1) catch return error.BadInput;
    return .{
        try std.fmt.allocPrint(a, "{s}.manifest", .{table}),               try std.fmt.allocPrint(a, "{s}.meta.{d}", .{ table, epoch }),
        try std.fmt.allocPrint(a, "{s}.meta", .{table}),                   try std.fmt.allocPrint(a, "{s}.meta.{d}", .{ table, next }),
        try std.fmt.allocPrint(a, "{s}.tx.{d}.pending", .{ table, next }), try std.fmt.allocPrint(a, "{s}.tx.{d}.commit", .{ table, next }),
        try std.fmt.allocPrint(a, "{s}.write.lock", .{table}),             try std.fmt.allocPrint(a, "{s}.wal", .{table}),
        try std.fmt.allocPrint(a, "{s}.epoch", .{table}),
    };
}
fn digest(bytes: []const u8) [32]u8 {
    var out: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &out, .{});
    return out;
}
fn same(bytes: []const u8, want: [32]u8) bool {
    return std.mem.eql(u8, &digest(bytes), &want);
}
fn ioFile(fd: i32) std.Io.File {
    return .{ .handle = fd, .flags = .{ .nonblocking = true } };
}
fn readHeld(a: std.mem.Allocator, fd: i32, limit: usize) ![]u8 {
    const st = try ioFile(fd).stat(sio.io());
    if (st.size > limit) return error.BadInput;
    const data = try a.alloc(u8, @intCast(st.size));
    errdefer a.free(data);
    var pos: usize = 0;
    while (pos < data.len) {
        const n = linux.pread(fd, data[pos..].ptr, data.len - pos, @intCast(pos));
        switch (linux.errno(n)) {
            .INTR => continue,
            .SUCCESS => {
                if (n == 0 or n > data.len - pos) return error.SourceChanged;
                pos += n;
            },
            else => return error.IoFailed,
        }
    }
    if ((try ioFile(fd).stat(sio.io())).size != st.size) return error.SourceChanged;
    return data;
}
const Header = struct { magic: []const u8, version: u32, table_name: []const u8, epoch: u64, meta_path: []const u8, meta_sha256: []const u8, meta_bytes: u64 };
const Column = struct { name: []const u8, stride: u32, ty: []const u8, logical_type: u32 = 0, logical_scale: u32 = 0, nullable: bool = false };
const Entry = struct { path: []const u8, sha256: []const u8, bytes: u64, block_size: u64 = 0, block_sha256: []const []const u8 = &.{} };
const Segment = struct { id: u64, rows: u64, files: []const Entry };
const Index = struct { name: []const u8, kind: []const u8, column_index: u64, column_index2: ?u64 = null, store_name: ?[]const u8 = null, unique: bool, path: []const u8, sha256: []const u8, bytes: u64, block_size: u64 = 0, block_sha256: []const []const u8 = &.{} };
pub const UniqueRequest = extern struct { base: Request, name_ptr: [*]const u8, name_len: usize };
pub const BatchRequest = extern struct { key: UniqueRequest, count: u32 };
pub fn frameCap(count: u32) usize {
    // Two control records, plus one 4-byte length/10-byte header/8-byte
    // checksum per row. The old one-row ABI keeps its historical ceiling.
    return if (count == 1) 160 else 58 + @as(usize, count) * 86;
}
pub const KeyGate = struct { column: []const u8, context: *const anyopaque, authorize: *const fn (*const anyopaque, std.mem.Allocator, []const u8) anyerror!bool };
const KeyTrace = struct { offset: usize, a: std.mem.Allocator, wal: std.ArrayList(u64) = .empty };
const HistoricalRows = struct { a: std.mem.Allocator, rows: std.ArrayList([]const u8) = .empty };
const Meta = struct {
    magic: []const u8,
    version: u32,
    table_name: []const u8,
    schema_path: []const u8,
    schema_hash: []const u8,
    locked: bool,
    epoch: u64,
    row_count: u64,
    max_rows: u64,
    row_bytes: u64,
    next_segment_id: u64,
    columns: []const Column,
    segments: []const Segment,
    indexes: []const Index = &.{},
    dicts: []const std.json.Value = &.{},
    blobs: []const std.json.Value = &.{},
};
const Tip = struct { epoch: u64, rows: u64 };
fn schemaWidth(v: Meta, unique: bool) !usize {
    if (v.locked or v.indexes.len != @intFromBool(unique) or v.dicts.len != 0 or v.blobs.len != 0 or v.columns.len == 0 or v.columns.len > 8 or
        v.segments.len > 4096 or v.row_bytes == 0 or v.row_bytes > 64 or v.row_count > v.max_rows) return error.Unsupported;
    var width: usize = 0;
    var rows: u64 = 0;
    for (v.columns) |c| {
        if (c.nullable or c.logical_type != 0 or c.logical_scale != 0) return error.Unsupported;
        inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
            if (std.mem.eql(u8, c.ty, @typeName(T)) and c.stride == @sizeOf(T)) break;
        } else return error.Unsupported;
        width += c.stride;
    }
    for (v.segments) |s| {
        if (s.files.len != v.columns.len) return error.Unsupported;
        rows = std.math.add(u64, rows, s.rows) catch return error.Unsupported;
    }
    if (rows != v.row_count or width != v.row_bytes) return error.Unsupported;
    return width;
}
/// The broker accepts only native v1 complete INSERT records. It does not
/// implement recovery, skip stale frames, or silently accept a new record type.
fn checkFrames(data: []const u8, start: Tip, width: usize, max_rows: u64, expected_rows: ?u64, keys: ?*KeyTrace, historical: ?*HistoricalRows) !Tip {
    var pos: usize = 0;
    var tip = start;
    var id: ?u64 = null;
    var staged: u64 = 0;
    var units: usize = 0;
    while (pos < data.len) {
        if (data.len - pos < 12) return error.Unsupported;
        const n: usize = std.mem.readInt(u32, data[pos..][0..4], .little);
        if (n == 0 or n > data.len - pos - 12) return error.Unsupported;
        const p = data[pos + 4 ..][0..n];
        if (std.hash.crc.@"CRC-64/XZ".hash(p) != std.mem.readInt(u64, data[pos + 4 + n ..][0..8], .little)) return error.Unsupported;
        switch (p[0]) {
            1 => {
                if (id != null or n != 17 or std.mem.readInt(u64, p[9..17], .little) != tip.epoch) return error.Unsupported;
                id = std.mem.readInt(u64, p[1..9], .little);
                staged = 0;
            },
            2 => {
                if (id == null or n != width + 10 or p[1] != 1 or std.mem.readInt(u64, p[2..10], .little) != tip.rows or tip.rows >= max_rows) return error.Unsupported;
                if (keys) |k| {
                    if (k.offset > width or 8 > width - k.offset) return error.Unsupported;
                    try k.wal.append(k.a, std.mem.readInt(u64, p[10 + k.offset ..][0..8], .little));
                }
                if (historical) |h| try h.rows.append(h.a, p[10..]);
                tip.rows += 1;
                staged += 1;
            },
            5 => {
                const open = id orelse return error.Unsupported;
                const next = std.math.add(u64, tip.epoch, 1) catch return error.Unsupported;
                if (n != 17 or std.mem.readInt(u64, p[1..9], .little) != open or std.mem.readInt(u64, p[9..17], .little) != next or staged == 0 or (expected_rows != null and staged != expected_rows.?)) return error.Unsupported;
                tip.epoch = next;
                id = null;
                units += 1;
            },
            else => return error.Unsupported,
        }
        pos += n + 12;
    }
    if (id != null or (expected_rows != null and units != 1)) return error.Unsupported;
    return tip;
}
fn advance(root: Root, a: std.mem.Allocator, parent: i32, name: []const u8, may_create: bool) !i32 {
    if (root.openDbRegular(a, name, .signal)) |fd| {
        errdefer _ = linux.close(fd);
        const f = ioFile(fd);
        const before = try f.stat(sio.io());
        if (before.size != 0) return error.Unsupported;
        const successor = try std.math.add(i96, before.mtime.nanoseconds, 1);
        try f.setTimestamps(sio.io(), .{ .modify_timestamp = .{ .new = .{ .nanoseconds = @max(successor, std.Io.Clock.real.now(sio.io()).nanoseconds) } } });
        try catalog.sync(fd);
        const after = try f.stat(sio.io());
        if (after.size != 0 or after.mtime.nanoseconds <= before.mtime.nanoseconds or !(try root.stillSameLeaf(a, name, fd))) return error.SourceChanged;
        return fd;
    } else |err| {
        if (err != error.FileNotFound) return err;
    }
    // Check again here: only this branch actually creates a new signal.
    if (!may_create) return error.PolicyDenied;
    const fd = try catalog.prepared(parent, "");
    errdefer _ = linux.close(fd);
    const z = try a.dupeSentinel(u8, name, 0);
    defer a.free(z);
    if (!(try catalog.attachNew(parent, fd, z))) return error.SourceChanged;
    try catalog.sync(parent);
    if (!(try root.stillSameLeaf(a, name, fd))) return error.SourceChanged;
    return fd;
}
fn keyOffset(v: Meta, name: []const u8) !usize {
    const ix = v.indexes[0];
    if (!ix.unique or !std.mem.eql(u8, ix.kind, "u64") or ix.column_index2 != null or ix.store_name != null or ix.column_index >= v.columns.len)
        return error.Unsupported;
    const target: usize = @intCast(ix.column_index);
    const c = v.columns[target];
    if (!std.ascii.eqlIgnoreCase(c.name, name) or c.stride != 8 or !std.mem.eql(u8, c.ty, "u64")) return error.Unsupported;
    for (v.columns, 0..) |other, i| if (i != target and std.ascii.eqlIgnoreCase(other.name, name)) return error.Unsupported;
    var off: usize = 0;
    for (v.columns[0..target]) |prior| off += prior.stride;
    return off;
}

/// Never treat an index or metadata string as a resource grant. Construct
/// current-version index and segment/column leaves, check both read policies,
/// and verify exact full contents against the selected immutable generation.
fn verifiedContent(root: Root, a: std.mem.Allocator, g: KeyGate, leaf: []const u8, n: u64, hash: []const u8) ![]u8 {
    if (!try g.authorize(g.context, a, leaf)) return error.PolicyDenied;
    if (n > 1024 * 1024 or hash.len != 64) return error.Unsupported;
    const fd = try root.openDbRegular(a, leaf, .read);
    defer _ = linux.close(fd);
    const bytes = try readHeld(a, fd, @intCast(n));
    errdefer a.free(bytes);
    if (bytes.len != n or !std.mem.eql(u8, &std.fmt.bytesToHex(digest(bytes), .lower), hash) or !(try root.stillSameLeaf(a, leaf, fd))) return error.Unsupported;
    return bytes;
}

fn canonicalColumn(a: std.mem.Allocator, v: Meta, s: Segment, col: usize, stored: []const u8) ![]u8 {
    const base = try std.fmt.allocPrint(a, "{s}.col{d}.{d}.dat", .{ v.table_name, col, s.id });
    if (std.mem.eql(u8, stored, base)) return base;
    defer a.free(base);
    if (!std.mem.startsWith(u8, stored, base) or stored.len < base.len + 3 or !std.mem.eql(u8, stored[base.len..][0..2], ".e")) return error.Unsupported;
    const ep = std.fmt.parseUnsigned(u64, stored[base.len + 2 ..], 10) catch return error.Unsupported;
    if (ep > v.epoch) return error.Unsupported;
    const named = try std.fmt.allocPrint(a, "{s}.e{d}", .{ base, ep });
    errdefer a.free(named);
    if (!std.mem.eql(u8, stored, named)) return error.Unsupported;
    return named;
}

fn validateDeclaredKey(root: Root, a: std.mem.Allocator, v: Meta, g: KeyGate, all: []const u64, prev_count: usize) !bool {
    if (all.len == 0 or prev_count >= all.len or v.row_count > 65536 or all.len > 65536 - v.row_count) return error.Unsupported;
    const ix = v.indexes[0];
    const col: usize = @intCast(ix.column_index);
    const expected = try std.fmt.allocPrint(a, "{s}.idx.u64.{d}.{d}.dat", .{ v.table_name, col, v.epoch });
    defer a.free(expected);
    if (!std.mem.eql(u8, ix.path, expected) or ix.bytes != 16 * v.row_count) return error.Unsupported;
    const records = try verifiedContent(root, a, g, expected, ix.bytes, ix.sha256);
    defer a.free(records);
    const count: usize = @intCast(v.row_count);
    const physical = try a.alloc(u64, count);
    defer a.free(physical);
    var n: usize = 0;
    for (v.segments) |seg| {
        if (seg.rows == 0 or seg.rows > count - n or seg.files.len != v.columns.len) return error.Unsupported;
        const f = seg.files[col];
        if (f.bytes != seg.rows * 8) return error.Unsupported;
        const leaf = try canonicalColumn(a, v, seg, col, f.path);
        defer a.free(leaf);
        const data = try verifiedContent(root, a, g, leaf, f.bytes, f.sha256);
        defer a.free(data);
        for (0..@intCast(seg.rows)) |i| {
            physical[n] = std.mem.readInt(u64, data[i * 8 ..][0..8], .little);
            n += 1;
        }
    }
    if (n != count) return error.Unsupported;
    const visited = try a.alloc(bool, count);
    defer a.free(visited);
    @memset(visited, false);
    var seen = std.AutoHashMap(u64, void).init(a);
    defer seen.deinit();
    try seen.ensureTotalCapacity(@intCast(count + all.len));
    var prev: ?u64 = null;
    for (0..count) |i| {
        const k = std.mem.readInt(u64, records[16 * i ..][0..8], .little);
        const row = std.mem.readInt(u64, records[16 * i + 8 ..][0..8], .little);
        if (row >= count or visited[@intCast(row)] or physical[@intCast(row)] != k or (prev != null and k <= prev.?)) return error.Unsupported;
        visited[@intCast(row)] = true;
        prev = k;
        try seen.putNoClobber(k, {});
    }
    // Already committed records in this prefix are part of the current
    // uniqueness set, even though the native index only covers the base.
    for (all[0..prev_count]) |k| {
        if (seen.contains(k)) return error.Unsupported;
        try seen.putNoClobber(k, {});
    }
    // Within a multi-row proposal, a collision with any earlier proposed
    // row invalidates the complete transaction before a signal or data write.
    for (all[prev_count..]) |k| {
        if (seen.contains(k)) return false;
        try seen.putNoClobber(k, {});
    }
    return true;
}

/// A private proposal never proves that old frames are already in the table.
/// The host rechecks their complete order/CRC/lineage and each authorized
/// physical cell independently, under the same exclusive lock as publication.
fn appendFrontier(root: Root, a: std.mem.Allocator, v: Meta, width: usize, raw: []const u8, gate: ?KeyGate, keys: ?*KeyTrace) !Tip {
    const base = Tip{ .epoch = v.epoch, .rows = v.row_count };
    const hint = if (gate != null) try @import("project_db_lineage.zig").olderPrefix(raw, v.epoch) else null;
    const h = hint orelse return checkFrames(raw, base, width, v.max_rows, null, keys, null);
    const g = gate orelse return error.Unsupported;
    if (v.row_count > 65536 or h.start_rows >= v.row_count) return error.Unsupported;
    var past: HistoricalRows = .{ .a = a };
    defer past.rows.deinit(a);
    const tip = try checkFrames(raw[0..h.offset], .{ .rows = h.start_rows, .epoch = h.start_epoch }, width, v.row_count, null, null, &past);
    if (tip.epoch > v.epoch or tip.rows > v.row_count or tip.rows <= h.start_rows or tip.rows - h.start_rows != past.rows.items.len) return error.Unsupported;
    var ids = std.AutoHashMap(u64, void).init(a);
    defer ids.deinit();
    var next: u64 = 0;
    var checked_rows: u64 = 0;
    var checked_bytes: u64 = 0;
    for (v.segments) |seg| {
        if (seg.files.len != v.columns.len or seg.rows > v.row_count - next or (try ids.getOrPut(seg.id)).found_existing) return error.Unsupported;
        const lo = @max(next, h.start_rows);
        const hi = @min(next + seg.rows, tip.rows);
        if (lo < hi) {
            var offset: usize = 0;
            for (v.columns, seg.files, 0..) |c, f, i| {
                const size = seg.rows * c.stride;
                if (size != f.bytes or size > 4 * 1024 * 1024 - checked_bytes) return error.Unsupported;
                checked_bytes += size;
                const name = try canonicalColumn(a, v, seg, i, f.path);
                defer a.free(name);
                const bytes = try verifiedContent(root, a, g, name, size, f.sha256);
                defer a.free(bytes);
                for (@intCast(lo)..@intCast(hi)) |absolute| {
                    const original = past.rows.items[absolute - @as(usize, @intCast(h.start_rows))];
                    const at = (absolute - @as(usize, @intCast(next))) * c.stride;
                    if (!std.mem.eql(u8, bytes[at..][0..c.stride], original[offset..][0..c.stride])) return error.Unsupported;
                }
                offset += c.stride;
            }
            if (offset != width) return error.Unsupported;
            checked_rows += hi - lo;
        }
        next += seg.rows;
    }
    if (next != v.row_count or checked_rows != past.rows.items.len) return error.Unsupported;
    // Historical keys are already in the physical unique index. Collect only
    // the newly applicable suffix here, then apply the unchanged unique gate.
    return checkFrames(raw[h.offset..], base, width, v.max_rows, null, keys, null);
}

/// Internal broker rights. Never inferred from the contents of a plan or
/// supplied over the native request ABI. Normal updates need no new entry.
pub const EntryAuthority = struct { create_wal: bool, create_epoch: bool };

pub fn apply(root: Root, a: std.mem.Allocator, paths: Names, req: *const Request, key: ?KeyGate, count: u32, entries: EntryAuthority) !State {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const pin = root.fd orelse return error.PolicyDenied;
    if (count == 0 or count > 64 or (count > 1 and key == null) or req.wal_present > 1 or req.frame_len < 80 or req.frame_len > frameCap(count) or req.wal_len > 1024 * 1024 or
        req.frame_len > 1024 * 1024 - req.wal_len) return .unsupported;
    const table = req.table_ptr[0..req.table_len];
    const proposed = req.frame_ptr[0..req.frame_len];
    const lockfd = try root.openDbRegular(a, paths[6], .lock);
    defer _ = linux.close(lockfd);
    const lock = ioFile(lockfd);
    if (!(try lock.tryLock(sio.io(), .exclusive))) return .busy;
    defer lock.unlock(sio.io());
    if (!(try root.stillSameLeaf(a, paths[6], lockfd))) return .stale;
    // A conventional recovery action may already have a candidate. A narrower
    // append is not authorization to select, fix or overwrite it.
    for (paths[2..6]) |p| if (try root.hasLeaf(a, p)) return .unsupported;
    const mf = try root.openDbRegular(a, paths[0], .read);
    defer _ = linux.close(mf);
    const df = try root.openDbRegular(a, paths[1], .read);
    defer _ = linux.close(df);
    const manifest = try readHeld(a, mf, 32768);
    defer a.free(manifest);
    const meta = try readHeld(a, df, 1024 * 1024);
    defer a.free(meta);
    if (!same(manifest, req.manifest_sha) or !same(meta, req.meta_sha)) return .stale;
    const hp = std.json.parseFromSlice(Header, a, manifest, .{}) catch return .unsupported;
    defer hp.deinit();
    const mp = std.json.parseFromSlice(Meta, a, meta, .{}) catch return .unsupported;
    defer mp.deinit();
    const h = hp.value;
    const v = mp.value;
    if (!std.mem.eql(u8, h.magic, "sa-db-table-manifest") or !std.mem.eql(u8, v.magic, "sa-db-table-meta") or h.version != 1 or v.version != 1 or
        !std.mem.eql(u8, h.table_name, table) or !std.mem.eql(u8, v.table_name, table) or h.epoch != req.disk_epoch or v.epoch != req.disk_epoch or
        !std.mem.eql(u8, h.meta_path, paths[1]) or h.meta_bytes != meta.len or !std.mem.eql(u8, h.meta_sha256, &std.fmt.bytesToHex(req.meta_sha, .lower))) return .unsupported;
    const width = schemaWidth(v, key != null) catch return .unsupported;
    var trace: KeyTrace = .{ .offset = 0, .a = a };
    defer trace.wal.deinit(a);
    if (key) |gate| {
        if (v.row_count >= 65536) return .unsupported;
        trace.offset = keyOffset(v, gate.column) catch return .unsupported;
    }
    const capture: ?*KeyTrace = if (key != null) &trace else null;
    const wal: ?i32 = root.openDbRegular(a, paths[7], .append) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (wal) |fd| {
        _ = linux.close(fd);
    };
    if ((wal != null) != (req.wal_present == 1)) return .stale;
    // Verify both before staging bytes or advancing the reader notification.
    if (wal == null and !entries.create_wal) return error.PolicyDenied;
    if (!entries.create_epoch and !try root.hasLeaf(a, paths[8])) return error.PolicyDenied;
    const prefix = if (wal) |fd| try readHeld(a, fd, 1024 * 1024) else try a.alloc(u8, 0);
    defer a.free(prefix);
    if (prefix.len != req.wal_len or !same(prefix, req.wal_sha)) return .stale;
    const tip = appendFrontier(root,a,v,width,prefix,key,capture) catch |err| return switch (err) {
        error.PolicyDenied => error.PolicyDenied,
        error.OutOfMemory => error.OutOfMemory,
        else => .unsupported,
    };
    if (tip.rows != req.before_rows or tip.epoch != req.before_epoch) return .stale;
    const committed_keys = trace.wal.items.len;
    _ = checkFrames(proposed, tip, width, v.max_rows, count, capture, null) catch return .unsupported;
    if (!(try root.stillSameLeaf(a, paths[0], mf)) or !(try root.stillSameLeaf(a, paths[1], df)) or !(try root.stillSameLeaf(a, paths[6], lockfd))) return .stale;
    if (wal) |fd| if (!(try root.stillSameLeaf(a, paths[7], fd))) return .stale;
    if (key) |gate| {
        if (tip.rows >= 65536 or count > 65536 - tip.rows) return .unsupported;
        const unique = validateDeclaredKey(root, a, v, gate, trace.wal.items, committed_keys) catch |err| return switch (err) {
            error.PolicyDenied => error.PolicyDenied,
            error.OutOfMemory => error.OutOfMemory,
            else => .unsupported,
        };
        if (!unique) return .constraint;
    }
    const parent: i32 = while (true) {
        const rc = linux.openat(pin, ".", .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
        switch (linux.errno(rc)) {
            .INTR => continue,
            .SUCCESS => break @intCast(rc),
            else => return error.IoFailed,
        }
    };
    defer _ = linux.close(parent);
    const staged: ?i32 = if (wal == null) try catalog.prepared(parent, proposed) else null;
    defer if (staged) |fd| {
        _ = linux.close(fd);
    };
    const epoch = try advance(root, a, parent, paths[8], entries.create_epoch);
    defer _ = linux.close(epoch);
    const active: i32 = if (wal) |fd| blk: {
        var sent: usize = 0;
        while (sent < proposed.len) {
            const n = linux.write(fd, proposed[sent..].ptr, proposed.len - sent);
            switch (linux.errno(n)) {
                .INTR => continue,
                .SUCCESS => {
                    if (n == 0 or n > proposed.len - sent) return .uncertain;
                    sent += n;
                },
                else => return .uncertain,
            }
        }
        catalog.sync(fd) catch return .uncertain;
        break :blk fd;
    } else blk: {
        const z = try a.dupeSentinel(u8, paths[7], 0);
        defer a.free(z);
        if (!(catalog.attachNew(parent, staged.?, z) catch return .uncertain)) return .stale;
        break :blk staged.?;
    };
    catalog.sync(parent) catch return .uncertain;
    for ([_]usize{ 0, 1, 6, 7, 8 }, [_]i32{ mf, df, lockfd, active, epoch }) |i, fd| {
        if (!(root.stillSameLeaf(a, paths[i], fd) catch return .uncertain)) return .uncertain;
    }
    return .confirmed;
}

/// A current view is relative to one held manifest AND the cooperating lock,
/// never two independent optimistic reads of manifest and WAL. Only stable
/// bytes are returned; no FD, read lock or data mutation escapes this call.
pub const ViewRequest = extern struct {
    table_ptr: [*]const u8,
    table_len: usize,
    disk_epoch: u64,
    manifest_sha: [32]u8,
    wal_ptr: ?[*]u8,
    wal_cap: usize,
};
pub const ViewResponse = extern struct { wal_len: usize };
pub fn captureWal(root: Root, a: std.mem.Allocator, paths: Names, table: []const u8, disk_epoch: u64, manifest_sha: [32]u8) ![]u8 {
    if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
    const lfd = try root.openDbRegular(a, paths[6], .read);
    defer _ = linux.close(lfd);
    const lock = ioFile(lfd);
    if (!(try lock.tryLock(sio.io(), .shared))) return error.ViewUnavailable;
    defer lock.unlock(sio.io());
    if (!(try root.stillSameLeaf(a, paths[6], lfd))) return error.ViewUnavailable;
    for (paths[2..6]) |guard| if (try root.hasLeaf(a, guard)) return error.ViewUnavailable;
    const mf = try root.openDbRegular(a, paths[0], .read);
    defer _ = linux.close(mf);
    const manifest = try readHeld(a, mf, 32768);
    defer a.free(manifest);
    if (!same(manifest, manifest_sha)) return error.ViewUnavailable;
    const h = try std.json.parseFromSlice(Header, a, manifest, .{});
    defer h.deinit();
    if (!std.mem.eql(u8, h.value.magic, "sa-db-table-manifest") or h.value.version != 1 or h.value.epoch != disk_epoch or
        !std.mem.eql(u8, h.value.table_name, table) or !std.mem.eql(u8, h.value.meta_path, paths[1]) or
        h.value.meta_bytes == 0 or h.value.meta_bytes > 1024 * 1024) return error.ViewUnavailable;
    const md = try root.openDbRegular(a, paths[1], .read);
    defer _ = linux.close(md);
    const metadata = try readHeld(a, md, 1024 * 1024);
    defer a.free(metadata);
    if (metadata.len != h.value.meta_bytes or !std.mem.eql(u8, &std.fmt.bytesToHex(digest(metadata), .lower), h.value.meta_sha256)) return error.ViewUnavailable;
    const wf: ?i32 = root.openDbRegular(a, paths[7], .read) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (wf) |fd| {
        _ = linux.close(fd);
    };
    const bytes = if (wf) |fd| try readHeld(a, fd, 1024 * 1024) else try a.alloc(u8, 0);
    errdefer a.free(bytes);
    if (!(try root.stillSameLeaf(a, paths[0], mf)) or !(try root.stillSameLeaf(a, paths[1], md)) or
        !(try root.stillSameLeaf(a, paths[6], lfd))) return error.ViewUnavailable;
    if (wf) |fd| {
        if (!(try root.stillSameLeaf(a, paths[7], fd))) return error.ViewUnavailable;
    } else if (try root.hasLeaf(a, paths[7])) return error.ViewUnavailable;
    return bytes;
}
