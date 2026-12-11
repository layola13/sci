//! Hosted x86-64 final lowering of one checked-width machine shape. ZERO
//! memory operations are eliminated: index word, base word, then data word,
//! in that order. It never removes bounds, hashes, compares or calls.
//! Full-state fallback preserves RCX, R11, RAX and ADD condition codes. The
//! scaled three-instruction form requires all scratch/FLAGS differences dead
//! on all successors; no call/return ABI register assumption is used.
const std = @import("std");
const A = std.mem.Allocator;
const eq = std.mem.eql;
const flag: u3 = 1;
const cx: u3 = 2;
const r11: u3 = 4;
fn any(v: []const u8, comptime list: []const []const u8) bool {
    inline for (list) |x| if (eq(u8, v, x)) return true;
    return false;
}
fn tr(x: []const u8) []const u8 {
    return std.mem.trim(u8, x, " \t");
}
fn has(x: []const u8, s: []const u8) bool {
    return std.mem.indexOf(u8, x, s) != null;
}
fn ident(s: []const u8) bool {
    if (s.len == 0 or std.ascii.isDigit(s[0])) return false;
    for (s) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '.' and c != '$') return false;
    return true;
}
fn op(s: []const u8) []const u8 {
    return s[0 .. std.mem.indexOfAny(u8, s, " \t") orelse s.len];
}
fn regbit(w: []const u8) u3 {
    if (any(w, &.{ "rcx", "ecx", "cx", "ch", "cl" })) return cx;
    if (any(w, &.{ "r11", "r11d", "r11w", "r11b" })) return r11;
    return 0;
}
fn mentions(s: []const u8) u3 {
    var b: u3 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] != '%') continue;
        var n = i + 1;
        while (n < s.len and std.ascii.isAlphanumeric(s[n])) n += 1;
        b |= regbit(s[i + 1 .. n]);
        i = n - 1;
    }
    return b;
}
fn fullDest(s: []const u8) u3 {
    if (any(s, &.{ "%rcx", "%ecx" })) return cx;
    if (any(s, &.{ "%r11", "%r11d" })) return r11;
    return 0;
}
fn wordSrc(line: []const u8, frame: u32) ?[]const u8 {
    const l = tr(line);
    const pre = "movq ";
    const post = ", %rax";
    const tail = "(%rbp)";
    if (!std.mem.startsWith(u8, l, pre) or !std.mem.endsWith(u8, l, post) or l.len <= pre.len + post.len + tail.len + 1) return null;
    const x = l[pre.len .. l.len - post.len];
    if (x[0] != '-' or !std.mem.endsWith(u8, x, tail)) return null;
    const ds = x[1 .. x.len - tail.len];
    for (ds) |c| if (!std.ascii.isDigit(c)) return null;
    const n = std.fmt.parseInt(u32, ds, 10) catch return null;
    return if (n != 0 and n <= frame and n % 8 == 0) x else null;
}
const Match = struct { index: []const u8, base: []const u8, shift: u3 };
fn match(lines: []const []const u8, i: usize, frame: u32) ?Match {
    if (i + 8 > lines.len) return null;
    const index = wordSrc(lines[i], frame) orelse return null;
    const shift_s = tr(lines[i + 1]);
    const shift: u3 = if (eq(u8, shift_s, "shlq $1, %rax")) 1 else if (eq(u8, shift_s, "shlq $2, %rax")) 2 else if (eq(u8, shift_s, "shlq $3, %rax")) 3 else return null;
    if (!eq(u8, tr(lines[i + 2]), "movq %rax, %r11")) return null;
    const base = wordSrc(lines[i + 3], frame) orelse return null;
    const rest = [_][]const u8{ "movq %r11, %rcx", "addq %rcx, %rax", "movq %rax, %r11", "movq (%r11), %rax" };
    for (rest, 0..) |s, k| if (!eq(u8, tr(lines[i + 4 + k]), s)) return null;
    return .{ .index = index, .base = base, .shift = shift };
}
const Work = struct { ix: usize, live: u3 };
// Positive finite proof. A budget/unknown/indirect edge or externally
// observable endpoint with an outstanding bit loses only the scaled fold.
fn killed(lines: []const []const u8, labels: *const std.StringHashMap(usize), start: usize, frame: u32) bool {
    var pending: [160]Work = undefined;
    var n: usize = 1;
    pending[0] = .{ .ix = start, .live = flag | cx | r11 };
    var visited: [160]Work = undefined;
    var used: usize = 0;
    while (n != 0) {
        n -= 1;
        var w = pending[n];
        if (w.live == 0) continue;
        if (w.ix >= lines.len or used == visited.len) return false;
        var done = false;
        for (visited[0..used]) |old| if (old.ix == w.ix and old.live & w.live == w.live) {
            done = true;
            break;
        };
        if (done) continue;
        visited[used] = w;
        used += 1;
        // Never justify this fold using an instruction another indexed site may erase.
        if (match(lines, w.ix, frame) != null) return false;
        const t = tr(lines[w.ix]);
        if (t.len == 0 or t[t.len - 1] == ':') {
            pending[n] = .{ .ix = w.ix + 1, .live = w.live };
            n += 1;
            continue;
        }
        const h = op(t);
        const args = tr(t[h.len..]);
        if (eq(u8, h, "jmp") or any(h, &.{ "je", "jz", "jne", "jnz", "jl", "jle", "jg", "jge", "jb", "jbe", "ja", "jae", "js", "jns", "jo", "jno" })) {
            const jump = eq(u8, h, "jmp");
            if (!jump and w.live & flag != 0) return false;
            const dst = labels.get(args) orelse return false;
            if (n + 2 > pending.len) return false;
            pending[n] = .{ .ix = dst, .live = w.live };
            n += 1;
            if (!jump) {
                pending[n] = .{ .ix = w.ix + 1, .live = w.live };
                n += 1;
            }
            continue;
        }
        const defines = any(h, &.{ "movq", "movl", "movb", "movw", "movzbl", "movzwl", "movzbq", "movzwq", "movsbl", "movswl", "movslq", "movabsq", "leaq" });
        if (defines) {
            // Top-level operands use ", "; SIB sub-operands do not.
            const comma = std.mem.indexOf(u8, args, ", ") orelse return false;
            const src = tr(args[0..comma]);
            const dest = tr(args[comma + 2 ..]);
            const def = fullDest(dest);
            if (mentions(src) & w.live != 0 or (mentions(dest) & ~def) & w.live != 0) return false;
            w.live &= ~def;
        } else if (any(h, &.{ "addq", "subq", "cmpq", "cmpl", "cmpw", "cmpb", "testq", "testl", "testw", "testb", "andq", "orq", "xorq" })) {
            // These define conditional flags regardless of the incoming flags.
            // Logical AF is architecturally undefined in BOTH executions.
            if (mentions(args) & w.live != 0) return false;
            w.live &= ~flag;
        } else if (any(h, &.{ "imulq", "shlq", "shrq", "sarq", "incq", "decq", "notq", "negq" })) {
            if (mentions(args) & w.live != 0) return false;
            // Partial/shift-by-zero flag definitions cannot prove a kill.
        } else return false;
        if (w.live != 0) {
            pending[n] = .{ .ix = w.ix + 1, .live = w.live };
            n += 1;
        }
    }
    return true;
}
pub fn emit(a: A, out: *std.Io.Writer, text: []const u8) !void {
    if (!has(text, "    shlq $") or !has(text, "    movq (%r11), %rax") or text.len > 256 * 1024) return out.writeAll(text);
    var lines = std.array_list.Managed([]const u8).init(a);
    defer lines.deinit();
    var labels = std.StringHashMap(usize).init(a);
    defer labels.deinit();
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| {
        if (it.peek() == null and line.len == 0) break;
        const t = tr(line);
        if (t.len != 0 and t[t.len - 1] == ':') {
            const name = t[0 .. t.len - 1];
            if (!ident(name) or labels.contains(name)) return out.writeAll(text);
            try labels.put(name, lines.items.len);
        }
        try lines.append(line);
    }
    const xs = lines.items;
    if (xs.len < 12 or !eq(u8, tr(xs[1]), "pushq %rbp") or !eq(u8, tr(xs[2]), "movq %rsp, %rbp")) return out.writeAll(text);
    const pre = "subq $";
    const post = ", %rsp";
    const frame_line = tr(xs[3]);
    if (frame_line.len <= pre.len + post.len or !std.mem.startsWith(u8, frame_line, pre) or !std.mem.endsWith(u8, frame_line, post)) return out.writeAll(text);
    const frame = std.fmt.parseInt(u32, frame_line[pre.len .. frame_line.len - post.len], 10) catch return out.writeAll(text);
    if (frame == 0 or frame % 8 != 0) return out.writeAll(text);
    // Existing generated frames are established by this prologue and released
    // by leave/ret. A body redefinition of any frame-base alias is ineligible.
    for (xs[4..]) |raw| {
        const t = tr(raw);
        if (any(t, &.{ "popq %rbp", "popq %ebp", "enter", "iretq" })) return out.writeAll(text);
        if (std.mem.endsWith(u8, t, ", %rbp") or std.mem.endsWith(u8, t, ", %ebp") or std.mem.endsWith(u8, t, ", %bp") or std.mem.endsWith(u8, t, ", %bpl")) return out.writeAll(text);
    }
    var i: usize = 0;
    var begin: usize = 0;
    while (i < xs.len) : (i += 1) {
        const m = match(xs, i, frame) orelse continue;
        for (xs[begin..i]) |l| try out.print("{s}\n", .{l});
        if (killed(xs, &labels, i + 8, frame)) {
            try out.print("    movq {s}, %rcx\n    movq {s}, %rax\n    movq (%rax,%rcx,{d}), %rax\n", .{ m.index, m.base, @as(u8, 1) << m.shift });
        } else {
            // Same flags + exact register contents BEFORE the data load.
            // No stack word is ever loaded early past another memory access.
            try out.print("    movq {s}, %rcx\n    shlq ${d}, %rcx\n    movq {s}, %rax\n    addq %rcx, %rax\n    movq %rax, %r11\n    movq (%r11), %rax\n", .{ m.index, m.shift, m.base });
        }
        i += 7;
        begin = i + 1;
    }
    if (begin == 0) return out.writeAll(text);
    for (xs[begin..]) |l| try out.print("{s}\n", .{l});
}

const fixture = "f:\n    pushq %rbp\n    movq %rsp, %rbp\n    subq $32, %rsp\n" ++
    "    movq %rdx, -8(%rbp)\n    movq %rsi, -16(%rbp)\n" ++
    "    movq -8(%rbp), %rax\n    shlq $3, %rax\n    movq %rax, %r11\n    movq -16(%rbp), %rax\n" ++
    "    movq %r11, %rcx\n    addq %rcx, %rax\n    movq %rax, %r11\n    movq (%r11), %rax\n";
const end = "    leave\n    ret\n";
test "scaled direct load requires positive kills, including both branch successors and full-width register aliases" {
    const a = std.testing.allocator;
    const input = fixture ++ "    movq %rax, %r11\n    cmpq $1, %rax\n    je alt\n    movl %eax, %ecx\n    jmp done\nalt:\n    movq %rax, %rcx\ndone:\n" ++ end;
    var w: std.Io.Writer.Allocating = .init(a);
    defer w.deinit();
    try emit(a, &w.writer, input);
    try std.testing.expect(has(w.written(), "movq (%rax,%rcx,8), %rax"));
    try std.testing.expect(!has(w.written(), "shlq $3, %rax"));
    try std.testing.expect(has(w.written(), "cmpq $1, %rax\n    je alt"));
}
test "every observable flags, partial alias, call, implicit clobber or unsupported edge keeps full-state reduction" {
    const a = std.testing.allocator;
    const tails = [_][]const u8{
        "    jb alt\nalt:\n",                                                                                                            "    call local_leaf\n",                    "    movb %cl, %dil\n",        "    movq (%r11), %rdi\n",
        "    cmpq $1, %rax\n    je alt\n    movq %rax, %r11\n    movq %rax, %rcx\n    jmp finish\nalt:\n    movq %r11, %rdi\nfinish:\n", "    xorq %rdx, %rdx\n    movw %ax, %cx\n", "    pushfq\n    popq %r10\n", "    movq %rax, %r11\n    jmp *%rax\n",
    };
    for (tails) |t| {
        const s = try std.mem.concat(a, u8, &.{ fixture, t, end });
        defer a.free(s);
        var w: std.Io.Writer.Allocating = .init(a);
        defer w.deinit();
        try emit(a, &w.writer, s);
        try std.testing.expect(!has(w.written(), "(%rax,%rcx,"));
        try std.testing.expect(has(w.written(), "movq -8(%rbp), %rcx\n    shlq $3, %rcx\n    movq -16(%rbp), %rax\n    addq %rcx, %rax\n    movq %rax, %r11\n    movq (%r11), %rax"));
    }
}
test "different widths, unallocated or unaligned slots and interior labels keep original byte for byte" {
    const a = std.testing.allocator;
    const orig = fixture ++ end;
    for ([_]struct { []const u8, []const u8 }{ .{ "movq (%r11), %rax", "movzbl (%r11), %eax" }, .{ "movq -8(%rbp), %rax", "movq -7(%rbp), %rax" }, .{ "movq -8(%rbp), %rax", "movq -40(%rbp), %rax" }, .{ "movq %r11, %rcx", "interior:\n    movq %r11, %rcx" }, .{ "shlq $3, %rax", "shlq %cl, %rax" }, .{ "movq %rax, %r11\n    movq -16", "movq %rax, %r11\n    call normal\n    movq -16" } }) |x| {
        const inpt = try std.mem.replaceOwned(u8, a, orig, x[0], x[1]);
        defer a.free(inpt);
        var w: std.Io.Writer.Allocating = .init(a);
        defer w.deinit();
        try emit(a, &w.writer, inpt);
        try std.testing.expectEqualStrings(inpt, w.written());
    }
}
