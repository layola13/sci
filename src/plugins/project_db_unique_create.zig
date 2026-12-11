//! Optional fresh table with one native UNIQUE u64 key. No mutation of an
//! existing catalogue, grants inferred from table names, or raw descriptors.
const std = @import("std");
const catalog = @import("project_db_create.zig");
pub const Request = extern struct {
    base: catalog.Request,
    key_ptr: [*]const u8,
    key_len: usize,
    column: u64,
    meta_ptr: [*]const u8,
    meta_len: usize,
    manifest_ptr: [*]const u8,
    manifest_len: usize,
};
pub const Names = [15][]const u8;
pub const first_output = 9;
pub fn owned(arena: *std.heap.ArenaAllocator, header: Request) !Request {
    if (header.key_len == 0 or header.key_len > 128 or header.column >= 8 or header.meta_len == 0 or header.meta_len > 1024 * 1024 or header.manifest_len == 0 or header.manifest_len > 32768) return error.BadInput;
    var r = header;
    const a = arena.allocator();
    r.base = try catalog.ownRequest(arena, header.base);
    r.key_ptr = (try a.dupe(u8, header.key_ptr[0..header.key_len])).ptr;
    r.meta_ptr = (try a.dupe(u8, header.meta_ptr[0..header.meta_len])).ptr;
    r.manifest_ptr = (try a.dupe(u8, header.manifest_ptr[0..header.manifest_len])).ptr;
    return r;
}
pub fn names(a: std.mem.Allocator, t: []const u8, col: u64) !Names {
    const n = try catalog.names(a, t);
    if (col >= 8) return error.BadInput;
    var s: Names = undefined;
    s[0] = n[0];
    s[1] = n[1];
    s[2] = n[2];
    for ([_][]const u8{ ".epoch", ".meta.2", ".tx.1.pending", ".tx.1.commit", ".tx.2.pending", ".tx.2.commit" }, 3..) |suffix, i| s[i] = try std.fmt.allocPrint(a, "{s}{s}", .{ t, suffix });
    s[9] = n[3];
    s[10] = n[4];
    s[11] = n[5];
    s[12] = try std.fmt.allocPrint(a, "{s}.idx.u64.{d}.1.dat", .{ t, col });
    s[13] = try std.fmt.allocPrint(a, "{s}.meta.1", .{t});
    s[14] = n[6];
    return s;
}
const Col = struct { name: []const u8, ty: []const u8, stride: u32, logical_type: u32 = 0, logical_scale: u32 = 0, nullable: bool = false };
const Index = struct { name: []const u8, kind: []const u8, column_index: u64, column_index2: ?u64 = null, store_name: ?[]const u8 = null, unique: bool, path: []const u8, sha256: []const u8, bytes: u64, block_size: u64, block_sha256: []const []const u8 };
const Meta = struct { magic: []const u8, version: u32, table_name: []const u8, schema_path: []const u8, schema_hash: []const u8, locked: bool, epoch: u64, row_count: u64, max_rows: u64, row_bytes: u64, next_segment_id: u64, columns: []const Col, segments: []const std.json.Value, indexes: []const Index, dicts: []const std.json.Value, blobs: []const std.json.Value };
const Manifest = struct { magic: []const u8, version: u32, table_name: []const u8, epoch: u64, meta_path: []const u8, meta_sha256: []const u8, meta_bytes: u64 };
fn eq(x: []const u8, y: []const u8) bool {
    return std.mem.eql(u8, x, y);
}
fn hex(bytes: []const u8) [64]u8 {
    var d: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &d, .{});
    return std.fmt.bytesToHex(d, .lower);
}
pub fn check(a: std.mem.Allocator, r: Request, n: Names) !void {
    const t = r.base.table_ptr[0..r.base.table_len];
    const key = r.key_ptr[0..r.key_len];
    if (!(std.ascii.isAlphabetic(key[0]) or key[0] == '_')) return error.BadInput;
    for (key[1..]) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '_')) return error.BadInput;
    const old = try catalog.names(a, t);
    try catalog.shape(a, &r.base, t, old);
    const m0 = try std.json.parseFromSlice(Meta, a, r.base.meta_ptr[0..r.base.meta_len], .{});
    defer m0.deinit();
    const raw = r.meta_ptr[0..r.meta_len];
    const m1 = try std.json.parseFromSlice(Meta, a, raw, .{});
    defer m1.deinit();
    const h = try std.json.parseFromSlice(Manifest, a, r.manifest_ptr[0..r.manifest_len], .{});
    defer h.deinit();
    const first = m0.value;
    const md = m1.value;
    const head = h.value;
    if (!eq(head.magic, "sa-db-table-manifest") or head.version != 1 or head.epoch != 1 or !eq(head.table_name, t) or !eq(head.meta_path, n[13]) or
        head.meta_bytes != raw.len or !eq(head.meta_sha256, &hex(raw))) return error.BadInput;
    if (!eq(md.magic, first.magic) or md.version != 1 or !eq(md.table_name, t) or !eq(md.schema_hash, first.schema_hash) or
        !eq(md.schema_path, n[0]) or md.locked or md.epoch != 1 or md.row_count != 0 or md.next_segment_id != 0 or md.max_rows != first.max_rows or md.max_rows == 0 or
        md.row_bytes != first.row_bytes or md.row_bytes > 64 or md.columns.len != first.columns.len or md.columns.len == 0 or md.columns.len > 8 or
        md.segments.len != 0 or md.indexes.len != 1 or md.dicts.len != 0 or md.blobs.len != 0 or r.column >= md.columns.len) return error.BadInput;
    var width: usize = 0;
    for (md.columns, first.columns, 0..) |c, b, i| {
        if (!eq(c.name, b.name) or !eq(c.ty, b.ty) or c.stride != b.stride or c.nullable or b.nullable or c.logical_type != 0 or b.logical_type != 0 or
            c.logical_scale != 0 or b.logical_scale != 0) return error.BadInput;
        inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
            if (eq(c.ty, @typeName(T)) and c.stride == @sizeOf(T)) break;
        } else return error.BadInput;
        if (i == r.column) {
            if (!std.ascii.eqlIgnoreCase(c.name, key) or !eq(c.ty, "u64")) return error.BadInput;
        } else if (std.ascii.eqlIgnoreCase(c.name, key)) return error.BadInput;
        width += c.stride;
    }
    const ix = md.indexes[0];
    const expected = try std.fmt.allocPrint(a, "u64_col{d}", .{r.column});
    defer a.free(expected);
    if (width != md.row_bytes or !ix.unique or !eq(ix.kind, "u64") or !eq(ix.name, expected) or ix.column_index != r.column or ix.column_index2 != null or
        ix.store_name != null or !eq(ix.path, n[12]) or !eq(ix.sha256, &hex("")) or ix.bytes != 0 or ix.block_size != 0 or ix.block_sha256.len != 0) return error.BadInput;
}
