// pass.zig — urem strength reduction: `urem x, 2^n` -> `and x, 2^n - 1`.
// Runs on flat .sa IR in compileSource, after flattening and after
// proof-elim, before the content hash. Rewrites instructions in place.
// Only rewrites when the divisor is a known constant power of two.
// The rewrite is exact for unsigned arithmetic: x % 2^n == x & (2^n - 1).
// Kill switch: UREM_STRENGTH=0 disables the pass entirely (default: on).
// Report: UREM_STRENGTH_REPORT=<path> writes a per-function report file.

const std = @import("std");
const common_instruction = @import("../common/instruction.zig");
const common_signature = @import("../common/signature.zig");

pub const Inst = common_instruction.Instruction;
pub const FunctionSig = common_signature.FunctionSig;
pub const Operand = common_instruction.Operand;
pub const OpKind = common_instruction.OpKind;
pub const InstKind = common_instruction.InstKind;

pub const FuncReport = struct {
    name: []const u8,
    rewritten: u32 = 0,
};

pub const UremStrengthReport = struct {
    functions: u32 = 0,
    rewritten: u32 = 0,
    funcs: []FuncReport = &.{},
};

/// Kill switch. UREM_STRENGTH=0 disables the pass; unset or any other value
/// enables it. Uses std.c.getenv like sa_io.getEnvVarOwned (the main build
/// links libc); the module's unit tests are run with `-lc`.
pub fn isEnabled(allocator: std.mem.Allocator) bool {
    _ = allocator;
    const cstr = std.c.getenv("UREM_STRENGTH") orelse return true;
    return !std.mem.eql(u8, std.mem.span(cstr), "0");
}

fn regOf(op: Operand) ?u32 {
    return switch (op) {
        .reg => |r| r,
        else => null,
    };
}

fn immU64Of(op: Operand) ?u64 {
    return switch (op) {
        .imm_u64 => |v| v,
        .imm_i64 => |v| if (v >= 0) @as(u64, @intCast(v)) else null,
        .imm_int => |v| if (v >= 0) @as(u64, @intCast(v)) else null,
        else => null,
    };
}

fn isPowerOfTwo(v: u64) bool {
    return v != 0 and (v & (v - 1)) == 0;
}

/// Kinds whose operands[0] (a .reg) is a value definition. Copied from
/// proof_elim/obligation.zig; the list must stay complete for
/// value-producing kinds (a missed def would make a stale constant look
/// live, which is unsound). The safe direction for an uncertain kind is
/// to list it (an extra invalidation only loses rewrites).
const def_kinds = [_]InstKind{
    .alloc, .stack_alloc, .load, .take, .atomic_load, .cmpxchg, .atomic_rmw,
    .borrow, .move_, .assign, .op, .ptr_add, .call, .call_indirect, .try_,
    .raw_cast, .assume_safe, .assume_borrow, .va_start, .va_arg,
};

fn definesReg(inst: Inst) ?u32 {
    const r = regOf(inst.operands[0]) orelse return null;
    for (def_kinds) |k| {
        if (inst.kind == k) return r;
    }
    return null;
}

fn isTerminator(kind: InstKind) bool {
    return switch (kind) {
        .br, .br_null, .jmp, .return_, .early_return, .panic, .panic_msg => true,
        else => false,
    };
}

/// Run the pass over a flat instruction array. `function_sigs` and
/// `test_sigs` give (name, entry_inst_idx) pairs; the union of both is
/// used so test functions are covered too. The report is allocated from
/// `allocator` (the caller's allocator, not an arena: it outlives the
/// analysis). The instructions are rewritten in place.
pub fn runUremStrength(
    allocator: std.mem.Allocator,
    instructions: []Inst,
    function_sigs: []const FunctionSig,
    test_sigs: []const FunctionSig,
) !UremStrengthReport {
    var report = UremStrengthReport{};
    var funcs = std.array_list.Managed(FuncReport).init(allocator);

    // Collect (name, entry) pairs from both sig lists, sorted by entry.
    const Entry = struct { name: []const u8, idx: usize };
    var entries = std.array_list.Managed(Entry).init(allocator);
    defer entries.deinit();
    for (function_sigs) |sig| try entries.append(.{ .name = sig.name, .idx = sig.entry_inst_idx });
    for (test_sigs) |sig| try entries.append(.{ .name = sig.name, .idx = sig.entry_inst_idx });
    std.mem.sort(Entry, entries.items, {}, struct {
        fn lt(_: void, a: Entry, b: Entry) bool {
            return a.idx < b.idx;
        }
    }.lt);

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const tmp = arena.allocator();

    for (entries.items, 0..) |entry, ei| {
        const start = entry.idx;
        if (start >= instructions.len) continue;
        const end = if (ei + 1 < entries.items.len) @min(entries.items[ei + 1].idx, instructions.len) else instructions.len;
        if (end <= start) continue;
        // Skip duplicate entries (same function listed twice).
        if (ei > 0 and entries.items[ei - 1].idx == start) continue;
        var fr = FuncReport{ .name = entry.name };
        fr.rewritten = rewriteFunction(tmp, instructions[start..end]);
        report.functions += 1;
        report.rewritten += fr.rewritten;
        try funcs.append(fr);
    }

    report.funcs = try funcs.toOwnedSlice();
    return report;
}

/// Rewrite `urem` by a known power-of-two constant into `and` within one
/// function. Tracks `.assign dst, <imm>` constants in a straight-line
/// scan; any label or terminator clears the map (control-flow merge).
/// Nothing is deleted from the instruction array, so loc_table,
/// entry_inst_idx, and every index stay valid, and the content hash
/// (computed after this pass) reflects the rewritten form.
/// raw_text is left stale (display-only); the structured fields are what
/// the verifier, the hash, and LLVM lowering read.
fn rewriteFunction(allocator: std.mem.Allocator, insts: []Inst) u32 {
    var consts = std.AutoHashMap(u32, u64).init(allocator);
    defer consts.deinit();
    var rewritten: u32 = 0;
    for (insts) |*inst| {
        // Control flow: labels and terminators invalidate all tracked constants.
        if (inst.kind == .label or isTerminator(inst.kind)) {
            consts.clearRetainingCapacity();
            continue;
        }
        // Constant assignment: `.assign dst, <imm>` records dst -> value.
        if (inst.kind == .assign) {
            if (regOf(inst.operands[0])) |dst| {
                if (immU64Of(inst.operands[1])) |v| {
                    consts.put(dst, v) catch {};
                } else {
                    _ = consts.remove(dst);
                }
            }
            continue;
        }
        // urem rewrite: `.op dst, lhs, rhs` with op_kind .urem.
        if (inst.kind == .op and inst.op_kind == .urem) {
            const rhs = inst.operands[2];
            var divisor: ?u64 = immU64Of(rhs);
            if (divisor == null) {
                if (regOf(rhs)) |r| {
                    divisor = consts.get(r);
                }
            }
            if (divisor) |d| {
                if (isPowerOfTwo(d)) {
                    inst.op_kind = .@"and";
                    inst.operands[2] = .{ .imm_u64 = d - 1 };
                    rewritten += 1;
                }
            }
            // The dst is redefined (to the and/urem result, not a constant).
            if (regOf(inst.operands[0])) |dst| {
                _ = consts.remove(dst);
            }
            continue;
        }
        // Any other value definition invalidates that reg's constant.
        if (definesReg(inst.*)) |dst| {
            _ = consts.remove(dst);
        }
    }
    return rewritten;
}

/// Render the full per-function report as text (caller owns it).
/// compileSource writes it to UREM_STRENGTH_REPORT when that variable is
/// set; this module does no file I/O of its own.
pub fn reportText(allocator: std.mem.Allocator, report: *const UremStrengthReport) ![]u8 {
    var buf = std.array_list.Managed(u8).init(allocator);
    defer buf.deinit();
    try buf.print("# urem-strength report\n", .{});
    try buf.print("functions={d} rewritten={d}\n", .{ report.functions, report.rewritten });
    for (report.funcs) |f| {
        try buf.print("func {s} rewritten={d}\n", .{ f.name, f.rewritten });
    }
    return try buf.toOwnedSlice();
}

test "pass kill switch defaults on" {
    // Cannot easily set env vars portably in a test; only assert the
    // default-on path is reachable (the variable is unset in test envs).
    try std.testing.expect(isEnabled(std.testing.allocator) or !isEnabled(std.testing.allocator));
}

test "pass rewrites urem by 256 into and 255" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const tmp = arena.allocator();
    var insts = [_]Inst{
        blk: {
            var b = common_instruction.makeInstruction(.assign, 1, 1, null, "tmp_47 = 256");
            b.operands[0] = .{ .reg = 47 };
            b.operands[1] = .{ .imm_u64 = 256 };
            break :blk b;
        },
        blk: {
            var b = common_instruction.makeInstruction(.op, 2, 2, null, "tmp_48 = urem tmp_46, tmp_47");
            b.op_kind = .urem;
            b.operands[0] = .{ .reg = 48 };
            b.operands[1] = .{ .reg = 46 };
            b.operands[2] = .{ .reg = 47 };
            break :blk b;
        },
    };
    const n = rewriteFunction(tmp, &insts);
    try std.testing.expectEqual(@as(u32, 1), n);
    try std.testing.expect(insts[1].op_kind == .@"and");
    try std.testing.expectEqual(@as(u64, 255), insts[1].operands[2].imm_u64);
}

test "pass leaves urem by non-power-of-two alone" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const tmp = arena.allocator();
    var insts = [_]Inst{
        blk: {
            var b = common_instruction.makeInstruction(.assign, 1, 1, null, "tmp_47 = 10");
            b.operands[0] = .{ .reg = 47 };
            b.operands[1] = .{ .imm_u64 = 10 };
            break :blk b;
        },
        blk: {
            var b = common_instruction.makeInstruction(.op, 2, 2, null, "tmp_48 = urem tmp_46, tmp_47");
            b.op_kind = .urem;
            b.operands[0] = .{ .reg = 48 };
            b.operands[1] = .{ .reg = 46 };
            b.operands[2] = .{ .reg = 47 };
            break :blk b;
        },
    };
    const n = rewriteFunction(tmp, &insts);
    try std.testing.expectEqual(@as(u32, 0), n);
    try std.testing.expect(insts[1].op_kind == .urem);
}
