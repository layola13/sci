//! Local, exact 64-bit rotate identity for the hosted emitter. No range/bounds
//! decision is changed. Only two dead, nonescaping shift results are removed.
const std = @import("std");
const Leaf = struct { out: []const u8, input: []const u8, amount: u6 };
pub const Action = union(enum) { skip, rotate: Leaf };
pub const Actions = std.AutoHashMap(usize, Action);
const Assign = struct { dst: []const u8, rhs: []const u8 };
const Bin = struct { dst: []const u8, op: []const u8, a: []const u8, b: []const u8 };
const eq = std.mem.eql;
fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t");
}
fn id(s: []const u8) bool {
    if (s.len == 0 or !(std.ascii.isAlphabetic(s[0]) or s[0] == '_')) return false;
    for (s[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    return true;
}
fn assign(s: []const u8) ?Assign {
    const k = std.mem.indexOfScalar(u8, s, '=') orelse return null;
    const dst = trim(s[0..k]);
    if (!id(dst)) return null;
    return .{ .dst = dst, .rhs = trim(s[k + 1 ..]) };
}
fn binary(s: []const u8) ?Bin {
    const a = assign(s) orelse return null;
    const k = std.mem.indexOfAny(u8, a.rhs, " \t") orelse return null;
    const args = a.rhs[k + 1 ..];
    const comma = std.mem.indexOfScalar(u8, args, ',') orelse return null;
    return .{ .dst = a.dst, .op = a.rhs[0..k], .a = trim(args[0..comma]), .b = trim(args[comma + 1 ..]) };
}
fn small(s: []const u8) ?u8 {
    const n = std.fmt.parseInt(u8, s, 10) catch return null;
    return if (n > 0 and n < 64) n else null;
}
fn amount(arg: []const u8, producer: ?Assign) ?u8 {
    if (small(arg)) |n| return n;
    const p = producer orelse return null;
    if (!eq(u8, arg, p.dst)) return null;
    return small(p.rhs);
}
fn word(func: anytype, name: []const u8) bool {
    if (!id(name) or !func.var_offsets.contains(name) or func.heap_vars.contains(name) or func.pinned_vars.contains(name)) return false;
    for (func.params.items, 0..) |p, i| if (eq(u8, p, name)) {
        if (i >= func.param_decls.len) return false;
        const decl = func.param_decls[i];
        const k = std.mem.indexOfScalar(u8, decl, ':') orelse return false;
        const w = trim(decl[k + 1 ..]);
        if (!eq(u8, w, "i64") and !eq(u8, w, "u64")) return false;
        break;
    };
    const width = func.var_width.get(name) orelse "i64";
    return eq(u8, width, "i64") or eq(u8, width, "u64");
}
/// Match consecutive *semantic* lines only; control edges, unrecognized
/// directives, calls, stores, source redefinitions or aliases break the fold.
/// Named count producers are left in place even if they have other uses.
pub fn plan(alloc: std.mem.Allocator, func: anytype, comptime strip: anytype, comptime owner: anytype) !Actions {
    var actions = Actions.init(alloc);
    errdefer actions.deinit();
    const m = func.mir orelse return actions;
    var present = false;
    for (func.body.items) |s| if (std.mem.indexOf(u8, s, "lshr ") != null) {
        present = true;
        break;
    };
    if (!present) return actions;
    const lines = try alloc.alloc(usize, func.body.items.len);
    defer alloc.free(lines);
    var n: usize = 0;
    for (func.body.items, 0..) |raw, i| {
        const s = strip(raw);
        if (s.len == 0 or owner(s) or std.mem.startsWith(u8, s, "#loc ")) continue;
        lines[n] = i;
        n += 1;
    }
    var inds = std.StringHashMap(usize).init(alloc);
    defer inds.deinit();
    for (m.slots, 0..) |name, i| try inds.put(name, i);
    const uses = try alloc.alloc(u8, m.slots.len);
    defer alloc.free(uses);
    @memset(uses, 0);
    const defs = try alloc.alloc(u8, m.slots.len);
    defer alloc.free(defs);
    @memset(defs, 0);
    for (m.ops) |op| {
        for (op.uses) |i| uses[i] +|= 1;
        for (op.defs) |i| defs[i] +|= 1;
    }
    var j: usize = 0;
    while (j + 2 < n) : (j += 1) {
        const one = binary(strip(func.body.items[lines[j]])) orelse continue;
        const is_left = eq(u8, one.op, "shl");
        if (!is_left and !eq(u8, one.op, "lshr")) continue;
        if (!word(func, one.a) or !word(func, one.dst) or eq(u8, one.a, one.dst)) continue;
        const prev = if (j > 0) assign(strip(func.body.items[lines[j - 1]])) else null;
        const a = amount(one.b, prev) orelse continue;
        var k = j + 1;
        var middle: ?Assign = null;
        const next = assign(strip(func.body.items[lines[k]])) orelse continue;
        if (small(next.rhs) != null) {
            if (eq(u8, next.dst, one.a) or eq(u8, next.dst, one.dst)) continue;
            middle = next;
            k += 1;
        }
        if (k + 1 >= n) continue;
        const two = binary(strip(func.body.items[lines[k]])) orelse continue;
        if (!eq(u8, two.op, if (is_left) "lshr" else "shl") or !eq(u8, two.a, one.a)) continue;
        if (!word(func, two.dst) or eq(u8, two.dst, one.a) or eq(u8, two.dst, one.dst)) continue;
        const b = amount(two.b, middle) orelse continue;
        if (@as(u16, a) + b != 64) continue;
        const combine = binary(strip(func.body.items[lines[k + 1]])) orelse continue;
        if (!eq(u8, combine.op, "or") or !word(func, combine.dst)) continue;
        if (!((eq(u8, combine.a, one.dst) and eq(u8, combine.b, two.dst)) or
            (eq(u8, combine.b, one.dst) and eq(u8, combine.a, two.dst)))) continue;
        const u = inds.get(one.dst) orelse continue;
        const v = inds.get(two.dst) orelse continue;
        if (uses[u] != 1 or uses[v] != 1 or defs[u] != 1 or defs[v] != 1 or m.slot_pinned[u] or m.slot_pinned[v]) continue;
        try actions.put(lines[j], .skip);
        try actions.put(lines[k], .skip);
        try actions.put(lines[k + 1], .{ .rotate = .{ .out = combine.dst, .input = one.a, .amount = @intCast(if (is_left) a else b) } });
        j = k + 1;
    }
    return actions;
}
