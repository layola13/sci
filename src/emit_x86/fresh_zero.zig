//! Ordinary x86-64 stores immediately following the driver's own checked,
//! zero-initializing calloc(1,N) can write zero a second time. This analysis
//! removes only those already-zero stores before the first effect/observation.
//! An opaque allocator, read, escape, write, call, control edge or annotation
//! ends the proof; the allocation and its failure guard are never removed.
const std = @import("std");
pub const Marked = std.AutoHashMap(usize, void);
const Set = std.StringHashMap(void);
const eq = std.mem.eql;
fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t");
}
fn name(s: []const u8) bool {
    if (s.len == 0 or !(std.ascii.isAlphabetic(s[0]) or s[0] == '_')) return false;
    for (s[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    return true;
}
const Def = struct { dst: []const u8, rhs: []const u8 };
fn definition(s: []const u8) ?Def {
    const i = std.mem.indexOfScalar(u8, s, '=') orelse return null;
    const d = trim(s[0..i]);
    if (!name(d)) return null;
    return .{ .dst = d, .rhs = trim(s[i + 1 ..]) };
}
fn uint(s: []const u8) ?usize {
    if (s.len == 0) return null;
    for (s) |c| if (!std.ascii.isDigit(c)) return null;
    return std.fmt.parseInt(usize, s, 10) catch null;
}
fn width(s: []const u8) ?usize {
    const names = [_][]const u8{ "i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "ptr" };
    const sizes = [_]usize{ 1, 1, 2, 2, 4, 4, 8, 8, 8 };
    for (names, sizes) |v, n| if (eq(u8, s, v)) return n;
    return null;
}
const Fresh = struct { name: []const u8, size: usize };
fn fits(size: usize, off: usize, len: usize) bool {
    return len <= size and off <= size - len;
}
fn isZero(value: []const u8, zeros: *const Set) bool {
    return eq(u8, value, "0") or (name(value) and zeros.contains(value));
}
fn zeroStore(s: []const u8, f: Fresh, zeros: *const Set) bool {
    if (!std.mem.startsWith(u8, s, "store ")) return false;
    const comma = std.mem.indexOfScalar(u8, s, ',') orelse return false;
    const address = trim(s[6..comma]);
    const plus = std.mem.indexOfScalar(u8, address, '+') orelse return false;
    if (!eq(u8, trim(address[0..plus]), f.name)) return false;
    const off = uint(trim(address[plus + 1 ..])) orelse return false;
    const rest = trim(s[comma + 1 ..]);
    const sep = std.mem.indexOf(u8, rest, " as ") orelse return false;
    const sz = width(trim(rest[sep + 4 ..])) orelse return false;
    return fits(f.size, off, sz) and isZero(trim(rest[0..sep]), zeros);
}
fn knownZero(rhs: []const u8, zeros: *const Set) bool {
    if (isZero(rhs, zeros)) return true;
    const i = std.mem.indexOf(u8, rhs, " as ") orelse return false;
    const t = trim(rhs[i + 4 ..]);
    return width(t) != null and !eq(u8, t, "ptr") and isZero(trim(rhs[0..i]), zeros);
}
/// The caller enables this ONLY on the exact hosted-heap path that emits and
/// checks calloc. N is an explicit constant for which stackAllocSize is N;
/// other allocators, dynamic sizes and alternate drivers remain opaque.
pub fn plan(alloc: std.mem.Allocator, func: anytype, comptime strip: anytype, comptime owner: anytype) !Marked {
    var marked = Marked.init(alloc);
    errdefer marked.deinit();
    const m = func.mir orelse return marked;
    var applicable = false;
    for (func.body.items) |line| if (std.mem.indexOf(u8, line, "= alloc ") != null) {
        applicable = true;
        break;
    };
    if (!applicable) return marked;
    const defs = try alloc.alloc(u8, m.slots.len);
    defer alloc.free(defs);
    @memset(defs, 0);
    const first = try alloc.alloc(usize, m.slots.len);
    defer alloc.free(first);
    @memset(first, std.math.maxInt(usize));
    for (m.ops) |op| {
        for (op.defs) |k| defs[k] +|= 1;
        for (op.uses) |k| first[k] = @min(first[k], op.pos);
    }
    var idx = std.StringHashMap(usize).init(alloc);
    defer idx.deinit();
    for (m.slots, 0..) |n, k| try idx.put(n, k);
    var zeros = Set.init(alloc);
    defer zeros.deinit();
    var fresh: ?Fresh = null;
    for (func.body.items, 0..) |raw, i| {
        const s = strip(raw);
        if (s.len == 0 or std.mem.startsWith(u8, s, "#loc ")) continue;
        if (owner(s)) {
            if (fresh) |f| {
                const n = trim(s[1..]);
                if (eq(u8, n, f.name)) fresh = null;
                _ = zeros.remove(n);
            }
            continue;
        }
        if (definition(s)) |d| {
            if (std.mem.startsWith(u8, d.rhs, "alloc ")) {
                fresh = null;
                zeros.clearRetainingCapacity();
                const size = uint(trim(d.rhs["alloc ".len..])) orelse continue;
                if (size < 8 or size > 256) continue;
                const k = idx.get(d.dst) orelse continue;
                if (defs[k] != 1 or first[k] <= i or m.slot_pinned[k] or func.pinned_vars.contains(d.dst) or !func.heap_vars.contains(d.dst)) continue;
                var param = false;
                for (func.params.items) |p| if (eq(u8, p, d.dst)) {
                    param = true;
                    break;
                };
                if (param) continue;
                fresh = .{ .name = d.dst, .size = size };
                continue;
            }
            if (fresh) |f| {
                if (!eq(u8, d.dst, f.name) and func.var_offsets.contains(d.dst) and !func.pinned_vars.contains(d.dst) and
                    !func.heap_vars.contains(d.dst) and !func.stack_vars.contains(d.dst) and knownZero(d.rhs, &zeros))
                {
                    try zeros.put(d.dst, {});
                    continue;
                }
            }
        }
        if (fresh) |f| {
            if (zeroStore(s, f, &zeros)) {
                try marked.put(i, {});
                continue;
            }
        }
        // Includes reads, nonzero/other/volatile/atomic stores, wipe, aliases,
        // new blocks and macro conditionals; never carry memory facts through them.
        fresh = null;
    }
    return marked;
}
test "fresh heap proof accepts only wholly-contained writes without offset wrap" {
    try std.testing.expect(fits(153, 152, 1));
    try std.testing.expect(fits(128, 120, 8));
    try std.testing.expect(!fits(153, 152, 2));
    try std.testing.expect(!fits(8, std.math.maxInt(usize), 1));
    var z = Set.init(std.testing.allocator);
    defer z.deinit();
    try z.put("z", {});
    const f = Fresh{ .name = "owned", .size = 32 };
    try std.testing.expect(zeroStore("store owned+8, z as u64", f, &z));
    for ([_][]const u8{ "atomic_store owned+8, z as u64", "wipe owned, 32", "store owned+8, z as volatile", "store other+8, z as u64", "store owned+8, -0.0 as f64" }) |s| try std.testing.expect(!zeroStore(s, f, &z));
}
