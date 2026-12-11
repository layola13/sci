//! Experimental late SysV x86-64 scalar homes. It is intentionally not a
//! blanket register allocator: rewrite only two private physical qword slots
//! in an address-closed, positively classified function with a real backedge
//! and a direct call to a previously proven, same-object local leaf.
//! The original slots hold the incoming nonvolatile register values, so no
//! frame/argument offsets, stack alignment or flags change.
const std = @import("std");
const A = std.mem.Allocator;
const eq = std.mem.eql;
const Map = std.StringHashMap(void);
const reg = [_][]const u8{ "%r12", "%r13" };
const K = enum { plain, label, branch, jump, ret, leave, call };
const N = struct {
    raw: []const u8,
    k: K = .plain,
    target: []const u8 = "",
    to: usize = 0,
    slot: u16 = 0,
    mem: []const u8 = "",
    read: bool = false,
};
const S = struct { slot: u16, reads: u16 = 0, writes: u16 = 0, loop_reads: u16 = 0, in_loop: u16 = 0 };
fn in(v: []const u8, comptime set: []const []const u8) bool {
    inline for (set) |t| if (eq(u8, v, t)) return true;
    return false;
}
fn contains(v: []const u8, t: []const u8) bool {
    return std.mem.indexOf(u8, v, t) != null;
}
fn ident(v: []const u8) bool {
    if (v.len == 0 or std.ascii.isDigit(v[0])) return false;
    for (v) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '.') return false;
    return true;
}
fn gpr(v: []const u8) bool {
    return in(v, &.{ "%rax", "%rbx", "%rcx", "%rdx", "%rsi", "%rdi", "%r8", "%r9", "%r10", "%r11", "%r14", "%r15" });
}
fn frameWord(v: []const u8, frame: u32) ?u16 {
    const suf = "(%rbp)";
    if (v.len <= suf.len + 1 or v[0] != '-' or !std.mem.endsWith(u8, v, suf)) return null;
    const digits = v[1 .. v.len - suf.len];
    for (digits) |c| if (!std.ascii.isDigit(c)) return null;
    const n = std.fmt.parseInt(u16, digits, 10) catch return null;
    if (n == 0 or n % 8 != 0 or n > frame) return null;
    return n;
}
fn beforeEveryRead(a: A, nodes: []const N, slot: u16) !bool {
    // Only explore paths still carrying the ENTRY (undefined) slot value.
    // A full write kills that state. Thus cycles/joins and early returns are
    // covered without assuming a textual dominator or an initialized slot.
    const seen = try a.alloc(bool, nodes.len);
    defer a.free(seen);
    @memset(seen, false);
    var q = std.array_list.Managed(usize).init(a);
    defer q.deinit();
    try q.append(4);
    seen[4] = true;
    while (q.pop()) |idx| {
        const n = nodes[idx];
        if (n.slot == slot) {
            if (n.read) return false;
            continue;
        }
        if (n.k == .ret) continue;
        if (n.k == .branch or n.k == .jump) {
            if (!seen[n.to]) {
                seen[n.to] = true;
                try q.append(n.to);
            }
            if (n.k == .jump) continue;
        }
        if (idx + 1 >= nodes.len) return false;
        if (!seen[idx + 1]) {
            seen[idx + 1] = true;
            try q.append(idx + 1);
        }
    }
    return true;
}
const Outcome = enum { unchanged, leaf, changed };
fn analyze(a: A, out: *std.Io.Writer, src: []const u8, name: []const u8, known: *const Map, allow_caller: bool) !Outcome {
    if (src.len > 64 * 1024 or !ident(name) or contains(src, "%r12") or contains(src, "%r13")) return .unchanged;
    const has_call = contains(src, "    call ");
    if (has_call and !allow_caller) return .unchanged;
    var ns = std.array_list.Managed(N).init(a);
    defer ns.deinit();
    var labels = std.StringHashMap(usize).init(a);
    defer labels.deinit();
    const trim = std.mem.trim;
    var it = std.mem.tokenizeScalar(u8, src, '\n');
    var frame: u32 = 0;
    var calls: usize = 0;
    while (it.next()) |raw| {
        if (ns.items.len >= 1024) return .unchanged;
        const t = trim(u8, raw, " \t");
        const i = ns.items.len;
        var n = N{ .raw = raw };
        if (i == 0) {
            if (t.len < 2 or t[t.len - 1] != ':' or !eq(u8, t[0 .. t.len - 1], name)) return .unchanged;
            n.k = .label;
        } else if (i == 1) {
            if (!eq(u8, t, "pushq %rbp")) return .unchanged;
        } else if (i == 2) {
            if (!eq(u8, t, "movq %rsp, %rbp")) return .unchanged;
        } else if (i == 3) {
            const pre = "subq $";
            const post = ", %rsp";
            if (t.len <= pre.len + post.len or !std.mem.startsWith(u8, t, pre) or !std.mem.endsWith(u8, t, post)) return .unchanged;
            frame = std.fmt.parseInt(u32, t[pre.len .. t.len - post.len], 10) catch return .unchanged;
            if (frame == 0 or frame % 16 != 0 or frame > 8192) return .unchanged;
        } else if (std.mem.endsWith(u8, t, ":")) {
            const lab = t[0 .. t.len - 1];
            if (!ident(lab) or labels.contains(lab)) return .unchanged;
            try labels.put(lab, i);
            n.k = .label;
        } else {
            if (t.len == 0 or t[0] == '.' or contains(t, "#") or contains(t, ";")) return .unchanged;
            const z = std.mem.indexOfScalar(u8, t, ' ') orelse t.len;
            const op = t[0..z];
            const args = trim(u8, t[z..], " \t");
            if (in(op, &.{ "je", "jne", "jz", "jnz", "ja", "jae", "jb", "jbe", "jg", "jge", "jl", "jle", "js", "jns", "jo", "jno", "jmp" })) {
                if (!ident(args)) return .unchanged;
                n.k = if (eq(u8, op, "jmp")) .jump else .branch;
                n.target = args;
            } else if (eq(u8, op, "call")) {
                // A symbol being declared is insufficient. Only a local,
                // non-exported function whose emitted instructions preserve
                // these exact registers and whose branches are closed counts.
                if (!ident(args) or !known.contains(args)) return .unchanged;
                calls += 1;
                n.k = .call;
            } else if (eq(u8, t, "leave")) {
                n.k = .leave;
            } else if (eq(u8, t, "ret")) {
                if (ns.items[i - 1].k != .leave) return .unchanged;
                n.k = .ret;
            } else if (eq(u8, t, "syscall")) {
                // Only the emitter's terminal Linux exit, never other syscalls.
                // Include hypothetical fallthrough in the may-uninit walk.
                if (!eq(u8, trim(u8, ns.items[i - 1].raw, " \t"), "movq $60, %rax")) return .unchanged;
            } else if (!in(op, &.{ "movq", "movl", "movw", "movb", "movzbl", "movzwl", "movslq", "movsbl", "movswl", "movzbq", "movzwq", "leaq", "addq", "subq", "imulq", "andq", "orq", "xorq", "shlq", "shrq", "sarq", "cmpq", "testq", "sete", "setne", "setl", "setle", "setg", "setge", "setb", "setbe", "seta", "setae", "negq", "notq", "incq", "decq" })) return .unchanged;
            // No aliases of SP or BP. A direct aligned MOVQ to/from one slot
            // is the only access to this frame allowed anywhere in the body.
            inline for (.{ "%rsp", "%esp", "%sp", "%spl", "%ebp", "%bp", "%bpl" }) |bad| if (contains(args, bad)) return .unchanged;
            if (contains(args, "%rbp")) {
                if (!eq(u8, op, "movq")) return .unchanged;
                const c = std.mem.indexOfScalar(u8, args, ',') orelse return .unchanged;
                const x = trim(u8, args[0..c], " \t");
                const y = trim(u8, args[c + 1 ..], " \t");
                if (frameWord(x, frame)) |s| {
                    if (!gpr(y)) return .unchanged;
                    n.slot = s;
                    n.read = true;
                    n.mem = x;
                } else if (frameWord(y, frame)) |s| {
                    if (!gpr(x)) return .unchanged;
                    n.slot = s;
                    n.mem = y;
                } else return .unchanged;
            }
        }
        try ns.append(n);
    }
    const nodes = ns.items;
    if (nodes.len <= 5 or nodes[nodes.len - 1].k != .ret) return .unchanged;
    const delta = try a.alloc(i16, nodes.len + 1);
    defer a.free(delta);
    @memset(delta, 0);
    var backwards: usize = 0;
    for (nodes, 0..) |*n, i| {
        if (n.k == .leave and (i + 1 >= nodes.len or nodes[i + 1].k != .ret)) return .unchanged;
        if (n.k == .jump or n.k == .branch) {
            n.to = labels.get(n.target) orelse return .unchanged;
            if (n.to < 4) return .unchanged;
            if (n.to <= i) {
                delta[n.to] += 1;
                delta[i + 1] -= 1;
                backwards += 1;
            }
        }
    }
    if (calls == 0) return .leaf;
    if (backwards == 0 or !allow_caller) return .unchanged;
    var stats = std.AutoHashMap(u16, S).init(a);
    defer stats.deinit();
    var depth: i16 = 0;
    for (nodes, 0..) |n, i| {
        depth += delta[i];
        if (n.slot == 0) continue;
        const e = try stats.getOrPut(n.slot);
        if (!e.found_existing) e.value_ptr.* = .{ .slot = n.slot };
        if (n.read) e.value_ptr.reads += 1 else e.value_ptr.writes += 1;
        if (depth > 0) {
            e.value_ptr.in_loop += 1;
            if (n.read) e.value_ptr.loop_reads += 1;
        }
    }
    var ranked = std.array_list.Managed(S).init(a);
    defer ranked.deinit();
    var vals = stats.valueIterator();
    while (vals.next()) |s| {
        if (s.reads >= 3 and s.writes != 0 and s.loop_reads >= 2 and s.in_loop >= 3) try ranked.append(s.*);
    }
    std.mem.sort(S, ranked.items, {}, struct {
        fn less(_: void, x: S, y: S) bool {
            const sx = @as(u32, x.in_loop) * 4 + x.reads + x.writes;
            const sy = @as(u32, y.in_loop) * 4 + y.reads + y.writes;
            return if (sx == sy) x.slot < y.slot else sx > sy;
        }
    }.less);
    var chosen: [2]u16 = undefined;
    var count: usize = 0;
    for (ranked.items[0..@min(ranked.items.len, 8)]) |s| {
        if (try beforeEveryRead(a, nodes, s.slot)) {
            chosen[count] = s.slot;
            count += 1;
            if (count == 2) break;
        }
    }
    if (count == 0) return .unchanged;
    // All validation completes before writing anything. No transformation
    // touches FLAGS, CALL, fallthrough, target, stack layout or memory widths.
    for (nodes, 0..) |n, i| {
        if (n.k == .leave) {
            for (chosen[0..count], 0..) |s, k| try out.print("    movq -{d}(%rbp), {s}\n", .{ s, reg[k] });
        }
        var replaced = false;
        for (chosen[0..count], 0..) |s, k| if (n.slot == s) {
            const at = std.mem.indexOf(u8, n.raw, n.mem) orelse unreachable;
            try out.print("{s}{s}{s}\n", .{ n.raw[0..at], reg[k], n.raw[at + n.mem.len ..] });
            replaced = true;
            break;
        };
        if (!replaced) try out.print("{s}\n", .{n.raw});
        if (i == 3) for (chosen[0..count], 0..) |s, k| try out.print("    movq {s}, -{d}(%rbp)\n", .{ reg[k], s });
    }
    return .changed;
}
pub fn emit(allocator: A, out: *std.Io.Writer, src: []const u8, name: []const u8, local: bool, allow_caller: bool, leaves: *Map) !void {
    var temp = std.heap.ArenaAllocator.init(allocator);
    defer temp.deinit();
    const result = try analyze(temp.allocator(), out, src, name, leaves, allow_caller);
    if (result == .leaf and local) try leaves.put(name, {});
    if (result != .changed) try out.writeAll(src);
}

const fixture =
    "scan:\n" ++
    "    pushq %rbp\n    movq %rsp, %rbp\n    subq $16, %rsp\n" ++
    "    movq %rdi, -8(%rbp)\nloop:\n    movq -8(%rbp), %rax\n    testq %rax, %rax\n    je done\n" ++
    "    movq -8(%rbp), %rdi\n    call local_leaf\n    movq -8(%rbp), %rcx\n" ++
    "    subq $1, %rcx\n    movq %rcx, -8(%rbp)\n    jmp loop\ndone:\n" ++
    "    movq -8(%rbp), %rax\n    leave\n    ret\n";

test "two-stage proof records only a closed private leaf and preserves frame and FLAGS" {
    const a = std.testing.allocator;
    var map = Map.init(a);
    defer map.deinit();
    var out: std.Io.Writer.Allocating = .init(a);
    defer out.deinit();
    const leaf = "local_leaf:\n    pushq %rbp\n    movq %rsp, %rbp\n    subq $16, %rsp\n    movq %rdi, %rax\n    leave\n    ret\n";
    try emit(a, &out.writer, leaf, "local_leaf", false, false, &map);
    try std.testing.expect(!map.contains("local_leaf"));
    try emit(a, &out.writer, leaf, "local_leaf", true, false, &map);
    try std.testing.expect(map.contains("local_leaf"));
    var dst: std.Io.Writer.Allocating = .init(a);
    defer dst.deinit();
    try emit(a, &dst.writer, fixture, "scan", true, true, &map);
    const s = dst.written();
    try std.testing.expect(!eq(u8, s, fixture));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, s, "-8(%rbp)")); // only original save + restore
    for ([_][]const u8{ "subq $16, %rsp\n    movq %r12, -8(%rbp)", "movq -8(%rbp), %r12\n    leave\n    ret", "testq %rax, %rax\n    je done", "call local_leaf", "jmp loop" }) |x| try std.testing.expect(contains(s, x));
}
test "unsupported frame access, unaudited call, entry edge or missing definition keeps exact bytes" {
    const a = std.testing.allocator;
    var map = Map.init(a);
    defer map.deinit();
    try map.put("local_leaf", {});
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "call local_leaf", "call external_service" },                            .{ "call local_leaf", "call *%r10" },                                   .{ "jmp loop", "jmp foreign" },
        .{ "movq %rdi, -8(%rbp)", "leaq -8(%rbp), %r10\n    movq %rdi, -8(%rbp)" }, .{ "movq %rdi, -8(%rbp)", "movq %rsp, %r10\n    movq %rdi, -8(%rbp)" }, .{ "movq %rdi, -8(%rbp)", "je loop\n    movq %rdi, -8(%rbp)" },
        .{ "movq %rdi, -8(%rbp)", "movl %edi, -8(%rbp)" },                          .{ "movq %rdi, -8(%rbp)", "movq %r12, -8(%rbp)" },                      .{ "movq %rdi, -8(%rbp)", "movq %rdi, -7(%rbp)" },
        .{ "call local_leaf", "syscall" },                                          .{ "call local_leaf", "pushq %rdi\n    call local_leaf" },              .{ "leave\n    ret", "leave\nother:\n    ret" },
        .{ "jmp loop", "jmp done" },
    };
    for (cases) |p| {
        const s = try std.mem.replaceOwned(u8, a, fixture, p[0], p[1]);
        defer a.free(s);
        var dst: std.Io.Writer.Allocating = .init(a);
        defer dst.deinit();
        try emit(a, &dst.writer, s, "scan", true, true, &map);
        try std.testing.expectEqualStrings(s, dst.written());
    }
}
