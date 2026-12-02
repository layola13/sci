// obligation.zig — extract "loop induction variable vs len" obligations
// from flat SA instructions, prove them, and verify the proofs.
//
// Scope (prototype): the loop-induction-variable-vs-len class, plus
// (round 3) the dominating-check class. A check is in the IV class when:
//   * it sits in a loop body (textual loop: a backward `jmp` to a header
//     label whose block ends in a conditional `br` on an unsigned
//     comparison), and
//   * the loop header compares an induction variable `iv` against a bound
//     loaded from (base, field-offset), and
//   * the header may be reached through a chain of bounds checks on
//     the condition's own indices (the condition's Vec indexing emits
//     its checks first); the real condition is found by following the
//     OK-chain past leading bounds-check `br`s, and
//   * the check's bound base may be a fresh register recomputing the
//     same address; two bases are the same location when their
//     defining chains compute the same value (see sameValue), and
//   * the check compares the same `iv` (same register, no redefinition
//     between head and check) against a load of the same (base, offset),
//     and
//   * the check's false target is a block holding exactly one `panic`
//     (this is what distinguishes a bounds check from e.g. a VPUSH
//     capacity check, whose false target is a call block), and
//   * `iv` is incremented by a positive constant in the loop body, and
//   * on the path from the head load to the check load there is no memory
//     write, no call, no redefinition of the base register, and no `take`
//     of the bound location (the strict rule closes the aliasing hole:
//     with no store at all on the path, no aliased store can change len).
//
// A check is in the dominating-check class (round 3) when:
//   * it sits in a loop body, and
//   * some comparison on the OK-chain from the header to the body entry
//     (an "entry fact": a bounds check the loop condition's own indexing
//     emits, or the real loop condition itself) compares the same index
//     against a load of the same (base, offset), and
//   * the index and the bound base are not redefined between the fact
//     and the check, and
//   * the fact's bound base is a leaf register (a function parameter:
//     its value is a local, not a field of a struct a call could reach
//     through a containing pointer), and
//   * on the path from the fact's bound load to the check's bound load,
//     every store's effective address provably differs from the bound
//     location (same base + same offset, following ptr_add/assign/move
//     displacement chains), every call provably does not receive the
//     bound base or a pointer derived from it (argument names resolved
//     through the symbol table), there is no redefinition of the bound
//     base, and no `take` of the bound location (the relaxed mutation
//     scan; see mutationScanDom). The bound base must not escape the
//     function (never stored as a value, never borrowed), so no load
//     can return it and no callee can hold a pointer to it.
// A dominating fact must be a *different* comparison than the check
// itself: a check cannot prove itself. The IV class is tried first;
// the dominating class is tried when the IV gates fail (in particular
// when there is no positive-constant increment, as in a loop whose
// index is a loop-invariant parameter).
//
// Round 4 extends the dominating class in two ways (Rung 1 only):
//   * facts are also collected from the loop body: the comparisons on
//     the single-predecessor chain dominating the check (see
//     collectBodyFacts). A fact on a nested Vec's length lives in the
//     body, not on the header's OK-chain.
//   * the leaf-register requirement on the fact's bound base is
//     replaced by D6': the base's defining chain must be pure
//     (borrow/load/ptr_add/assign/add-mul only, rooted at leaf
//     registers), and the mutation scan for such a base is the Rung-1
//     chain scan (see mutationScanDomChain): the interval must contain
//     no store, atomic, call, or take, and no chain register may be
//     redefined there, and the chain's leaf roots must not escape the
//     function. Intervals containing a store or a call are NOT covered
//     by Rung 1 (that is later work, Rung 2).
//
// Soundness notes (read before extending):
//   * Loops are found textually: the plugin emits structured while loops
//     (header, body, exit in order, one backward `jmp`). A general
//     CFG/dominator analysis is extension work for unstructured .sa.
//   * Register "versions" are counted textually from the function start.
//     head-version == check-version means no redefinition of that register
//     occurs textually between head and check; since control flows forward
//     from head to check within one iteration, that is the no-change
//     property the proof needs.
//   * The mutation scan covers the textual range [head-load, check-load],
//     which contains every instruction on the head->check path (forward
//     flow) plus possibly extra ones; extra ones only lose proofs.
//   * Facts are exactly one inequality: the head condition. The goal is
//     the check condition, over the same two variables (iv, bound).
//     The prover (fm) is untrusted; every certificate is re-checked by
//     linear.checkCertificate before anything is marked proven.

const std = @import("std");
const common_instruction = @import("../common/instruction.zig");
const symbol_table = @import("../flattener/symbol.zig");
const linear = @import("linear.zig");
const fm = @import("fm.zig");

pub const SymbolTable = symbol_table.SymbolTable;

pub const Inst = common_instruction.Instruction;
pub const InstKind = common_instruction.InstKind;
pub const OpKind = common_instruction.OpKind;
pub const Operand = common_instruction.Operand;

pub const CheckStatus = enum {
    /// Proved and verified: the check's branch may be removed.
    proven,
    /// In the target class but the prover could not prove it.
    unproven,
    /// A bounds-check-shaped site that is not the IV-vs-len class.
    not_target_class,
};

pub const Obligation = struct {
    br_idx: usize,
    ok_label: u32,
    oob_label: u32,
    func_name: []const u8,
    source_line: u32,
    upstream_file: ?[]const u8,
    upstream_line: ?u32,
    upstream_col: ?u32,
    head_fact: linear.Ineq,
    goal: linear.Ineq,
    status: CheckStatus,
    reason: []const u8,
    /// Verified certificate (weights owned by the caller's arena).
    cert: ?linear.Certificate,
};

pub const ProofStats = struct {
    functions_scanned: u32 = 0,
    loops_found: u32 = 0,
    checks_found: u32 = 0,
    target_class: u32 = 0,
    proven: u32 = 0,
    unproven: u32 = 0,
    not_target_class: u32 = 0,
};

/// The result of analyzing one function. Named (not anonymous) so the
/// no-table wrapper and the with-symbols entry point share one type.
pub const AnalyzeResult = struct {
    obligations: []Obligation,
    stats: ProofStats,
};

// ---------------------------------------------------------------- helpers

fn regOf(op: Operand) ?u32 {
    return switch (op) {
        .reg => |r| r,
        else => null,
    };
}

/// Resolve an operand to a register id, handling both resolved `.reg`
/// operands and `.text` register names (resolved through the symbol
/// table). The flattened IR leaves some operands -- notably a `store`
/// value -- as text names, and plain regOf() returns null for those.
fn regOfSym(op: Operand, symbols: ?*const SymbolTable) ?u32 {
    switch (op) {
        .reg => |r| return r,
        .text => |t| {
            const syms = symbols orelse return null;
            return syms.findId(t);
        },
        else => return null,
    }
}

fn labelOf(op: Operand) ?u32 {
    return switch (op) {
        .label => |l| l,
        else => null,
    };
}

fn immI64Of(op: Operand) ?i64 {
    return switch (op) {
        .imm_i64 => |v| v,
        .imm_u64 => |v| if (v <= std.math.maxInt(i64)) @as(i64, @intCast(v)) else null,
        .imm_int => |v| v,
        else => null,
    };
}

/// Kinds whose operands[0] (a .reg) is a value definition. Anything not
/// listed here is treated as NOT defining a register; the list must stay
/// complete for value-producing kinds (a missed def would make two
/// different values look like one version, which is unsound). The safe
/// direction for an uncertain kind is to list it (an extra version bump
/// only loses proofs).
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

fn isMemoryWrite(kind: InstKind) bool {
    return switch (kind) {
        .store, .atomic_store, .atomic_rmw, .cmpxchg => true,
        else => false,
    };
}

fn isCall(kind: InstKind) bool {
    return switch (kind) {
        .call, .call_indirect => true,
        else => false,
    };
}

/// Number of definitions of `reg` in insts[lo..hi). The "version" of a
/// register at an instruction index.
fn versionAt(insts: []const Inst, lo: usize, hi: usize, reg: u32) u32 {
    var v: u32 = 0;
    var i = lo;
    while (i < hi and i < insts.len) : (i += 1) {
        if (definesReg(insts[i])) |d| {
            if (d == reg) v += 1;
        }
    }
    return v;
}

/// Index of the `label` instruction defining `label_id`, or null.
fn findLabelDef(insts: []const Inst, label_id: u32) ?usize {
    for (insts, 0..) |inst, i| {
        if (inst.kind != .label) continue;
        if (labelOf(inst.operands[1])) |l| {
            if (l == label_id) return i;
        }
    }
    return null;
}

/// Index just past the block starting at `start` (a label instruction, or
/// the function start). A block ends after its terminator, or before the
/// next label / function declaration.
fn blockEnd(insts: []const Inst, start: usize) usize {
    var i = start;
    while (i < insts.len) : (i += 1) {
        const k = insts[i].kind;
        if (i != start and (k == .label or k == .func_decl or k == .ffi_wrapper_decl or k == .extern_decl or k == .export_decl or k == .test_decl or k == .gpu_decl)) {
            return i;
        }
        if (isTerminator(k)) return i + 1;
    }
    return insts.len;
}

/// The block holding exactly one `panic` and nothing else (after its
/// label). Returns the panic's index.
fn lonePanicBlock(insts: []const Inst, label_idx: usize) ?usize {
    const end = blockEnd(insts, label_idx);
    // label + exactly one instruction, which is a panic.
    if (end - label_idx != 2) return null;
    if (insts[label_idx + 1].kind != .panic) return null;
    return label_idx + 1;
}

/// A comparison (op_kind, lhs, rhs) normalized to an (iv, bound)
/// inequality over variables (0 = iv, 1 = bound). Returns null when the
/// comparison is not an unsigned iv-vs-bound comparison. `iv_reg` and
/// `bound_reg` are the two registers involved (in either order).
fn normalizeCmp(op_kind: OpKind, lhs: u32, rhs: u32, iv_reg: u32, bound_reg: u32) ?linear.Ineq {
    // iv < bound
    if (lhs == iv_reg and rhs == bound_reg) {
        return switch (op_kind) {
            .ult => linear.ultIneq(0, 1, 2),
            .ule => linear.uleIneq(0, 1, 2),
            else => null,
        };
    }
    // bound > iv  (same relation, operands swapped)
    if (lhs == bound_reg and rhs == iv_reg) {
        return switch (op_kind) {
            .ugt => linear.ultIneq(0, 1, 2),
            .uge => linear.uleIneq(0, 1, 2),
            else => null,
        };
    }
    return null;
}

/// Find the instruction in insts[lo..hi) that defines `reg` (searching
/// backward from `hi`), or null.
fn findDef(insts: []const Inst, lo: usize, hi: usize, reg: u32) ?usize {
    var i = hi;
    while (i > lo) {
        i -= 1;
        if (definesReg(insts[i])) |d| {
            if (d == reg) return i;
        }
    }
    return null;
}

/// A bound load: `dst = load base+offset as ty`. Returns (base, offset).
fn loadOperands(inst: Inst) ?struct { base: u32, offset: u64 } {
    if (inst.kind != .load) return null;
    const base = regOf(inst.operands[1]) orelse return null;
    const offset = switch (inst.operands[2]) {
        .imm_u64 => |v| v,
        .imm_i64 => |v| if (v >= 0) @as(u64, @intCast(v)) else return null,
        .imm_int => |v| if (v >= 0) @as(u64, @intCast(v)) else return null,
        else => return null,
    };
    return .{ .base = base, .offset = offset };
}

/// Recognize an induction-variable increment of `iv_reg` in
/// insts[lo..hi): `iv = add iv, k` (direct) or `tmp = add iv, k` followed
/// by `iv = add tmp, 0` (copy form), with k a positive constant (an
/// immediate, or a register assigned a positive immediate). Returns the
/// increment amount, or null.
fn findIVIncrement(insts: []const Inst, lo: usize, hi: usize, iv_reg: u32) ?i64 {
    var i = lo;
    while (i < hi and i < insts.len) : (i += 1) {
        const inst = insts[i];
        if (inst.kind != .op or inst.op_kind != .add) continue;
        const dst = regOf(inst.operands[0]) orelse continue;
        const lhs = inst.operands[1];
        const rhs = inst.operands[2];
        // One side must be iv_reg, the other a positive constant.
        const other: ?Operand = if (regOf(lhs)) |r| (if (r == iv_reg) rhs else null) else null;
        const other2: ?Operand = if (regOf(rhs)) |r| (if (r == iv_reg) lhs else null) else null;
        const const_op = other orelse other2 orelse continue;
        const k = constValue(insts, lo, i, const_op) orelse continue;
        if (k <= 0) continue;
        if (dst == iv_reg) return k; // direct form
        // Copy form: later `iv = add tmp, 0`.
        var j = i + 1;
        while (j < hi and j < insts.len) : (j += 1) {
            const c = insts[j];
            if (c.kind != .op or c.op_kind != .add) continue;
            if (regOf(c.operands[0]) orelse 0 != iv_reg) continue;
            const cl = c.operands[1];
            const cr = c.operands[2];
            const is_copy = (regOf(cl) == dst and immI64Of(cr) == 0) or
                (regOf(cr) == dst and immI64Of(cl) == 0);
            if (is_copy) return k;
        }
    }
    return null;
}

/// The constant value of an operand: an immediate, or a register defined
/// in insts[lo..hi) by `reg = <immediate>` (an assign).
fn constValue(insts: []const Inst, lo: usize, hi: usize, op: Operand) ?i64 {
    if (immI64Of(op)) |v| return v;
    const r = regOf(op) orelse return null;
    const def_idx = findDef(insts, lo, hi, r) orelse return null;
    const def = insts[def_idx];
    if (def.kind != .assign) return null;
    return immI64Of(def.operands[1]);
}

/// Do two operands denote the same value? Immediates compare by value;
/// registers compare through `sameValue`. Used to compare the operands
/// of two defining instructions while checking base equivalence.
fn sameOperand(insts: []const Inst, func_start: usize, o1: Operand, pos1: usize, o2: Operand, pos2: usize, depth: u32, min_head: *usize) bool {
    if (immI64Of(o1)) |v1| {
        if (immI64Of(o2)) |v2| return v1 == v2;
        return false;
    }
    if (immI64Of(o2) != null) return false;
    const r1 = regOf(o1) orelse return false;
    const r2 = regOf(o2) orelse return false;
    return sameValue(insts, func_start, r1, pos1, r2, pos2, depth, min_head);
}

/// Do two registers hold the same value, where `r1` is used at `pos1`
/// and `r2` at `pos2`? The defining instruction chains must be
/// structurally identical over the pure kinds the plugin uses to
/// compute an address (load / ptr_add / add-mul / borrow / assign):
/// same kinds, same op kinds, same constants, same leaf registers.
/// A leaf is a register with no definition in [func_start, use) —
/// typically a function parameter; two leaves are the same value when
/// they are the same register and it is not redefined between the two
/// uses. `min_head` records the earliest head-side (first-argument)
/// definition visited, so the caller can extend its no-store scan over
/// the head chain. A load's value also depends on memory; the caller
/// must guarantee no store/call between the two chains (the mutation
/// scan in analyzeCheck does this over [head chain start, check bound
/// load)). Anything unrecognized returns false: the safe direction is
/// to lose a proof, never to claim a false equivalence.
/// Cross-Vec length equality (vectorize fix, Muse DM 27562 step 2).
/// Returns true when the two Vec_len loads -- the check bound
/// (`load check_base+offset`) and the head bound (`load head_base+offset`)
/// -- provably return the same value at the check point, even though the
/// bases are different Vecs. Sound and conservative: false unless proven.
///
/// Proof strategy (textual, matching this file's design): find a loop L
/// textually before the check whose body increments BOTH Vecs' len fields
/// by exactly 1, once each per iteration, with both Vecs starting at
/// length 0 before L, and with no other store to either len field
/// between L's end and the check. Then both lengths equal L's trip count
/// at the check, hence are equal.
///
/// A len increment is the triple:
///   tmp_len = load Vec+offset
///   tmp_new = add tmp_len, 1        (direct, or copy form via add tmp, 0)
///   store Vec+offset, tmp_new
/// (The `!tmp` release markers between them are ignored.)
fn vecLengthsEqual(
    insts: []const Inst,
    func_start: usize,
    check_base: u32,
    head_base: u32,
    vec_len_offset: u64,
    check_load_idx: usize,
    head_load_idx: usize,
    symbols: ?*const SymbolTable,
) bool {
    // The two loads must be Vec_len loads at the same offset (caller
    // already checked bound_offset == head.bound_offset).
    _ = func_start; // scan goes to function start (0), not the loop header
    _ = head_load_idx;
    // Scan backward from the check to the FUNCTION start (index 0) for
    // a loop (backward jmp) whose body increments both len fields by 1,
    // once each. NOTE: func_start is the xform loop header, NOT the
    // function start -- the build loop is BEFORE it, so scanning only to
    // func_start would never find the build loop.
    var i = check_load_idx;
    while (i > 0) {
        i -= 1;
        const inst = insts[i];
        if (inst.kind != .jmp) continue;
        const target = labelOf(inst.operands[1]) orelse continue;
        const header_idx = findLabelDef(insts, target) orelse continue;
        if (header_idx >= i) continue; // forward jump, not a back edge
        // Candidate build loop: body is [header_idx, i].
        const c_check = countLenIncrements(insts, header_idx, i, check_base, vec_len_offset, symbols);
        const c_head = countLenIncrements(insts, header_idx, i, head_base, vec_len_offset, symbols);
        if (c_check == 1 and c_head == 1)
        {
            // Both Vecs incremented exactly once per iteration of L.
            // Now verify: (a) both started at 0 before L, (b) no other
            // store to either len field in [L end, check).
            if (vecLenIsZeroBefore(insts, 0, header_idx, check_base, vec_len_offset, symbols) and
                vecLenIsZeroBefore(insts, 0, header_idx, head_base, vec_len_offset, symbols) and
                noLenStoreBetween(insts, i, check_load_idx, check_base, vec_len_offset) and
                noLenStoreBetween(insts, i, check_load_idx, head_base, vec_len_offset))
            {
                return true;
            }
        }
    }
    return false;
}

/// Count len-increment stores to `base+offset` in insts[lo..hi):
/// a `store base+offset, v` where v is defined (in the same range) by
/// `add len, 1` with len loaded from `base+offset`. Returns the count.
fn countLenIncrements(insts: []const Inst, lo: usize, hi: usize, base: u32, offset: u64, symbols: ?*const SymbolTable) u32 {
    var count: u32 = 0;
    var i = lo;
    while (i < hi and i < insts.len) : (i += 1) {
        const st = storeOperands(insts[i]) orelse continue;
        if (st.base != base or st.offset != offset) continue;
        // Stored value must be `len + 1` where len was loaded from base+offset.
        const val = regOfSym(insts[i].operands[2], symbols) orelse continue;
        const def_idx = findDef(insts, lo, i, val) orelse continue;
        const def = insts[def_idx];
        if (def.kind != .op or def.op_kind != .add) continue;
        const l = def.operands[1];
        const r = def.operands[2];
        const one_side: ?Operand = if (regOfSym(l, symbols)) |_| r else if (regOfSym(r, symbols)) |_| l else null;
        const one = one_side orelse continue;
        if (immI64Of(one) != 1) continue;
        const len_reg = if (regOfSym(l, symbols)) |lr| lr else regOfSym(r, symbols) orelse continue;
        const len_def_idx = findDef(insts, lo, def_idx, len_reg) orelse continue;
        const len_def = insts[len_def_idx];
        const ld = loadOperands(len_def) orelse continue;
        if (ld.base == base and ld.offset == offset) count += 1;
    }
    return count;
}

/// True when Vec `base`'s len field is 0 just before `loop_header_idx`:
/// the most recent store to `base+offset` before the loop (if any) stored
/// immediate 0 (or a register provably 0), or there is no store at all
/// AND the Vec was freshly created by a `sa_vec_new()` call (VEC_NEW).
/// Conservative: any other store, or a Vec whose creation cannot be
/// traced to sa_vec_new, returns false.
fn vecLenIsZeroBefore(insts: []const Inst, func_start: usize, loop_header_idx: usize, base: u32, offset: u64, symbols: ?*const SymbolTable) bool {
    var i = loop_header_idx;
    while (i > func_start) {
        i -= 1;
        const st = storeOperands(insts[i]) orelse continue;
        if (st.base != base or st.offset != offset) continue;
        // Most recent store to this len field before the loop.
        const val = insts[i].operands[2];
        if (immI64Of(val)) |v| return v == 0;
        // Stored a register: only accept it if that register is provably 0
        // (defined by `reg = 0` assign). Otherwise unknown -> false.
        const r = regOf(val) orelse return false;
        const def_idx = findDef(insts, func_start, i, r) orelse return false;
        const def = insts[def_idx];
        if (def.kind != .assign) return false;
        return immI64Of(def.operands[1]) == 0;
    }
    // No store to this len field before the loop: accept only if the Vec
    // base traces (through assign/move copies) to a fresh sa_vec_new()
    // call, which initializes len to 0. Otherwise unknown -> false.
    // (A Vec passed in as a parameter has unknown length and must NOT
    // be assumed 0 -- that would be unsound.)
    return vecBaseIsFreshNew(insts, func_start, loop_header_idx, base, symbols);
}

/// True when register `base` traces (through assign/move copies) to a
/// `call @sa_vec_new()` (VEC_NEW) before `before_idx`. A fresh Vec from
/// sa_vec_new has len 0.
fn vecBaseIsFreshNew(insts: []const Inst, func_start: usize, before_idx: usize, base: u32, symbols: ?*const SymbolTable) bool {
    var cur = base;
    var depth: u32 = 0;
    while (depth < 16) : (depth += 1) {
        const def_idx = findDef(insts, func_start, before_idx, cur) orelse return false;
        const def = insts[def_idx];
        switch (def.kind) {
            .assign, .move_ => {
                cur = regOfSym(def.operands[1], symbols) orelse return false;
            },
            .call => {
                const body = callBodyText(def) orelse return false;
                // Callee text is like "@sa_vec_new()".
                return std.mem.indexOf(u8, body, "sa_vec_new") != null;
            },
            else => return false,
        }
    }
    return false;
}

/// True when there is no store to `base+offset` in insts[lo..hi).
fn noLenStoreBetween(insts: []const Inst, lo: usize, hi: usize, base: u32, offset: u64) bool {
    var i = lo;
    while (i < hi and i < insts.len) : (i += 1) {
        const st = storeOperands(insts[i]) orelse continue;
        if (st.base == base and st.offset == offset) return false;
    }
    return true;
}


fn sameValue(insts: []const Inst, func_start: usize, r1: u32, pos1: usize, r2: u32, pos2: usize, depth: u32, min_head: *usize) bool {
    if (depth > 16) return false;
    if (r1 == r2) {
        const lo = @min(pos1, pos2);
        const hi = @max(pos1, pos2);
        return versionAt(insts, lo, hi, r1) == 0;
    }
    const d1 = findDef(insts, func_start, pos1, r1) orelse return false;
    const d2 = findDef(insts, func_start, pos2, r2) orelse return false;
    if (d1 < min_head.*) min_head.* = d1;
    const x1 = insts[d1];
    const x2 = insts[d2];
    if (x1.kind != x2.kind) return false;
    switch (x1.kind) {
        .load => {
            if (!sameOperand(insts, func_start, x1.operands[2], d1, x2.operands[2], d2, depth + 1, min_head)) return false;
            const b1 = regOf(x1.operands[1]) orelse return false;
            const b2 = regOf(x2.operands[1]) orelse return false;
            return sameValue(insts, func_start, b1, d1, b2, d2, depth + 1, min_head);
        },
        .ptr_add => {
            return sameOperand(insts, func_start, x1.operands[1], d1, x2.operands[1], d2, depth + 1, min_head) and
                sameOperand(insts, func_start, x1.operands[2], d1, x2.operands[2], d2, depth + 1, min_head);
        },
        .op => {
            if (x1.op_kind != x2.op_kind) return false;
            const k = x1.op_kind orelse return false;
            if (k != .add and k != .mul) return false;
            // add/mul commute: try both operand orders.
            const fwd = sameOperand(insts, func_start, x1.operands[1], d1, x2.operands[1], d2, depth + 1, min_head) and
                sameOperand(insts, func_start, x1.operands[2], d1, x2.operands[2], d2, depth + 1, min_head);
            if (fwd) return true;
            return sameOperand(insts, func_start, x1.operands[1], d1, x2.operands[2], d2, depth + 1, min_head) and
                sameOperand(insts, func_start, x1.operands[2], d1, x2.operands[1], d2, depth + 1, min_head);
        },
        .borrow => {
            const a1 = regOf(x1.operands[1]) orelse return false;
            const a2 = regOf(x2.operands[1]) orelse return false;
            return sameValue(insts, func_start, a1, d1, a2, d2, depth + 1, min_head);
        },
        .assign => {
            return sameOperand(insts, func_start, x1.operands[1], d1, x2.operands[1], d2, depth + 1, min_head);
        },
        else => return false,
    }
}

// ---------------------------------------------------------------- dominating-check class (round 3)

/// One entry fact: a comparison on the OK-chain from the loop header to
/// the body entry (a bounds check the loop condition's own indexing
/// emits, or the real loop condition itself). `has_bound` is false when
/// neither side of the comparison is a load; such a fact can never
/// match a bounds check (whose bound is always a load).
const DomFact = struct {
    br_idx: usize,
    cmp_idx: usize,
    cmp_kind: OpKind,
    idx_reg: u32,
    bound_reg: u32,
    bound_base: u32,
    bound_offset: u64,
    bound_load_idx: usize,
    has_bound: bool,
};

/// Collect the entry facts by walking the OK-chain from the header
/// block to the real loop condition (the same walk as findLoopCondBr,
/// but keeping every `br` on the chain, including the final condition).
/// A fact whose comparison is not an unsigned comparison, or whose
/// condition has no defining op in its block, ends the walk: fewer
/// facts only lose proofs, never claim a false one.
fn collectEntryFacts(allocator: std.mem.Allocator, insts: []const Inst, header_idx: usize, body_end: usize) ![]DomFact {
    var facts = std.array_list.Managed(DomFact).init(allocator);
    var cur = header_idx;
    var steps: usize = 0;
    while (steps < 32) : (steps += 1) {
        const end = blockEnd(insts, cur);
        if (end == 0 or end > insts.len) break;
        const br_idx = end - 1;
        if (insts[br_idx].kind != .br) break;
        const cond_reg = regOf(insts[br_idx].operands[0]) orelse break;
        const cmp_idx = findDef(insts, cur, br_idx, cond_reg) orelse break;
        const cmp = insts[cmp_idx];
        if (cmp.kind == .op) {
            if (cmp.op_kind) |kind| {
                if (kind == .ult or kind == .ule or kind == .ugt or kind == .uge) {
                    if (regOf(cmp.operands[1])) |lhs| {
                        if (regOf(cmp.operands[2])) |rhs| {
                            var fact = DomFact{
                                .br_idx = br_idx,
                                .cmp_idx = cmp_idx,
                                .cmp_kind = kind,
                                .idx_reg = 0,
                                .bound_reg = 0,
                                .bound_base = 0,
                                .bound_offset = 0,
                                .bound_load_idx = 0,
                                .has_bound = false,
                            };
                            for ([_]struct { idx: u32, bnd: u32 }{
                                .{ .idx = lhs, .bnd = rhs },
                                .{ .idx = rhs, .bnd = lhs },
                            }) |c| {
                                const li = findDef(insts, cur, cmp_idx, c.bnd) orelse continue;
                                const ld = loadOperands(insts[li]) orelse continue;
                                fact.idx_reg = c.idx;
                                fact.bound_reg = c.bnd;
                                fact.bound_base = ld.base;
                                fact.bound_offset = ld.offset;
                                fact.bound_load_idx = li;
                                fact.has_bound = true;
                                break;
                            }
                            try facts.append(fact);
                        }
                    }
                }
            }
        }
        // Advance along the OK-chain; the real condition (whose false
        // target is not a lone panic) is the last fact.
        const false_label = labelOf(insts[br_idx].operands[3]) orelse break;
        const false_def = findLabelDef(insts, false_label) orelse break;
        if (lonePanicBlock(insts, false_def) == null) break;
        const true_label = labelOf(insts[br_idx].operands[1]) orelse break;
        const next = findLabelDef(insts, true_label) orelse break;
        if (next <= cur or next > body_end) break;
        cur = next;
    }
    return facts.toOwnedSlice();
}

/// A store's address: (base register, offset). `.store` and
/// `.atomic_store` share the layout (base, offset, value, type); the
/// offset may be an immediate or a decimal text offset.
fn storeOperands(inst: Inst) ?struct { base: u32, offset: u64 } {
    if (inst.kind != .store and inst.kind != .atomic_store) return null;
    const base = regOf(inst.operands[0]) orelse return null;
    const offset = switch (inst.operands[1]) {
        .imm_u64 => |v| v,
        .imm_i64 => |v| if (v >= 0) @as(u64, @intCast(v)) else return null,
        .imm_int => |v| if (v >= 0) @as(u64, @intCast(v)) else return null,
        .text => |t| std.fmt.parseInt(u64, t, 10) catch return null,
        else => return null,
    };
    return .{ .base = base, .offset = offset };
}

/// A load-like access (`.load`, `.take`, `.atomic_load`): (base, offset).
/// Used for the `take` check, which loadOperands cannot serve (it only
/// accepts `.load`).
fn loadLikeOperands(inst: Inst) ?struct { base: u32, offset: u64 } {
    if (inst.kind != .load and inst.kind != .take and inst.kind != .atomic_load) return null;
    const base = regOf(inst.operands[1]) orelse return null;
    const offset = switch (inst.operands[2]) {
        .imm_u64 => |v| v,
        .imm_i64 => |v| if (v >= 0) @as(u64, @intCast(v)) else return null,
        .imm_int => |v| if (v >= 0) @as(u64, @intCast(v)) else return null,
        else => return null,
    };
    return .{ .base = base, .offset = offset };
}

/// The constant displacement `d` such that `reg == base_reg + d`,
/// following a chain of `ptr_add` (constant offset), `assign`/`move_`
/// copies, and `op add` with a constant. Returns null when the value
/// is not derivable from `base_reg` by such a chain (a load result, a
/// call result, an unrelated leaf, or a chain too deep). `use_pos` is
/// the instruction index the register is used at (definitions are
/// searched in [func_start, use_pos)).
fn displacementFrom(insts: []const Inst, func_start: usize, use_pos: usize, reg: u32, base_reg: u32, depth: u32) ?i64 {
    if (depth > 16) return null;
    if (reg == base_reg) return 0;
    const def_idx = findDef(insts, func_start, use_pos, reg) orelse return null;
    const def = insts[def_idx];
    switch (def.kind) {
        .ptr_add => {
            const src = regOf(def.operands[1]) orelse return null;
            const k = constValue(insts, func_start, def_idx, def.operands[2]) orelse return null;
            const d = displacementFrom(insts, func_start, def_idx, src, base_reg, depth + 1) orelse return null;
            return std.math.add(i64, d, k) catch return null;
        },
        .assign, .move_ => {
            const src = regOf(def.operands[1]) orelse return null;
            return displacementFrom(insts, func_start, def_idx, src, base_reg, depth + 1);
        },
        .op => {
            if (def.op_kind != .add) return null;
            const lhs = def.operands[1];
            const rhs = def.operands[2];
            // One side must be a register derived from base_reg, the
            // other a constant.
            if (regOf(lhs)) |r| {
                if (constValue(insts, func_start, def_idx, rhs)) |k| {
                    const d = displacementFrom(insts, func_start, def_idx, r, base_reg, depth + 1) orelse return null;
                    return std.math.add(i64, d, k) catch return null;
                }
            }
            if (regOf(rhs)) |r| {
                if (constValue(insts, func_start, def_idx, lhs)) |k| {
                    const d = displacementFrom(insts, func_start, def_idx, r, base_reg, depth + 1) orelse return null;
                    return std.math.add(i64, d, k) catch return null;
                }
            }
            return null;
        },
        else => return null,
    }
}

/// Does the bound base escape the function: is it ever stored as a
/// value, or ever borrowed? If so, a load could return it (or a
/// pointer to it), and the relaxed scan's "a load-defined base is a
/// different pointer" reasoning fails. Scanned over the whole
/// function [func_start, func_end).
fn boundBaseEscapes(insts: []const Inst, func_start: usize, func_end: usize, bound_base: u32) bool {
    var i = func_start;
    while (i < func_end and i < insts.len) : (i += 1) {
        const inst = insts[i];
        if (inst.kind == .store or inst.kind == .atomic_store) {
            if (regOf(inst.operands[2])) |v| {
                if (v == bound_base) return true;
            }
        }
        if (inst.kind == .borrow) {
            if (regOf(inst.operands[1])) |src| {
                if (src == bound_base) return true;
            }
        }
    }
    return false;
}

/// Registers that may hold the bound base or a pointer derived from it:
/// the bound base itself, plus anything defined by `assign`/`move_`
/// (a copy), `ptr_add` (a derived pointer), or `borrow` (a pointer to
/// it) from a member, transitively. A call receiving any of these can
/// reach the bound location. Computed by fixpoint over the function.
fn derivedPointerSet(allocator: std.mem.Allocator, insts: []const Inst, func_start: usize, func_end: usize, bound_base: u32) ![]u32 {
    var set = std.array_list.Managed(u32).init(allocator);
    try set.append(bound_base);
    var changed = true;
    var rounds: usize = 0;
    while (changed and rounds < 64) : (rounds += 1) {
        changed = false;
        var i = func_start;
        while (i < func_end and i < insts.len) : (i += 1) {
            const inst = insts[i];
            const dst = definesReg(inst) orelse continue;
            if (inst.kind != .assign and inst.kind != .move_ and inst.kind != .ptr_add and inst.kind != .borrow) continue;
            const src = regOf(inst.operands[1]) orelse continue;
            var in_set = false;
            for (set.items) |m| {
                if (m == src) {
                    in_set = true;
                    break;
                }
            }
            if (!in_set) continue;
            var already = false;
            for (set.items) |m| {
                if (m == dst) {
                    already = true;
                    break;
                }
            }
            if (!already) {
                try set.append(dst);
                changed = true;
            }
        }
    }
    return set.toOwnedSlice();
}

/// The call body text (`@callee(args...)`) of a `.call` /
/// `.call_indirect`, from operands[1] (with a destination register)
/// or operands[0] (without one).
fn callBodyText(inst: Inst) ?[]const u8 {
    if (inst.kind != .call and inst.kind != .call_indirect) return null;
    const has_dest = inst.operands[0] == .reg;
    const body_op = if (has_dest) inst.operands[1] else inst.operands[0];
    return switch (body_op) {
        .text => |t| t,
        else => null,
    };
}

/// Does this call pass the bound base (or a pointer derived from it)?
/// Argument names are resolved through the symbol table to register
/// ids and compared against `derived` (see derivedPointerSet). An
/// argument name that looks like a register but does not resolve is
/// treated conservatively as a possible bound-base use (the table
/// holds every interned register name, so an unresolvable identifier
/// is a keyword or literal; `true`/`false`/`null` are excluded).
/// Returns true when the call must be treated as reaching the bound.
fn callPassesBoundPointer(body_text: []const u8, symbols: *const SymbolTable, derived: []const u32) bool {
    const open = std.mem.indexOfScalar(u8, body_text, '(') orelse return false;
    const close = std.mem.lastIndexOfScalar(u8, body_text, ')') orelse return false;
    if (close <= open) return false;
    const args_text = body_text[open + 1 .. close];
    var depth: usize = 0;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= args_text.len) : (i += 1) {
        const at_end = i == args_text.len;
        const c: u8 = if (at_end) ',' else args_text[i];
        if (c == '(' or c == '[' or c == '{') depth += 1;
        if (c == ')' or c == ']' or c == '}') depth = depth -| 1;
        if ((c == ',' and depth == 0) or at_end) {
            const arg = std.mem.trim(u8, args_text[start..i], " \t");
            if (arg.len > 0) {
                var j: usize = 0;
                while (j < arg.len and (arg[j] == '^' or arg[j] == '&' or arg[j] == '*' or arg[j] == '!')) j += 1;
                var k = j;
                while (k < arg.len and (std.ascii.isAlphanumeric(arg[k]) or arg[k] == '_')) k += 1;
                const name = arg[j..k];
                if (name.len > 0) {
                    if (symbols.findId(name)) |id| {
                        for (derived) |d| {
                            if (d == id) return true;
                        }
                    } else if ((std.ascii.isAlphabetic(name[0]) or name[0] == '_') and
                        !std.mem.eql(u8, name, "true") and !std.mem.eql(u8, name, "false") and !std.mem.eql(u8, name, "null"))
                    {
                        return true;
                    }
                }
            }
            start = i + 1;
        }
    }
    return false;
}

/// The relaxed mutation scan for the dominating class, over
/// [scan_lo, scan_hi). Returns null when the scan passes, or a reason
/// string when it rejects. Rules (see the header comment):
///   * store: allowed iff its effective address provably differs from
///     the bound location. A base derived from the bound base by a
///     displacement `d` addresses bound_base + (d + offset); it is the
///     bound location iff d + offset == bound_offset. A base not
///     derived from the bound base is a load result or an unrelated
///     register; the no-escape precondition means no load can return
///     the bound base, so it cannot touch the bound location.
///   * atomic_rmw / cmpxchg: rejected (their address cannot be ruled
///     out cheaply).
///   * call: allowed iff no argument resolves to the bound base or a
///     pointer derived from it. Without a symbol table the arguments
///     cannot be checked, so every call rejects (strict fallback).
///   * a definition of the bound base register rejects.
///   * a `take` of the bound location rejects.
/// The no-escape precondition (boundBaseEscapes) is checked first:
/// if the bound base is stored or borrowed anywhere in the function,
/// the relaxed scan does not apply at all.
fn mutationScanDom(
    allocator: std.mem.Allocator,
    insts: []const Inst,
    func_start: usize,
    func_end: usize,
    scan_lo: usize,
    scan_hi: usize,
    bound_base: u32,
    bound_offset: u64,
    symbols: ?*const SymbolTable,
) !?[]const u8 {
    if (boundBaseEscapes(insts, func_start, func_end, bound_base)) {
        return "bound base escapes the function (stored as a value or borrowed)";
    }
    const derived = try derivedPointerSet(allocator, insts, func_start, func_end, bound_base);
    defer allocator.free(derived);
    var s = scan_lo;
    while (s < scan_hi and s < insts.len) : (s += 1) {
        const inst = insts[s];
        const k = inst.kind;
        if (k == .store or k == .atomic_store) {
            const st = storeOperands(inst) orelse return "store with an unrecognized address form on the path from the fact to the check";
            if (displacementFrom(insts, func_start, s, st.base, bound_base, 0)) |d| {
                const eff: i128 = @as(i128, d) + @as(i128, @intCast(st.offset));
                if (eff == @as(i128, @intCast(bound_offset))) {
                    return "store writes the bound location on the path from the fact to the check";
                }
            }
            // Otherwise the store's address is a different pointer (a
            // load result or an unrelated register, or a different
            // offset of the same base): it cannot touch the bound.
            continue;
        }
        if (k == .atomic_rmw or k == .cmpxchg) {
            return "atomic read-modify-write on the path from the fact to the check";
        }
        if (isCall(k)) {
            const syms = symbols orelse return "call on the path from the fact to the check (no symbol table to check its arguments)";
            const body = callBodyText(inst) orelse return "call with an unrecognized body on the path from the fact to the check";
            if (callPassesBoundPointer(body, syms, derived)) {
                return "call receives the bound base (or a pointer derived from it) on the path from the fact to the check";
            }
            continue;
        }
        if (definesReg(inst)) |d| {
            if (d == bound_base) {
                return "bound base register redefined on the path from the fact to the check";
            }
        }
        if (k == .take) {
            if (loadLikeOperands(inst)) |ld| {
                if (ld.base == bound_base and ld.offset == bound_offset) {
                    return "bound location taken on the path from the fact to the check";
                }
            }
        }
    }
    return null;
}

// ---------------------------------------------------------------- round 4: nested-Vec facts (Rung 1)

/// Index of the start of the block containing `idx` (scan back to the
/// nearest label / function declaration, or 0).
fn blockStart(insts: []const Inst, idx: usize) usize {
    var s = idx;
    while (s > 0) {
        s -= 1;
        if (insts[s].kind == .label) return s;
        if (insts[s].kind == .func_decl) return s;
    }
    return 0;
}

/// Collect the defining chain of `reg` (used at `use_pos`): every
/// register the value is computed from, the leaf roots (registers with
/// no definition in [0, use)), and the defining instruction indices
/// (the chain's own definitions). Sets `pure.*` to false when any
/// definition's kind is outside the pure set (borrow / load / ptr_add
/// / assign / op add-mul), or the chain is deeper than 16. A leaf
/// register yields pure == true with itself as the only root. The
/// lists are appended to (with dedupe), so the fact-side and
/// check-side chains can share them.
fn collectBoundChain(
    insts: []const Inst,
    reg: u32,
    use_pos: usize,
    regs: *std.array_list.Managed(u32),
    roots: *std.array_list.Managed(u32),
    defs: *std.array_list.Managed(usize),
    pure: *bool,
) !void {
    try collectChainReg(insts, reg, use_pos, regs, roots, defs, pure, 0);
}

fn collectChainReg(
    insts: []const Inst,
    reg: u32,
    use_pos: usize,
    regs: *std.array_list.Managed(u32),
    roots: *std.array_list.Managed(u32),
    defs: *std.array_list.Managed(usize),
    pure: *bool,
    depth: u32,
) !void {
    if (depth > 16) {
        pure.* = false;
        return;
    }
    var seen = false;
    for (regs.items) |r| {
        if (r == reg) {
            seen = true;
            break;
        }
    }
    if (!seen) try regs.append(reg);
    const def_idx = findDef(insts, 0, use_pos, reg) orelse {
        var rseen = false;
        for (roots.items) |r| {
            if (r == reg) {
                rseen = true;
                break;
            }
        }
        if (!rseen) try roots.append(reg);
        return;
    };
    var dseen = false;
    for (defs.items) |d| {
        if (d == def_idx) {
            dseen = true;
            break;
        }
    }
    if (dseen) return;
    try defs.append(def_idx);
    const def = insts[def_idx];
    switch (def.kind) {
        .borrow, .load, .ptr_add, .assign => {},
        .op => {
            const k = def.op_kind orelse {
                pure.* = false;
                return;
            };
            if (k != .add and k != .mul) {
                pure.* = false;
                return;
            }
        },
        else => {
            pure.* = false;
            return;
        },
    }
    for (def.operands[1..]) |op| {
        if (regOf(op)) |r| {
            try collectChainReg(insts, r, def_idx, regs, roots, defs, pure, depth + 1);
        }
    }
}

/// The Rung-1 chain mutation scan for the dominating class, over
/// [scan_lo, scan_hi). Returns null when the scan passes, or a reason
/// string when it rejects. Rules:
///   * any store / atomic_store / atomic_rmw / cmpxchg rejects;
///   * any call / call_indirect rejects;
///   * any `take` rejects;
///   * a definition of a chain register rejects, unless it is the
///     chain's own defining instruction (recorded in
///     `chain_def_idxs`);
///   * every chain root (and the two bound bases, which are borrow
///     locals) must not escape the function (never stored as a value,
///     never borrowed), checked over the whole function first.
/// A `.move_` (`^x`) is an ownership annotation with no runtime effect
/// (the interpreter leaves the register's value untouched), so it never
/// counts as a redefinition. The scan is sound because with no write
/// and no call in the interval, no chain link's memory can change, and
/// with no chain-register redefinition (and the leaf-version checks in
/// sameValue / D2 / D5), no chain link's register value can change.
fn mutationScanDomChain(
    insts: []const Inst,
    func_start: usize,
    func_end: usize,
    scan_lo: usize,
    scan_hi: usize,
    chain_roots: []const u32,
    chain_regs: []const u32,
    chain_def_idxs: []const usize,
    escape_bases: []const u32,
) ?[]const u8 {
    for (escape_bases) |b| {
        if (boundBaseEscapes(insts, func_start, func_end, b)) {
            return "bound base escapes the function (stored as a value or borrowed)";
        }
    }
    for (chain_roots) |r| {
        if (boundBaseEscapes(insts, func_start, func_end, r)) {
            return "chain root register escapes the function (stored as a value or borrowed)";
        }
    }
    var s = scan_lo;
    while (s < scan_hi and s < insts.len) : (s += 1) {
        const inst = insts[s];
        const k = inst.kind;
        if (isMemoryWrite(k)) {
            return "store or atomic write on the path from the fact to the check";
        }
        if (isCall(k)) {
            return "call on the path from the fact to the check";
        }
        if (k == .take) {
            return "take on the path from the fact to the check";
        }
        // `.move_` (`^x`) is an ownership annotation: the interpreter
        // leaves the register's value untouched, so it is not a
        // redefinition.
        if (k == .move_) continue;
        if (definesReg(inst)) |d| {
            for (chain_regs) |r| {
                if (d != r) continue;
                var allowed = false;
                for (chain_def_idxs) |di| {
                    if (di == s) {
                        allowed = true;
                        break;
                    }
                }
                if (!allowed) {
                    return "chain register redefined on the path from the fact to the check";
                }
                break;
            }
        }
    }
    return null;
}

/// Collect dominating facts from the loop body: walk the
/// single-predecessor chain backward from the check's block, taking
/// the comparison of each predecessor block reached on its true edge.
/// The walk stops at the loop header (header facts already come from
/// collectEntryFacts), at a block with != 1 predecessor, at a non-`br`
/// predecessor (a `jmp` carries no comparison), or after 64 steps /
/// 16 facts. Any stop only loses facts, never claims a false one.
/// Only true-edge facts are taken: a false-edge comparison proves the
/// negated inequality, which Rung 1 does not use. Fact extraction
/// mirrors collectEntryFacts (unsigned comparison, bound side must be
/// a load in the same block).
fn collectBodyFacts(allocator: std.mem.Allocator, insts: []const Inst, header_idx: usize, br_idx: usize) ![]DomFact {
    var facts = std.array_list.Managed(DomFact).init(allocator);
    var cur_start = blockStart(insts, br_idx);
    if (insts[cur_start].kind != .label) return facts.toOwnedSlice();
    var cur_label = labelOf(insts[cur_start].operands[1]) orelse return facts.toOwnedSlice();
    var steps: usize = 0;
    while (steps < 64) : (steps += 1) {
        // Find the (unique) predecessor terminator targeting cur_label.
        var pred_idx: ?usize = null;
        var pred_is_br = false;
        var pred_count: usize = 0;
        for (insts, 0..) |inst, i| {
            if (inst.kind == .br) {
                const t = labelOf(inst.operands[1]) orelse continue;
                const f = labelOf(inst.operands[3]) orelse continue;
                if (t == cur_label or f == cur_label) {
                    pred_count += 1;
                    pred_idx = i;
                    pred_is_br = true;
                }
            } else if (inst.kind == .jmp) {
                const t = labelOf(inst.operands[1]) orelse continue;
                if (t == cur_label) {
                    pred_count += 1;
                    if (pred_idx == null) {
                        pred_idx = i;
                        pred_is_br = false;
                    }
                }
            }
        }
        if (pred_count != 1) break;
        const pbr = pred_idx.?;
        if (!pred_is_br) break;
        const p_start = blockStart(insts, pbr);
        if (p_start >= cur_start) break; // no backward progress
        if (p_start <= header_idx) break; // reached the header (or before)
        const true_label = labelOf(insts[pbr].operands[1]) orelse break;
        if (true_label == cur_label) {
            const cond_reg = regOf(insts[pbr].operands[0]) orelse {
                cur_label = labelOf(insts[p_start].operands[1]) orelse break;
                cur_start = p_start;
                continue;
            };
            if (findDef(insts, p_start, pbr, cond_reg)) |cmp_idx| {
                const cmp = insts[cmp_idx];
                if (cmp.kind == .op) {
                    if (cmp.op_kind) |kind| {
                        if (kind == .ult or kind == .ule or kind == .ugt or kind == .uge) {
                            if (regOf(cmp.operands[1])) |lhs| {
                                if (regOf(cmp.operands[2])) |rhs| {
                                    var fact = DomFact{
                                        .br_idx = pbr,
                                        .cmp_idx = cmp_idx,
                                        .cmp_kind = kind,
                                        .idx_reg = 0,
                                        .bound_reg = 0,
                                        .bound_base = 0,
                                        .bound_offset = 0,
                                        .bound_load_idx = 0,
                                        .has_bound = false,
                                    };
                                    for ([_]struct { idx: u32, bnd: u32 }{
                                        .{ .idx = lhs, .bnd = rhs },
                                        .{ .idx = rhs, .bnd = lhs },
                                    }) |c| {
                                        const li = findDef(insts, p_start, cmp_idx, c.bnd) orelse continue;
                                        const ld = loadOperands(insts[li]) orelse continue;
                                        fact.idx_reg = c.idx;
                                        fact.bound_reg = c.bnd;
                                        fact.bound_base = ld.base;
                                        fact.bound_offset = ld.offset;
                                        fact.bound_load_idx = li;
                                        fact.has_bound = true;
                                        break;
                                    }
                                    try facts.append(fact);
                                }
                            }
                        }
                    }
                }
            }
        }
        cur_label = labelOf(insts[p_start].operands[1]) orelse break;
        cur_start = p_start;
        if (facts.items.len >= 16) break;
    }
    return facts.toOwnedSlice();
}

// ---------------------------------------------------------------- analysis

const LoopHead = struct {
    header_label_idx: usize,
    header_end: usize,
    br_idx: usize,
    cond_reg: u32,
    cmp_idx: usize,
    cmp_kind: OpKind,
    iv_reg: u32,
    bound_reg: u32,
    bound_base: u32,
    bound_offset: u64,
    bound_load_idx: usize,
    body_end: usize,
};

/// Analyze one function's instructions (a slice of the flat array).
/// `base` is the absolute index of insts[0] in the flat array (for
/// reporting absolute br indices). `func_name` is used in reports.
/// The caller provides an arena allocator; all obligations and
/// certificates are allocated from it.
/// `symbols` is the module symbol table (for resolving call argument
/// names in the dominating class's relaxed mutation scan); null means
/// no table is available, in which case every call rejects there.
/// The no-table wrapper keeps the unit tests (which build instructions
/// by hand, with no symbol table) working unchanged.
pub fn analyzeFunction(
    allocator: std.mem.Allocator,
    insts: []const Inst,
    base: usize,
    func_name: []const u8,
) !AnalyzeResult {
    return analyzeFunctionWithSymbols(allocator, insts, base, func_name, null);
}

pub fn analyzeFunctionWithSymbols(
    allocator: std.mem.Allocator,
    insts: []const Inst,
    base: usize,
    func_name: []const u8,
    symbols: ?*const SymbolTable,
) !AnalyzeResult {
    var stats = ProofStats{ .functions_scanned = 1 };
    var obligations = std.array_list.Managed(Obligation).init(allocator);

    // --- find loops: backward jmps to a header whose block ends in a br.
    var headers = std.array_list.Managed(u32).init(allocator);
    defer headers.deinit();
    var body_ends = std.array_list.Managed(usize).init(allocator);
    defer body_ends.deinit();
    for (insts, 0..) |inst, i| {
        if (inst.kind != .jmp) continue;
        const target = labelOf(inst.operands[1]) orelse continue;
        const h = findLabelDef(insts, target) orelse continue;
        if (h >= i) continue; // forward jump, not a back edge
        // Dedupe by header label; keep the latest back edge as body end.
        var found: ?usize = null;
        for (headers.items, 0..) |hh, k| {
            if (hh == target) {
                found = k;
                break;
            }
        }
        if (found) |k| {
            if (i > body_ends.items[k]) body_ends.items[k] = i;
        } else {
            try headers.append(target);
            try body_ends.append(i);
        }
    }

    for (headers.items, body_ends.items) |target, body_end| {
        const header_idx = findLabelDef(insts, target) orelse continue;
        const head = parseLoopHead(insts, header_idx, body_end) orelse continue;
        stats.loops_found += 1;
        // Entry facts for the dominating class: every comparison on the
        // OK-chain from the header to the body entry.
        const entry_facts = try collectEntryFacts(allocator, insts, header_idx, body_end);
        defer allocator.free(entry_facts);

        // --- find checks in the body range [header_idx, body_end].
        var i = header_idx;
        while (i <= body_end and i < insts.len) : (i += 1) {
            const inst = insts[i];
            if (inst.kind != .br) continue;
            const cond_reg = regOf(inst.operands[0]) orelse continue;
            const ok_label = labelOf(inst.operands[1]) orelse continue;
            const oob_label = labelOf(inst.operands[3]) orelse continue;
            const oob_def = findLabelDef(insts, oob_label) orelse continue;
            _ = lonePanicBlock(insts, oob_def) orelse continue;
            // A bounds-check-shaped site.
            stats.checks_found += 1;
            const obligation = try analyzeCheck(
                allocator,
                insts,
                base,
                func_name,
                &head,
                entry_facts,
                symbols,
                i,
                cond_reg,
                ok_label,
                oob_label,
                header_idx,
            );
            if (obligation.status == .proven) stats.proven += 1;
            if (obligation.status == .unproven) stats.unproven += 1;
            if (obligation.status == .not_target_class) stats.not_target_class += 1;
            if (obligation.status != .not_target_class) stats.target_class += 1;
            try obligations.append(obligation);
        }
    }

    return .{ .obligations = try obligations.toOwnedSlice(), .stats = stats };
}

/// Parse a loop header: the header block's OK-chain must reach a `br`
/// whose condition is defined by an unsigned comparison of an
/// induction-variable register against a register loaded from
/// (base, offset). The header block itself may end in a bounds-check
/// `br` (the loop condition's own Vec indexing emits its checks
/// first); `findLoopCondBr` follows the OK-chain past those to the
/// real condition. Returns null when the shape does not match.
fn parseLoopHead(insts: []const Inst, header_idx: usize, body_end: usize) ?LoopHead {
    const cond = findLoopCondBr(insts, header_idx, body_end) orelse return null;
    const br_idx = cond.br_idx;
    const cond_reg = regOf(insts[br_idx].operands[0]) orelse return null;
    const cmp_idx = findDef(insts, header_idx, br_idx, cond_reg) orelse return null;
    const cmp = insts[cmp_idx];
    if (cmp.kind != .op) return null;
    const cmp_kind = cmp.op_kind orelse return null;
    if (cmp_kind != .ult and cmp_kind != .ule and cmp_kind != .ugt and cmp_kind != .uge) return null;
    const lhs = regOf(cmp.operands[1]) orelse return null;
    const rhs = regOf(cmp.operands[2]) orelse return null;
    // One side is the IV, the other is the bound register (a load).
    // Try both assignments; the bound side must be a load.
    const candidates = [_]struct { iv: u32, bound: u32 }{
        .{ .iv = lhs, .bound = rhs },
        .{ .iv = rhs, .bound = lhs },
    };
    for (candidates) |c| {
        const load_idx = findDef(insts, header_idx, cmp_idx, c.bound) orelse continue;
        const load = loadOperands(insts[load_idx]) orelse continue;
        return .{
            .header_label_idx = header_idx,
            .header_end = blockEnd(insts, cond.block_start),
            .br_idx = br_idx,
            .cond_reg = cond_reg,
            .cmp_idx = cmp_idx,
            .cmp_kind = cmp_kind,
            .iv_reg = c.iv,
            .bound_reg = c.bound,
            .bound_base = load.base,
            .bound_offset = load.offset,
            .bound_load_idx = load_idx,
            .body_end = body_end,
        };
    }
    return null;
}

/// Walk the OK-chain from the header block to the real loop-condition
/// `br`. The header block may end in a bounds-check `br` when the loop
/// condition itself indexes a Vec (midx_eq_pos: the condition `i <
/// len(s[e][a])` is preceded by `e < len(s)` and `a < len(s[e])`
/// checks, each ending its block with a `br` to a lone-panic OOB
/// block). A bounds-check `br` is recognized exactly as the check
/// scanner recognizes one: its false target holds exactly one `panic`.
/// Following each such check's OK (true) target reaches the block
/// whose last `br` is the loop condition (true -> body, false ->
/// exit). Returns the condition block's start and `br` index, or null
/// when the chain leaves the loop, ends without a `br`, or runs too
/// long. The safe direction is null: the loop is skipped, no proof
/// is claimed.
fn findLoopCondBr(insts: []const Inst, header_idx: usize, body_end: usize) ?struct { block_start: usize, br_idx: usize } {
    var cur = header_idx;
    var steps: usize = 0;
    while (steps < 32) : (steps += 1) {
        const end = blockEnd(insts, cur);
        if (end == 0 or end > insts.len) return null;
        const br_idx = end - 1;
        if (insts[br_idx].kind != .br) return null;
        const false_label = labelOf(insts[br_idx].operands[3]) orelse return null;
        const false_def = findLabelDef(insts, false_label) orelse return null;
        if (lonePanicBlock(insts, false_def) == null) {
            return .{ .block_start = cur, .br_idx = br_idx };
        }
        const true_label = labelOf(insts[br_idx].operands[1]) orelse return null;
        const next = findLabelDef(insts, true_label) orelse return null;
        if (next <= cur or next > body_end) return null;
        cur = next;
    }
    return null;
}

/// Analyze one bounds-check-shaped `br` against a loop head.
fn analyzeCheck(
    allocator: std.mem.Allocator,
    insts: []const Inst,
    base: usize,
    func_name: []const u8,
    head: *const LoopHead,
    entry_facts: []const DomFact,
    symbols: ?*const SymbolTable,
    br_idx: usize,
    cond_reg: u32,
    ok_label: u32,
    oob_label: u32,
    func_start: usize,
) !Obligation {
    const make_ob = struct {
        fn make(
            status: CheckStatus,
            reason: []const u8,
            head_fact: linear.Ineq,
            goal: linear.Ineq,
            cert: ?linear.Certificate,
            br_rel: usize,
            abs_base: usize,
            ok: u32,
            oob: u32,
            fname: []const u8,
            insts_ref: []const Inst,
        ) Obligation {
            const inst = insts_ref[br_rel];
            var ob = Obligation{
                .br_idx = abs_base + br_rel,
                .ok_label = ok,
                .oob_label = oob,
                .func_name = fname,
                .source_line = inst.source_line,
                .upstream_file = null,
                .upstream_line = null,
                .upstream_col = null,
                .head_fact = head_fact,
                .goal = goal,
                .status = status,
                .reason = reason,
                .cert = cert,
            };
            if (inst.upstream_loc) |loc| {
                ob.upstream_file = loc.file;
                ob.upstream_line = loc.line;
                ob.upstream_col = loc.col;
            }
            return ob;
        }
    }.make;

    const zero = linear.Ineq{ .nvars = 2 };
    // Find the comparison defining the check condition (search backward
    // within the enclosing block).
    const block_start = blk: {
        var s = br_idx;
        while (s > 0) {
            s -= 1;
            if (insts[s].kind == .label) break :blk s;
            if (insts[s].kind == .func_decl) break :blk s;
        }
        break :blk 0;
    };
    const cmp_idx = findDef(insts, block_start, br_idx, cond_reg) orelse {
        return make_ob(.not_target_class, "check condition has no defining op in its block", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    };
    const cmp = insts[cmp_idx];
    if (cmp.kind != .op) {
        return make_ob(.not_target_class, "check condition is not defined by an op", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    }
    const lhs = regOf(cmp.operands[1]) orelse {
        return make_ob(.not_target_class, "check comparison lhs is not a register", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    };
    const rhs = regOf(cmp.operands[2]) orelse {
        return make_ob(.not_target_class, "check comparison rhs is not a register", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    };
    // The bound side must be a load in the same block.
    var bound_base: u32 = 0;
    var bound_offset: u64 = 0;
    var bound_load_idx: usize = 0;
    var idx_reg: u32 = 0;
    var found_bound = false;
    for ([_]struct { idx: u32, bnd: u32 }{ .{ .idx = lhs, .bnd = rhs }, .{ .idx = rhs, .bnd = lhs } }) |c| {
        const li = findDef(insts, block_start, cmp_idx, c.bnd) orelse continue;
        const ld = loadOperands(insts[li]) orelse continue;
        bound_base = ld.base;
        bound_offset = ld.offset;
        bound_load_idx = li;
        idx_reg = c.idx;
        found_bound = true;
        break;
    }
    if (!found_bound) {
        return make_ob(.not_target_class, "check bound is not a load in its block", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    }

    // Normalize head and check comparisons to (iv, bound) inequalities.
    const head_fact = normalizeCmp(head.cmp_kind, regOf(insts[head.cmp_idx].operands[1]).?, regOf(insts[head.cmp_idx].operands[2]).?, head.iv_reg, head.bound_reg) orelse {
        return make_ob(.not_target_class, "head comparison is not an unsigned iv-vs-bound comparison", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    };
    const cmp_kind2 = cmp.op_kind orelse {
        return make_ob(.not_target_class, "check comparison has no op kind", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    };
    const goal = normalizeCmp(cmp_kind2, lhs, rhs, idx_reg, if (idx_reg == lhs) rhs else lhs) orelse {
        return make_ob(.not_target_class, "check comparison is not an unsigned comparison", zero, zero, null, br_idx, base, ok_label, oob_label, func_name, insts);
    };

    // --- IV class attempt. Each gate failure is a classification, not
    // a failure: it records the reason and falls through to the
    // dominating class. A prover failure likewise falls through (a
    // different entry fact may still prove the goal).
    var iv_reason: []const u8 = "";
    var iv_unproven = false;
    iv_attempt: {
        // Target-class gates (each refusal is a classification).
        if (idx_reg != head.iv_reg) {
            iv_reason = "check index is not the loop induction variable";
            break :iv_attempt;
        }
        if (versionAt(insts, func_start, head.cmp_idx, head.iv_reg) != versionAt(insts, func_start, cmp_idx, idx_reg)) {
            iv_reason = "induction variable redefined between head and check";
            break :iv_attempt;
        }
        if (bound_offset != head.bound_offset) {
            iv_reason = "check bound loads a different offset than the head bound";
            break :iv_attempt;
        }
        // The bound base is usually a fresh register per load: the plugin
        // recomputes the base address (e.g. s[e][a]) for every access. The
        // bases are the same location when their defining chains compute
        // the same value; the head chain's earliest instruction extends
        // the no-store scan below. When the registers are already the
        // same, the chain starts at the head bound load (as before).
        var head_chain_start = head.bound_load_idx;
        if (bound_base != head.bound_base) {
            if (!sameValue(insts, func_start, head.bound_base, head.bound_load_idx, bound_base, bound_load_idx, 0, &head_chain_start)) {
                // Cross-Vec fallback (vectorize fix): the bases are
                // different Vecs, but the LOADED lengths may still be
                // equal (both built by the same loop to the same count).
                // If proven, the check bound is equivalent to the head
                // bound and the Farkas proof below goes through with the
                // head fact. Otherwise this stays a classification.
                if (!vecLengthsEqual(insts, func_start, bound_base, head.bound_base, bound_offset, bound_load_idx, head.bound_load_idx, symbols)) {
                    iv_reason = "check bound base holds a different value than the head bound base";
                    break :iv_attempt;
                }
                // Lengths proven equal: the check bound load reads the
                // same value as the head bound load, so the head chain
                // starts at the head bound load (as in the same-base case).
            }
        }
        if (versionAt(insts, func_start, head.bound_load_idx, head.bound_base) != versionAt(insts, func_start, bound_load_idx, bound_base)) {
            iv_reason = "bound base register redefined between head and check";
            break :iv_attempt;
        }
        if (findIVIncrement(insts, head.header_label_idx, head.body_end, head.iv_reg) == null) {
            iv_reason = "no positive-constant increment of the induction variable in the loop body";
            break :iv_attempt;
        }
        // Strict mutation scan on [head base chain start, check bound load].
        // The head chain's loads must read the same memory the check chain's
        // loads read; with no store/call anywhere between the two chains,
        // and no leaf redefinition (checked in sameValue), the recomputed
        // base holds the same value. The base-redefinition and take checks
        // apply only from the head bound load onward; the head base chain
        // itself defines the base before that point.
        var scan_failed: ?[]const u8 = null;
        var s = head_chain_start;
        while (s < bound_load_idx and s < insts.len) : (s += 1) {
            const k = insts[s].kind;
            if (isMemoryWrite(k) or isCall(k)) {
                scan_failed = "store or call on the path from head load to check load";
                break;
            }
            if (s >= head.bound_load_idx) {
                if (definesReg(insts[s])) |d| {
                    if (d == head.bound_base) {
                        scan_failed = "bound base register redefined on the path from head load to check load";
                        break;
                    }
                }
                if (k == .take) {
                    if (loadOperands(insts[s])) |ld| {
                        if (ld.base == head.bound_base and ld.offset == head.bound_offset) {
                            scan_failed = "bound location taken on the path from head load to check load";
                            break;
                        }
                    }
                }
            }
        }
        if (scan_failed) |r| {
            iv_reason = r;
            break :iv_attempt;
        }

        // In the target class: prove the goal from the head fact.
        const facts = [_]linear.Ineq{head_fact};
        const cert = (try fm.prove(allocator, &facts, goal)) orelse {
            iv_unproven = true;
            iv_reason = "prover could not prove the goal from the head fact";
            break :iv_attempt;
        };
        if (!linear.checkCertificate(&facts, goal, cert)) {
            allocator.free(cert.weights);
            iv_unproven = true;
            iv_reason = "prover certificate failed the trusted checker (prover bug)";
            break :iv_attempt;
        }
        return make_ob(.proven, "proved from the head condition and verified by the Farkas checker", head_fact, goal, cert, br_idx, base, ok_label, oob_label, func_name, insts);
    }

    // --- Dominating-check class attempt (round 3). Each entry fact is
    // tried in OK-chain order; the first that proves the goal wins. A
    // fact is skipped when it is the check itself (a check cannot prove
    // itself), when it has no load bound, or when any gate fails.
    // Round 4 also tries the body facts: comparisons on the
    // single-predecessor chain dominating this check.
    var dom_unproven = false;
    var dom_reason: []const u8 = "";
    const body_facts = try collectBodyFacts(allocator, insts, func_start, br_idx);
    defer allocator.free(body_facts);
    var all_facts = std.array_list.Managed(DomFact).init(allocator);
    defer all_facts.deinit();
    try all_facts.appendSlice(entry_facts);
    try all_facts.appendSlice(body_facts);
    for (all_facts.items) |fact| {
        if (fact.cmp_idx == cmp_idx) continue;
        if (!fact.has_bound) continue;
        const fact_ineq = normalizeCmp(fact.cmp_kind, regOf(insts[fact.cmp_idx].operands[1]).?, regOf(insts[fact.cmp_idx].operands[2]).?, fact.idx_reg, fact.bound_reg) orelse continue;
        // Gate D1: the index matches (same register, or the same value
        // through a pure defining chain).
        if (idx_reg != fact.idx_reg) {
            var idx_chain_start: usize = fact.bound_load_idx;
            if (!sameValue(insts, func_start, fact.idx_reg, fact.cmp_idx, idx_reg, cmp_idx, 0, &idx_chain_start)) continue;
        }
        // Gate D2: the index is not redefined between fact and check.
        if (versionAt(insts, func_start, fact.cmp_idx, fact.idx_reg) != versionAt(insts, func_start, cmp_idx, idx_reg)) continue;
        // Gate D3: the bound offset matches.
        if (bound_offset != fact.bound_offset) continue;
        // Gate D4: the bound base holds the same value. When the
        // registers differ, sameValue also yields the fact chain's
        // earliest instruction, which extends the scan below. (With a
        // leaf fact base, sameValue only passes for the same register.)
        var fact_chain_start = fact.bound_load_idx;
        if (bound_base != fact.bound_base) {
            if (!sameValue(insts, func_start, fact.bound_base, fact.bound_load_idx, bound_base, bound_load_idx, 0, &fact_chain_start)) continue;
        }
        // Gate D5: the bound base is not redefined between fact and check.
        if (versionAt(insts, func_start, fact.bound_load_idx, fact.bound_base) != versionAt(insts, func_start, bound_load_idx, bound_base)) continue;
        // Gate D6' (round 4): the fact's bound base is a leaf register
        // (a function parameter), or its defining chain is pure
        // (borrow/load/ptr_add/assign/add-mul only, rooted at leaf
        // registers). A base whose chain contains a call result (or any
        // other kind) cannot be reasoned about, so such facts stay out
        // of scope. The pure chain's registers, roots, and defining
        // instructions are collected for the D7 scan below.
        const base_is_leaf = findDef(insts, 0, fact.bound_load_idx, fact.bound_base) == null;
        var chain_regs = std.array_list.Managed(u32).init(allocator);
        defer chain_regs.deinit();
        var chain_roots = std.array_list.Managed(u32).init(allocator);
        defer chain_roots.deinit();
        var chain_defs = std.array_list.Managed(usize).init(allocator);
        defer chain_defs.deinit();
        if (!base_is_leaf) {
            var chain_pure = true;
            try collectBoundChain(insts, fact.bound_base, fact.bound_load_idx, &chain_regs, &chain_roots, &chain_defs, &chain_pure);
            if (!chain_pure) continue;
            // The check side's chain must be pure too (sameValue already
            // showed the two chains compute the same value; an impure
            // check-side chain cannot be scanned).
            var check_pure = true;
            try collectBoundChain(insts, bound_base, bound_load_idx, &chain_regs, &chain_roots, &chain_defs, &check_pure);
            if (!check_pure) continue;
        }
        // Gate D7: the relaxed mutation scan on [fact chain start,
        // check bound load). Leaf bases use the round-3 scan (stores
        // and calls are allowed when they provably miss the bound);
        // load-derived bases use the round-4 Rung-1 chain scan (the
        // interval must contain no store, atomic, call, or take, and
        // no chain register may be redefined there).
        const scan_reason = if (base_is_leaf)
            try mutationScanDom(allocator, insts, 0, insts.len, fact_chain_start, bound_load_idx, fact.bound_base, fact.bound_offset, symbols)
        else
            mutationScanDomChain(insts, 0, insts.len, fact_chain_start, bound_load_idx, chain_roots.items, chain_regs.items, chain_defs.items, &.{ fact.bound_base, bound_base });
        if (scan_reason) |r| {
            dom_reason = r;
            continue;
        }
        // Prove the goal from this entry fact.
        const facts = [_]linear.Ineq{fact_ineq};
        const cert = (try fm.prove(allocator, &facts, goal)) orelse {
            dom_unproven = true;
            dom_reason = "prover could not prove the goal from the dominating fact";
            continue;
        };
        if (!linear.checkCertificate(&facts, goal, cert)) {
            allocator.free(cert.weights);
            dom_unproven = true;
            dom_reason = "prover certificate failed the trusted checker (prover bug)";
            continue;
        }
        return make_ob(.proven, "proved from a dominating loop-entry check and verified by the Farkas checker", fact_ineq, goal, cert, br_idx, base, ok_label, oob_label, func_name, insts);
    }

    // --- Final status. A check whose gates passed in either class but
    // whose goal the prover could not prove is unproven; otherwise it
    // is not in either target class, keeping the IV gate's reason so
    // existing reports keep their wording.
    if (iv_unproven) {
        return make_ob(.unproven, iv_reason, head_fact, goal, null, br_idx, base, ok_label, oob_label, func_name, insts);
    }
    if (dom_unproven) {
        return make_ob(.unproven, dom_reason, head_fact, goal, null, br_idx, base, ok_label, oob_label, func_name, insts);
    }
    if (iv_reason.len == 0) iv_reason = "no dominating entry fact matches this check";
    return make_ob(.not_target_class, iv_reason, head_fact, goal, null, br_idx, base, ok_label, oob_label, func_name, insts);
}

// ---------------------------------------------------------------- tests
//
// The synthetic function below mirrors the real .sa the plugin emits for
// a Vec while loop (see /tmp/loop-probe/vec_loop.sa, @sla__vec_loop_sum):
// a header that loads v+Vec_len and branches on `ult i, len`, a body
// whose first check reloads v+Vec_len and branches to a lone-panic OOB
// block, and an increment `i = add (i + 1), 0` at the body end.
// Symbol ids are arbitrary but distinct: registers 1..19, labels 100...

const R_V: u32 = 1;
const R_I: u32 = 2;
const R_TOTAL: u32 = 3;
const R_LEN_H: u32 = 10;
const R_COND_H: u32 = 11;
const R_LEN_C: u32 = 12;
const R_COND_C: u32 = 13;
const R_PTR: u32 = 14;
const R_MUL: u32 = 15;
const R_ADDR: u32 = 16;
const R_ELEM: u32 = 17;
const R_SUM: u32 = 18;
const R_ONE: u32 = 19;
const R_INC: u32 = 20;

const L_ENTRY: u32 = 100;
const L_HEAD: u32 = 101;
const L_BODY: u32 = 102;
const L_FALSE: u32 = 103;
const L_EXIT: u32 = 104;
const L_OK: u32 = 105;
const L_OOB: u32 = 106;
const L_CALL: u32 = 107;

fn mk(kind: InstKind, line: u32) Inst {
    return common_instruction.makeInstruction(kind, line, line, null, "");
}

fn mkOp(dst: u32, op_kind: OpKind, lhs: Operand, rhs: Operand, line: u32) Inst {
    var inst = mk(.op, line);
    inst.op_kind = op_kind;
    inst.operands[0] = .{ .reg = dst };
    inst.operands[1] = lhs;
    inst.operands[2] = rhs;
    return inst;
}

fn mkLoad(dst: u32, base: u32, offset: u64, line: u32) Inst {
    var inst = mk(.load, line);
    inst.operands[0] = .{ .reg = dst };
    inst.operands[1] = .{ .reg = base };
    inst.operands[2] = .{ .imm_u64 = offset };
    inst.operands[3] = .{ .ty = 0 };
    return inst;
}

fn mkLabel(label: u32, line: u32) Inst {
    var inst = mk(.label, line);
    inst.operands[0] = .{ .symbol = label };
    inst.operands[1] = .{ .label = label };
    return inst;
}

fn mkBr(cond: u32, true_label: u32, false_label: u32, line: u32) Inst {
    var inst = mk(.br, line);
    inst.operands[0] = .{ .reg = cond };
    inst.operands[1] = .{ .label = true_label };
    inst.operands[2] = .{ .label = true_label };
    inst.operands[3] = .{ .label = false_label };
    return inst;
}

fn mkJmp(target: u32, line: u32) Inst {
    var inst = mk(.jmp, line);
    inst.operands[0] = .{ .symbol = target };
    inst.operands[1] = .{ .label = target };
    return inst;
}

fn mkRelease(reg: u32, line: u32) Inst {
    var inst = mk(.release, line);
    inst.operands[0] = .{ .reg = reg };
    return inst;
}

/// The canonical Vec while loop, as a flat instruction list. Variants
/// are selected by flags for the negative tests.
fn buildVecLoop(
    allocator: std.mem.Allocator,
    head_ule: bool,
    store_between: bool,
    wrong_bound_offset: bool,
    redefine_iv_between: bool,
) ![]Inst {
    var list = std.array_list.Managed(Inst).init(allocator);
    const off: u64 = if (wrong_bound_offset) 16 else 8;
    var line: u32 = 1;
    // func_decl + entry
    try list.append(mk(.func_decl, line));
    line += 1;
    try list.append(mkLabel(L_ENTRY, line));
    line += 1;
    var a = mk(.assign, line);
    a.operands[0] = .{ .reg = R_TOTAL };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = R_I };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    try list.append(mkJmp(L_HEAD, line));
    line += 1;
    // header
    try list.append(mkLabel(L_HEAD, line));
    line += 1;
    try list.append(mkLoad(R_LEN_H, R_V, 8, line));
    line += 1;
    try list.append(mkOp(R_COND_H, if (head_ule) .ule else .ult, .{ .reg = R_I }, .{ .reg = R_LEN_H }, line));
    line += 1;
    try list.append(mkRelease(R_LEN_H, line));
    line += 1;
    try list.append(mkBr(R_COND_H, L_BODY, L_FALSE, line));
    line += 1;
    // body: the bounds check
    try list.append(mkLabel(L_BODY, line));
    line += 1;
    try list.append(mkRelease(R_COND_H, line));
    line += 1;
    if (store_between) {
        var st = mk(.store, line);
        st.operands[0] = .{ .reg = R_V };
        st.operands[1] = .{ .imm_u64 = 8 };
        st.operands[2] = .{ .text = "x" };
        st.operands[3] = .{ .ty = 0 };
        try list.append(st);
        line += 1;
    }
    if (redefine_iv_between) {
        try list.append(mkOp(R_I, .add, .{ .reg = R_I }, .{ .imm_i64 = 0 }, line));
        line += 1;
    }
    try list.append(mkLoad(R_LEN_C, R_V, off, line));
    line += 1;
    try list.append(mkOp(R_COND_C, .ult, .{ .reg = R_I }, .{ .reg = R_LEN_C }, line));
    line += 1;
    try list.append(mkBr(R_COND_C, L_OK, L_OOB, line));
    line += 1;
    // OOB block: lone panic
    try list.append(mkLabel(L_OOB, line));
    line += 1;
    var p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // OK block: element load, sum, increment, back edge
    try list.append(mkLabel(L_OK, line));
    line += 1;
    try list.append(mkRelease(R_COND_C, line));
    line += 1;
    try list.append(mkLoad(R_PTR, R_V, 0, line));
    line += 1;
    try list.append(mkOp(R_MUL, .mul, .{ .reg = R_I }, .{ .imm_i64 = 8 }, line));
    line += 1;
    var pa = mk(.ptr_add, line);
    pa.operands[0] = .{ .reg = R_ADDR };
    pa.operands[1] = .{ .reg = R_PTR };
    pa.operands[2] = .{ .reg = R_MUL };
    try list.append(pa);
    line += 1;
    try list.append(mkLoad(R_ELEM, R_ADDR, 0, line));
    line += 1;
    try list.append(mkOp(R_SUM, .add, .{ .reg = R_TOTAL }, .{ .reg = R_ELEM }, line));
    line += 1;
    try list.append(mkOp(R_TOTAL, .add, .{ .reg = R_SUM }, .{ .imm_i64 = 0 }, line));
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = R_ONE };
    a.operands[1] = .{ .imm_i64 = 1 };
    try list.append(a);
    line += 1;
    try list.append(mkOp(R_INC, .add, .{ .reg = R_I }, .{ .reg = R_ONE }, line));
    line += 1;
    try list.append(mkRelease(R_I, line));
    line += 1;
    try list.append(mkOp(R_I, .add, .{ .reg = R_INC }, .{ .imm_i64 = 0 }, line));
    line += 1;
    try list.append(mkJmp(L_HEAD, line));
    line += 1;
    // exit
    try list.append(mkLabel(L_FALSE, line));
    line += 1;
    try list.append(mkRelease(R_COND_H, line));
    line += 1;
    try list.append(mkJmp(L_EXIT, line));
    line += 1;
    try list.append(mkLabel(L_EXIT, line));
    line += 1;
    try list.append(mkRelease(R_I, line));
    line += 1;
    var ret = mk(.return_, line);
    ret.operands[0] = .{ .reg = R_TOTAL };
    try list.append(ret);
    return list.toOwnedSlice();
}

test "obligation proves the canonical vec while loop check" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildVecLoop(arena.allocator(), false, false, false, false);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "vec_loop_sum");
    try std.testing.expectEqual(@as(u32, 1), result.stats.loops_found);
    try std.testing.expectEqual(@as(u32, 1), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 1), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 1), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 1), result.obligations.len);
    try std.testing.expect(result.obligations[0].status == .proven);
}

test "obligation does not prove ule head vs ult check" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildVecLoop(arena.allocator(), true, false, false, false);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "vec_loop_sum");
    try std.testing.expectEqual(@as(u32, 1), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 1), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 1), result.stats.unproven);
    try std.testing.expect(result.obligations[0].status == .unproven);
}

test "obligation refuses when a store sits between head and check" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildVecLoop(arena.allocator(), false, true, false, false);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "vec_loop_sum");
    try std.testing.expectEqual(@as(u32, 1), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 0), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 1), result.stats.not_target_class);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
}

test "obligation refuses when the check loads a different bound" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildVecLoop(arena.allocator(), false, false, true, false);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "vec_loop_sum");
    try std.testing.expectEqual(@as(u32, 1), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 0), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
}

test "obligation refuses when the iv is redefined between head and check" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildVecLoop(arena.allocator(), false, false, false, true);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "vec_loop_sum");
    try std.testing.expectEqual(@as(u32, 1), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 0), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
}

test "obligation ignores a vpush-shaped branch (false target is a call block)" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    // Canonical loop, with a VPUSH-shaped branch spliced into the body
    // just before the increment's `assign R_ONE`: `br c -> FAST, CALL`
    // where CALL holds a call, not a lone panic. It must not be counted
    // as a bounds check.
    const insts = try buildVecLoop(arena.allocator(), false, false, false, false);
    var ins_idx: usize = 0;
    for (insts, 0..) |inst, i| {
        if (inst.kind == .assign and regOf(inst.operands[0]) == R_ONE) {
            ins_idx = i;
            break;
        }
    }
    const L_FAST: u32 = 200;
    const L_VCALL: u32 = 201;
    var list2 = std.array_list.Managed(Inst).init(arena.allocator());
    for (insts, 0..) |inst, i| {
        if (i == ins_idx) {
            try list2.append(mkOp(R_COND_C, .ult, .{ .reg = R_LEN_C }, .{ .reg = R_LEN_H }, 999));
            try list2.append(mkBr(R_COND_C, L_FAST, L_VCALL, 999));
            try list2.append(mkLabel(L_VCALL, 999));
            var c = mk(.call, 999);
            c.operands[0] = .{ .text = "push" };
            try list2.append(c);
            try list2.append(mkLabel(L_FAST, 999));
        }
        try list2.append(inst);
    }
    const insts2 = try list2.toOwnedSlice();
    const result = try analyzeFunction(arena.allocator(), insts2, 0, "vec_loop_sum");
    // Only the real VEC_INDEX check is counted; the VPUSH branch is not.
    try std.testing.expectEqual(@as(u32, 1), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 1), result.stats.proven);
}

// ---------------------------------------------------------------- midx-shape tests
//
// A loop whose condition indexes a Vec: the header block ends in a
// bounds check on the condition's own index, and the real condition
// (`ult i, len`) lives two OK-chain steps later. The body checks the
// same bound through a recomputed base address (fresh registers,
// structurally identical chain). Mirrors midx_eq_pos loop 1
// (L_WHILE_HEAD_1874), reduced to one index level.

const M_S: u32 = 30; // the Vec (parameter)
const M_E: u32 = 31; // index e (parameter)
const M_A: u32 = 32; // index a (parameter)
const M_I: u32 = 33; // induction variable
const M_TOTAL: u32 = 34;

const M_H_PTR: u32 = 40;
const M_H_MUL: u32 = 41;
const M_H_ADDR: u32 = 42;
const M_H_BASE: u32 = 43;
const M_H_LEN: u32 = 44;
const M_H_COND: u32 = 45;
const M_C_PTR: u32 = 46;
const M_C_MUL: u32 = 47;
const M_C_ADDR: u32 = 48;
const M_C_BASE: u32 = 49;
const M_C_LEN: u32 = 50;
const M_C_COND: u32 = 51;
const M_D_PTR: u32 = 52;
const M_D_MUL: u32 = 53;
const M_D_ADDR: u32 = 54;
const M_D_BASE: u32 = 55;
const M_D_LEN: u32 = 56;
const M_D_COND: u32 = 57;
const M_F_PTR: u32 = 58;
const M_F_MUL: u32 = 59;
const M_F_ADDR: u32 = 60;
const M_F_BASE: u32 = 61;
const M_F_LEN: u32 = 62;
const M_F_COND: u32 = 63;
const M_E_LEN: u32 = 64;
const M_E_COND: u32 = 65;
const M_A_LEN: u32 = 66;
const M_A_COND: u32 = 67;
const M_ONE: u32 = 68;
const M_INC: u32 = 69;

const M_L_ENTRY: u32 = 299;
const M_L_HEAD: u32 = 300;
const M_L_OKE: u32 = 301;
const M_L_CONDBLK: u32 = 302;
const M_L_BODY: u32 = 303;
const M_L_FALSE: u32 = 304;
const M_L_EXIT: u32 = 305;
const M_L_OOB_E: u32 = 306;
const M_L_OOB_A: u32 = 307;
const M_L_OK1: u32 = 308;
const M_L_OOB1: u32 = 309;
const M_L_OK2: u32 = 310;
const M_L_OOB2: u32 = 311;
const M_L_OK3: u32 = 312;
const M_L_OOB3: u32 = 313;

fn mkPtrAdd(dst: u32, base: u32, off: u32, line: u32) Inst {
    var inst = mk(.ptr_add, line);
    inst.operands[0] = .{ .reg = dst };
    inst.operands[1] = .{ .reg = base };
    inst.operands[2] = .{ .reg = off };
    return inst;
}

/// The midx-shaped loop: header ends in an `e` bounds check, the next
/// block in an `a` bounds check, the third block holds the real
/// condition `ult i, len(s[e])`. The body has three `i` checks against
/// len(s[e]): one through a recomputed base (must prove), one through
/// a base indexed by `a` instead of `e` (must refuse), one through a
/// base with a different stride (must refuse).
fn buildMidxLoop(allocator: std.mem.Allocator) ![]Inst {
    var list = std.array_list.Managed(Inst).init(allocator);
    var line: u32 = 1;
    try list.append(mk(.func_decl, line));
    line += 1;
    try list.append(mkLabel(M_L_ENTRY, line));
    line += 1;
    var a = mk(.assign, line);
    a.operands[0] = .{ .reg = M_TOTAL };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = M_I };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    try list.append(mkJmp(M_L_HEAD, line));
    line += 1;
    // Header: `e < len(s)` bounds check.
    try list.append(mkLabel(M_L_HEAD, line));
    line += 1;
    try list.append(mkLoad(M_E_LEN, M_S, 8, line));
    line += 1;
    try list.append(mkOp(M_E_COND, .ult, .{ .reg = M_E }, .{ .reg = M_E_LEN }, line));
    line += 1;
    try list.append(mkBr(M_E_COND, M_L_OKE, M_L_OOB_E, line));
    line += 1;
    try list.append(mkLabel(M_L_OOB_E, line));
    line += 1;
    var p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Next: `a < len(s)` bounds check.
    try list.append(mkLabel(M_L_OKE, line));
    line += 1;
    try list.append(mkLoad(M_A_LEN, M_S, 8, line));
    line += 1;
    try list.append(mkOp(M_A_COND, .ult, .{ .reg = M_A }, .{ .reg = M_A_LEN }, line));
    line += 1;
    try list.append(mkBr(M_A_COND, M_L_CONDBLK, M_L_OOB_A, line));
    line += 1;
    try list.append(mkLabel(M_L_OOB_A, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Real condition block: base = s[e], `ult i, len(s[e])`.
    try list.append(mkLabel(M_L_CONDBLK, line));
    line += 1;
    try list.append(mkLoad(M_H_PTR, M_S, 0, line));
    line += 1;
    try list.append(mkOp(M_H_MUL, .mul, .{ .reg = M_E }, .{ .imm_i64 = 8 }, line));
    line += 1;
    try list.append(mkPtrAdd(M_H_ADDR, M_H_PTR, M_H_MUL, line));
    line += 1;
    try list.append(mkLoad(M_H_BASE, M_H_ADDR, 0, line));
    line += 1;
    try list.append(mkLoad(M_H_LEN, M_H_BASE, 8, line));
    line += 1;
    try list.append(mkOp(M_H_COND, .ult, .{ .reg = M_I }, .{ .reg = M_H_LEN }, line));
    line += 1;
    try list.append(mkBr(M_H_COND, M_L_BODY, M_L_FALSE, line));
    line += 1;
    // Body check 1: same bound, recomputed base (must prove).
    try list.append(mkLabel(M_L_BODY, line));
    line += 1;
    try list.append(mkLoad(M_C_PTR, M_S, 0, line));
    line += 1;
    try list.append(mkOp(M_C_MUL, .mul, .{ .reg = M_E }, .{ .imm_i64 = 8 }, line));
    line += 1;
    try list.append(mkPtrAdd(M_C_ADDR, M_C_PTR, M_C_MUL, line));
    line += 1;
    try list.append(mkLoad(M_C_BASE, M_C_ADDR, 0, line));
    line += 1;
    try list.append(mkLoad(M_C_LEN, M_C_BASE, 8, line));
    line += 1;
    try list.append(mkOp(M_C_COND, .ult, .{ .reg = M_I }, .{ .reg = M_C_LEN }, line));
    line += 1;
    try list.append(mkBr(M_C_COND, M_L_OK1, M_L_OOB1, line));
    line += 1;
    try list.append(mkLabel(M_L_OOB1, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Body check 2: base indexed by `a` instead of `e` (must refuse).
    try list.append(mkLabel(M_L_OK1, line));
    line += 1;
    try list.append(mkLoad(M_D_PTR, M_S, 0, line));
    line += 1;
    try list.append(mkOp(M_D_MUL, .mul, .{ .reg = M_A }, .{ .imm_i64 = 8 }, line));
    line += 1;
    try list.append(mkPtrAdd(M_D_ADDR, M_D_PTR, M_D_MUL, line));
    line += 1;
    try list.append(mkLoad(M_D_BASE, M_D_ADDR, 0, line));
    line += 1;
    try list.append(mkLoad(M_D_LEN, M_D_BASE, 8, line));
    line += 1;
    try list.append(mkOp(M_D_COND, .ult, .{ .reg = M_I }, .{ .reg = M_D_LEN }, line));
    line += 1;
    try list.append(mkBr(M_D_COND, M_L_OK2, M_L_OOB2, line));
    line += 1;
    try list.append(mkLabel(M_L_OOB2, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Body check 3: base with a different stride, `e * 16` (must refuse).
    try list.append(mkLabel(M_L_OK2, line));
    line += 1;
    try list.append(mkLoad(M_F_PTR, M_S, 0, line));
    line += 1;
    try list.append(mkOp(M_F_MUL, .mul, .{ .reg = M_E }, .{ .imm_i64 = 16 }, line));
    line += 1;
    try list.append(mkPtrAdd(M_F_ADDR, M_F_PTR, M_F_MUL, line));
    line += 1;
    try list.append(mkLoad(M_F_BASE, M_F_ADDR, 0, line));
    line += 1;
    try list.append(mkLoad(M_F_LEN, M_F_BASE, 8, line));
    line += 1;
    try list.append(mkOp(M_F_COND, .ult, .{ .reg = M_I }, .{ .reg = M_F_LEN }, line));
    line += 1;
    try list.append(mkBr(M_F_COND, M_L_OK3, M_L_OOB3, line));
    line += 1;
    try list.append(mkLabel(M_L_OOB3, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Increment (copy form) and back edge.
    try list.append(mkLabel(M_L_OK3, line));
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = M_ONE };
    a.operands[1] = .{ .imm_i64 = 1 };
    try list.append(a);
    line += 1;
    try list.append(mkOp(M_INC, .add, .{ .reg = M_I }, .{ .reg = M_ONE }, line));
    line += 1;
    try list.append(mkOp(M_I, .add, .{ .reg = M_INC }, .{ .imm_i64 = 0 }, line));
    line += 1;
    try list.append(mkJmp(M_L_HEAD, line));
    line += 1;
    // Exit.
    try list.append(mkLabel(M_L_FALSE, line));
    line += 1;
    try list.append(mkJmp(M_L_EXIT, line));
    line += 1;
    try list.append(mkLabel(M_L_EXIT, line));
    line += 1;
    var ret = mk(.return_, line);
    ret.operands[0] = .{ .reg = M_TOTAL };
    try list.append(ret);
    return list.toOwnedSlice();
}

test "obligation follows the OK-chain and proves the recomputed-base check" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildMidxLoop(arena.allocator());
    const result = try analyzeFunction(arena.allocator(), insts, 0, "midx_eq_pos");
    // 5 checks: the `e` and `a` header checks plus the 3 body `i` checks.
    try std.testing.expectEqual(@as(u32, 1), result.stats.loops_found);
    try std.testing.expectEqual(@as(u32, 5), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 1), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 1), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 4), result.stats.not_target_class);
    try std.testing.expectEqual(@as(u32, 5), result.obligations.len);
    // Scan order: e-check, a-check, recomputed-base i-check, a-indexed
    // i-check, stride-16 i-check.
    try std.testing.expect(result.obligations[0].status == .not_target_class);
    try std.testing.expectEqualStrings("check index is not the loop induction variable", result.obligations[0].reason);
    try std.testing.expect(result.obligations[1].status == .not_target_class);
    try std.testing.expectEqualStrings("check index is not the loop induction variable", result.obligations[1].reason);
    try std.testing.expect(result.obligations[2].status == .proven);
    try std.testing.expect(result.obligations[3].status == .not_target_class);
    try std.testing.expectEqualStrings("check bound base holds a different value than the head bound base", result.obligations[3].reason);
    try std.testing.expect(result.obligations[4].status == .not_target_class);
    try std.testing.expectEqualStrings("check bound base holds a different value than the head bound base", result.obligations[4].reason);
}

test "obligation finds no loop head when the OK-chain ends without a br" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    // Canonical loop shape, but the header block ends in a bounds check
    // whose OK target jumps straight to the body: no block on the chain
    // ends in a loop-condition `br`, so parseLoopHead must return null
    // and the loop is skipped (not misparsed as iv = e).
    var list = std.array_list.Managed(Inst).init(arena.allocator());
    var line: u32 = 1;
    try list.append(mk(.func_decl, line));
    line += 1;
    try list.append(mkLabel(M_L_ENTRY, line));
    line += 1;
    var a = mk(.assign, line);
    a.operands[0] = .{ .reg = M_I };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    try list.append(mkJmp(M_L_HEAD, line));
    line += 1;
    try list.append(mkLabel(M_L_HEAD, line));
    line += 1;
    try list.append(mkLoad(M_E_LEN, M_S, 8, line));
    line += 1;
    try list.append(mkOp(M_E_COND, .ult, .{ .reg = M_E }, .{ .reg = M_E_LEN }, line));
    line += 1;
    try list.append(mkBr(M_E_COND, M_L_OKE, M_L_OOB_E, line));
    line += 1;
    try list.append(mkLabel(M_L_OOB_E, line));
    line += 1;
    var p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // OK target ends in an unconditional jump: the chain dies here.
    try list.append(mkLabel(M_L_OKE, line));
    line += 1;
    try list.append(mkJmp(M_L_BODY, line));
    line += 1;
    // Body: one `i` check, increment, back edge.
    try list.append(mkLabel(M_L_BODY, line));
    line += 1;
    try list.append(mkLoad(M_C_LEN, M_S, 8, line));
    line += 1;
    try list.append(mkOp(M_C_COND, .ult, .{ .reg = M_I }, .{ .reg = M_C_LEN }, line));
    line += 1;
    try list.append(mkBr(M_C_COND, M_L_OK1, M_L_OOB1, line));
    line += 1;
    try list.append(mkLabel(M_L_OOB1, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    try list.append(mkLabel(M_L_OK1, line));
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = M_ONE };
    a.operands[1] = .{ .imm_i64 = 1 };
    try list.append(a);
    line += 1;
    try list.append(mkOp(M_INC, .add, .{ .reg = M_I }, .{ .reg = M_ONE }, line));
    line += 1;
    try list.append(mkOp(M_I, .add, .{ .reg = M_INC }, .{ .imm_i64 = 0 }, line));
    line += 1;
    try list.append(mkJmp(M_L_HEAD, line));
    line += 1;
    try list.append(mkLabel(M_L_EXIT, line));
    line += 1;
    var ret = mk(.return_, line);
    ret.operands[0] = .{ .reg = M_TOTAL };
    try list.append(ret);
    const insts2 = try list.toOwnedSlice();
    const result = try analyzeFunction(arena.allocator(), insts2, 0, "dead_chain");
    try std.testing.expectEqual(@as(u32, 0), result.stats.loops_found);
    try std.testing.expectEqual(@as(u32, 0), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 0), result.obligations.len);
}

// ---------------------------------------------------------------- dominating-check tests (round 3)
//
// The dominating-check loop: the header first checks `i < len(conns)`
// (a bounds check on the loop condition's own indexing), then the real
// condition `i < len(other)`. The index `i` is a loop-invariant
// parameter (never incremented), so the IV class cannot prove the
// body's `i < len(conns)` check; the dominating class must prove it
// from the header's entry fact. `conns` and `other` are distinct
// parameter Vecs, so the IV class's bound-base gate fails (different
// leaves).

const D_CONNS: u32 = 1;
const D_I: u32 = 2;
const D_OTHER: u32 = 3;
const D_TOTAL: u32 = 4;
const D_E_LEN: u32 = 10;
const D_E_COND: u32 = 11;
const D_H_LEN: u32 = 12;
const D_H_COND: u32 = 13;
const D_C_LEN: u32 = 14;
const D_C_COND: u32 = 15;
const D_ONE: u32 = 16;
const D_INC: u32 = 17;
const D_VAL: u32 = 18;

const D_L_ENTRY: u32 = 200;
const D_L_HEAD: u32 = 201;
const D_L_OKE: u32 = 202;
const D_L_OOB_E: u32 = 203;
const D_L_BODY: u32 = 204;
const D_L_FALSE: u32 = 205;
const D_L_EXIT: u32 = 206;
const D_L_OK1: u32 = 207;
const D_L_OOB1: u32 = 208;

const DomStore = enum { none, harmless, to_bound };

fn mkStore(base: u32, offset: u64, val: u32, line: u32) Inst {
    var inst = mk(.store, line);
    inst.operands[0] = .{ .reg = base };
    inst.operands[1] = .{ .imm_u64 = offset };
    inst.operands[2] = .{ .reg = val };
    inst.operands[3] = .{ .ty = 0 };
    return inst;
}

fn buildDomLoop(allocator: std.mem.Allocator, store_variant: DomStore) ![]Inst {
    var list = std.array_list.Managed(Inst).init(allocator);
    var line: u32 = 1;
    try list.append(mk(.func_decl, line));
    line += 1;
    try list.append(mkLabel(D_L_ENTRY, line));
    line += 1;
    var a = mk(.assign, line);
    a.operands[0] = .{ .reg = D_TOTAL };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = D_ONE };
    a.operands[1] = .{ .imm_i64 = 1 };
    try list.append(a);
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = D_VAL };
    a.operands[1] = .{ .imm_i64 = 42 };
    try list.append(a);
    line += 1;
    try list.append(mkJmp(D_L_HEAD, line));
    line += 1;
    // Header: `i < len(conns)` bounds check (the dominating fact).
    try list.append(mkLabel(D_L_HEAD, line));
    line += 1;
    try list.append(mkLoad(D_E_LEN, D_CONNS, 8, line));
    line += 1;
    try list.append(mkOp(D_E_COND, .ult, .{ .reg = D_I }, .{ .reg = D_E_LEN }, line));
    line += 1;
    try list.append(mkBr(D_E_COND, D_L_OKE, D_L_OOB_E, line));
    line += 1;
    try list.append(mkLabel(D_L_OOB_E, line));
    line += 1;
    var p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Real condition: `i < len(other)`.
    try list.append(mkLabel(D_L_OKE, line));
    line += 1;
    try list.append(mkLoad(D_H_LEN, D_OTHER, 8, line));
    line += 1;
    try list.append(mkOp(D_H_COND, .ult, .{ .reg = D_I }, .{ .reg = D_H_LEN }, line));
    line += 1;
    try list.append(mkBr(D_H_COND, D_L_BODY, D_L_FALSE, line));
    line += 1;
    // Body: optional store, then the `i < len(conns)` check.
    try list.append(mkLabel(D_L_BODY, line));
    line += 1;
    switch (store_variant) {
        .none => {},
        .harmless => {
            // A different field of the same base: cannot touch len.
            try list.append(mkStore(D_CONNS, 0, D_VAL, line));
            line += 1;
        },
        .to_bound => {
            // The bound location itself: must refuse.
            try list.append(mkStore(D_CONNS, 8, D_VAL, line));
            line += 1;
        },
    }
    try list.append(mkLoad(D_C_LEN, D_CONNS, 8, line));
    line += 1;
    try list.append(mkOp(D_C_COND, .ult, .{ .reg = D_I }, .{ .reg = D_C_LEN }, line));
    line += 1;
    try list.append(mkBr(D_C_COND, D_L_OK1, D_L_OOB1, line));
    line += 1;
    try list.append(mkLabel(D_L_OOB1, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Increment the counter (not `i`), back edge.
    try list.append(mkLabel(D_L_OK1, line));
    line += 1;
    try list.append(mkOp(D_INC, .add, .{ .reg = D_TOTAL }, .{ .reg = D_ONE }, line));
    line += 1;
    try list.append(mkOp(D_TOTAL, .add, .{ .reg = D_INC }, .{ .imm_i64 = 0 }, line));
    line += 1;
    try list.append(mkJmp(D_L_HEAD, line));
    line += 1;
    // Exit.
    try list.append(mkLabel(D_L_FALSE, line));
    line += 1;
    try list.append(mkJmp(D_L_EXIT, line));
    line += 1;
    try list.append(mkLabel(D_L_EXIT, line));
    line += 1;
    var ret = mk(.return_, line);
    ret.operands[0] = .{ .reg = D_TOTAL };
    try list.append(ret);
    return list.toOwnedSlice();
}

test "obligation proves a loop-invariant index check from a dominating entry fact" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildDomLoop(arena.allocator(), .none);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "dom_pos");
    // 2 checks: the header's own `i < len(conns)` check plus the body's.
    try std.testing.expectEqual(@as(u32, 1), result.stats.loops_found);
    try std.testing.expectEqual(@as(u32, 2), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 1), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 1), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 1), result.stats.not_target_class);
    try std.testing.expectEqual(@as(u32, 2), result.obligations.len);
    // The header check cannot prove itself; the body check is proven
    // from the header's entry fact.
    try std.testing.expect(result.obligations[0].status == .not_target_class);
    try std.testing.expectEqualStrings("check bound base holds a different value than the head bound base", result.obligations[0].reason);
    try std.testing.expect(result.obligations[1].status == .proven);
    try std.testing.expectEqualStrings("proved from a dominating loop-entry check and verified by the Farkas checker", result.obligations[1].reason);
}

test "obligation proves a dominating check past a store to a different field" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildDomLoop(arena.allocator(), .harmless);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "dom_harmless_store");
    try std.testing.expectEqual(@as(u32, 1), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expect(result.obligations[1].status == .proven);
}

test "obligation refuses a dominating check when a store writes the bound location" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildDomLoop(arena.allocator(), .to_bound);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "dom_to_bound_store");
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 2), result.stats.not_target_class);
    try std.testing.expect(result.obligations[1].status == .not_target_class);
}

/// The dominating loop with a call in the body, built with a real
/// symbol table so the call's argument names resolve to register ids.
/// `pass_conns` selects whether the call receives the bound base.
fn buildDomLoopCall(allocator: std.mem.Allocator, symbols: *SymbolTable, pass_conns: bool) ![]Inst {
    const C_CONNS = try symbols.intern("conns");
    const C_OTHER = try symbols.intern("other");
    const C_I = try symbols.intern("i");
    const C_TOTAL = try symbols.intern("total");
    const C_E_LEN = try symbols.intern("e_len");
    const C_E_COND = try symbols.intern("e_cond");
    const C_H_LEN = try symbols.intern("h_len");
    const C_H_COND = try symbols.intern("h_cond");
    const C_C_LEN = try symbols.intern("c_len");
    const C_C_COND = try symbols.intern("c_cond");
    const C_ONE = try symbols.intern("one");
    const C_INC = try symbols.intern("inc");
    const C_RES = try symbols.intern("res");
    var list = std.array_list.Managed(Inst).init(allocator);
    var line: u32 = 1;
    try list.append(mk(.func_decl, line));
    line += 1;
    try list.append(mkLabel(D_L_ENTRY, line));
    line += 1;
    var a = mk(.assign, line);
    a.operands[0] = .{ .reg = C_TOTAL };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = C_ONE };
    a.operands[1] = .{ .imm_i64 = 1 };
    try list.append(a);
    line += 1;
    try list.append(mkJmp(D_L_HEAD, line));
    line += 1;
    try list.append(mkLabel(D_L_HEAD, line));
    line += 1;
    try list.append(mkLoad(C_E_LEN, C_CONNS, 8, line));
    line += 1;
    try list.append(mkOp(C_E_COND, .ult, .{ .reg = C_I }, .{ .reg = C_E_LEN }, line));
    line += 1;
    try list.append(mkBr(C_E_COND, D_L_OKE, D_L_OOB_E, line));
    line += 1;
    try list.append(mkLabel(D_L_OOB_E, line));
    line += 1;
    var p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    try list.append(mkLabel(D_L_OKE, line));
    line += 1;
    try list.append(mkLoad(C_H_LEN, C_OTHER, 8, line));
    line += 1;
    try list.append(mkOp(C_H_COND, .ult, .{ .reg = C_I }, .{ .reg = C_H_LEN }, line));
    line += 1;
    try list.append(mkBr(C_H_COND, D_L_BODY, D_L_FALSE, line));
    line += 1;
    try list.append(mkLabel(D_L_BODY, line));
    line += 1;
    // A call in the body, before the check.
    var call = mk(.call, line);
    call.operands[0] = .{ .reg = C_RES };
    if (pass_conns) {
        call.operands[1] = .{ .text = "@f(^conns)" };
    } else {
        call.operands[1] = .{ .text = "@f(&other)" };
    }
    try list.append(call);
    line += 1;
    try list.append(mkLoad(C_C_LEN, C_CONNS, 8, line));
    line += 1;
    try list.append(mkOp(C_C_COND, .ult, .{ .reg = C_I }, .{ .reg = C_C_LEN }, line));
    line += 1;
    try list.append(mkBr(C_C_COND, D_L_OK1, D_L_OOB1, line));
    line += 1;
    try list.append(mkLabel(D_L_OOB1, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    try list.append(mkLabel(D_L_OK1, line));
    line += 1;
    try list.append(mkOp(C_INC, .add, .{ .reg = C_TOTAL }, .{ .reg = C_ONE }, line));
    line += 1;
    try list.append(mkOp(C_TOTAL, .add, .{ .reg = C_INC }, .{ .imm_i64 = 0 }, line));
    line += 1;
    try list.append(mkJmp(D_L_HEAD, line));
    line += 1;
    try list.append(mkLabel(D_L_FALSE, line));
    line += 1;
    try list.append(mkJmp(D_L_EXIT, line));
    line += 1;
    try list.append(mkLabel(D_L_EXIT, line));
    line += 1;
    var ret = mk(.return_, line);
    ret.operands[0] = .{ .reg = C_TOTAL };
    try list.append(ret);
    return list.toOwnedSlice();
}

test "obligation refuses a dominating check when a call receives the bound base" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    var symbols = SymbolTable.init(arena.allocator());
    defer symbols.deinit();
    const insts = try buildDomLoopCall(arena.allocator(), &symbols, true);
    const result = try analyzeFunctionWithSymbols(arena.allocator(), insts, 0, "dom_call_base", &symbols);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 2), result.stats.not_target_class);
    try std.testing.expect(result.obligations[1].status == .not_target_class);
}

test "obligation proves a dominating check past a call that does not receive the bound base" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    var symbols = SymbolTable.init(arena.allocator());
    defer symbols.deinit();
    const insts = try buildDomLoopCall(arena.allocator(), &symbols, false);
    const result = try analyzeFunctionWithSymbols(arena.allocator(), insts, 0, "dom_call_other", &symbols);
    try std.testing.expectEqual(@as(u32, 1), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expect(result.obligations[1].status == .proven);
}

// ---------------------------------------------------------------- nested-Vec tests (round 4)
//
// The nested-Vec loop: the header first checks `i < len(conns)`, then
// the real condition `i < len(other)`. The index `before` is a
// loop-invariant parameter (never incremented). In the body, a
// dominating `ugt` comparison guards `before < len(nested)`, where
// `nested` is the Vec in `conns[i]`'s +24 field, reached through a
// borrow of a field load; the body's bounds check compares `before`
// against the same length recomputed through an identical chain. The
// IV class cannot prove it (`before` is not the IV); the dominating
// class must prove it from the body's `ugt` fact via D6' + the Rung-1
// chain scan. Mirrors @sla__conn_exec_all (main.sa:96773 fact,
// 96802 check).

const N_CONNS: u32 = 1;
const N_I: u32 = 2;
const N_BEFORE: u32 = 3;
const N_OTHER: u32 = 4;
const N_TOTAL: u32 = 5;
const N_VAL: u32 = 6;
const N_ONE: u32 = 7;
const N_F_PTR: u32 = 10;
const N_F_MUL: u32 = 11;
const N_F_ADDR: u32 = 12;
const N_F_ELEM: u32 = 13;
const N_F_FADDR: u32 = 14;
const N_F_FIELD: u32 = 15;
const N_F_BORROW: u32 = 16;
const N_F_LEN: u32 = 17;
const N_F_COND: u32 = 18;
const N_C_PTR: u32 = 20;
const N_C_MUL: u32 = 21;
const N_C_ADDR: u32 = 22;
const N_C_ELEM: u32 = 23;
const N_C_FADDR: u32 = 24;
const N_C_FIELD: u32 = 25;
const N_C_BORROW: u32 = 26;
const N_C_LEN: u32 = 27;
const N_C_COND: u32 = 28;
const N_E_LEN: u32 = 30;
const N_E_COND: u32 = 31;
const N_H_LEN: u32 = 32;
const N_H_COND: u32 = 33;
const N_M_LEN: u32 = 34;
const N_M_COND: u32 = 35;
const N_INC: u32 = 36;
const N_CALLRES: u32 = 37;

const N_L_ENTRY: u32 = 400;
const N_L_HEAD: u32 = 401;
const N_L_OKE: u32 = 402;
const N_L_OOB_E: u32 = 403;
const N_L_BODY: u32 = 404;
const N_L_THEN: u32 = 405;
const N_L_ELSE: u32 = 406;
const N_L_CHECK: u32 = 407;
const N_L_OK: u32 = 408;
const N_L_OOB: u32 = 409;
const N_L_OOB_M: u32 = 410;
const N_L_FALSE: u32 = 411;
const N_L_EXIT: u32 = 412;
const N_L_SKIP: u32 = 413;

const NestedVariant = enum { base, store_in_interval, call_in_interval, fact_false_side, call_chain };

fn mkBorrow(dst: u32, src: u32, line: u32) Inst {
    var inst = mk(.borrow, line);
    inst.operands[0] = .{ .reg = dst };
    inst.operands[1] = .{ .reg = src };
    return inst;
}

fn mkPtrAddImm(dst: u32, base: u32, off: u64, line: u32) Inst {
    var inst = mk(.ptr_add, line);
    inst.operands[0] = .{ .reg = dst };
    inst.operands[1] = .{ .reg = base };
    inst.operands[2] = .{ .imm_u64 = off };
    return inst;
}

fn mkCall(dst: u32, body: []const u8, line: u32) Inst {
    var call = mk(.call, line);
    call.operands[0] = .{ .reg = dst };
    call.operands[1] = .{ .text = body };
    return call;
}

fn buildNestedVecLoop(allocator: std.mem.Allocator, variant: NestedVariant) ![]Inst {
    var list = std.array_list.Managed(Inst).init(allocator);
    var line: u32 = 1;
    try list.append(mk(.func_decl, line));
    line += 1;
    try list.append(mkLabel(N_L_ENTRY, line));
    line += 1;
    var a = mk(.assign, line);
    a.operands[0] = .{ .reg = N_TOTAL };
    a.operands[1] = .{ .imm_i64 = 0 };
    try list.append(a);
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = N_ONE };
    a.operands[1] = .{ .imm_i64 = 1 };
    try list.append(a);
    line += 1;
    a = mk(.assign, line);
    a.operands[0] = .{ .reg = N_VAL };
    a.operands[1] = .{ .imm_i64 = 42 };
    try list.append(a);
    line += 1;
    try list.append(mkJmp(N_L_HEAD, line));
    line += 1;
    // Header: `i < len(conns)` bounds check (entry fact).
    try list.append(mkLabel(N_L_HEAD, line));
    line += 1;
    try list.append(mkLoad(N_E_LEN, N_CONNS, 8, line));
    line += 1;
    try list.append(mkOp(N_E_COND, .ult, .{ .reg = N_I }, .{ .reg = N_E_LEN }, line));
    line += 1;
    try list.append(mkBr(N_E_COND, N_L_OKE, N_L_OOB_E, line));
    line += 1;
    try list.append(mkLabel(N_L_OOB_E, line));
    line += 1;
    var p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Real condition: `i < len(other)`.
    try list.append(mkLabel(N_L_OKE, line));
    line += 1;
    try list.append(mkLoad(N_H_LEN, N_OTHER, 8, line));
    line += 1;
    try list.append(mkOp(N_H_COND, .ult, .{ .reg = N_I }, .{ .reg = N_H_LEN }, line));
    line += 1;
    try list.append(mkBr(N_H_COND, N_L_BODY, N_L_FALSE, line));
    line += 1;
    // Fact block: the nested-Vec length comparison.
    try list.append(mkLabel(N_L_BODY, line));
    line += 1;
    if (variant == .call_chain) {
        // The bound chain runs through a call result: D6' must refuse.
        try list.append(mkCall(N_F_FIELD, "@g()", line));
        line += 1;
    } else {
        try list.append(mkLoad(N_F_PTR, N_CONNS, 0, line));
        line += 1;
        try list.append(mkOp(N_F_MUL, .mul, .{ .reg = N_I }, .{ .imm_i64 = 8 }, line));
        line += 1;
        try list.append(mkPtrAdd(N_F_ADDR, N_F_PTR, N_F_MUL, line));
        line += 1;
        try list.append(mkLoad(N_F_ELEM, N_F_ADDR, 0, line));
        line += 1;
        try list.append(mkPtrAddImm(N_F_FADDR, N_F_ELEM, 24, line));
        line += 1;
        try list.append(mkLoad(N_F_FIELD, N_F_FADDR, 0, line));
        line += 1;
    }
    try list.append(mkBorrow(N_F_BORROW, N_F_FIELD, line));
    line += 1;
    try list.append(mkLoad(N_F_LEN, N_F_BORROW, 8, line));
    line += 1;
    // A `^field` move marker after the bound load, as the real .sa has
    // (`^tmp_29551`): an ownership annotation, not a redefinition.
    if (variant != .call_chain) {
        var mv = mk(.move_, line);
        mv.operands[0] = .{ .reg = N_F_FIELD };
        try list.append(mv);
        line += 1;
    }
    try list.append(mkOp(N_F_COND, .ugt, .{ .reg = N_F_LEN }, .{ .reg = N_BEFORE }, line));
    line += 1;
    if (variant == .fact_false_side) {
        try list.append(mkBr(N_F_COND, N_L_SKIP, N_L_CHECK, line));
    } else if (variant == .call_chain) {
        try list.append(mkBr(N_F_COND, N_L_CHECK, N_L_ELSE, line));
    } else {
        try list.append(mkBr(N_F_COND, N_L_THEN, N_L_ELSE, line));
    }
    line += 1;
    // Else block: exit the loop.
    if (variant != .fact_false_side) {
        try list.append(mkLabel(N_L_ELSE, line));
        line += 1;
        try list.append(mkJmp(N_L_EXIT, line));
        line += 1;
    }
    // Intermediate block: an `i < len(conns)` check (base variants).
    if (variant == .base or variant == .store_in_interval or variant == .call_in_interval) {
        try list.append(mkLabel(N_L_THEN, line));
        line += 1;
        if (variant == .store_in_interval) {
            // A store to the field slot (element + 24) inside the
            // fact-to-check interval: the Rung-1 chain scan must refuse.
            try list.append(mkStore(N_F_ADDR, 24, N_VAL, line));
            line += 1;
        }
        if (variant == .call_in_interval) {
            // Any call inside the interval: the Rung-1 chain scan must
            // refuse (and the no-table relaxed scan refuses it for the
            // intermediate check too).
            try list.append(mkCall(N_CALLRES, "@f(&other)", line));
            line += 1;
        }
        try list.append(mkLoad(N_M_LEN, N_CONNS, 8, line));
        line += 1;
        try list.append(mkOp(N_M_COND, .ult, .{ .reg = N_I }, .{ .reg = N_M_LEN }, line));
        line += 1;
        try list.append(mkBr(N_M_COND, N_L_CHECK, N_L_OOB_M, line));
        line += 1;
        try list.append(mkLabel(N_L_OOB_M, line));
        line += 1;
        p = mk(.panic, line);
        p.operands[0] = .{ .text = "32" };
        try list.append(p);
        line += 1;
    }
    // Skip block: the fact's true side when the check is on the false side.
    if (variant == .fact_false_side) {
        try list.append(mkLabel(N_L_SKIP, line));
        line += 1;
        try list.append(mkJmp(N_L_OK, line));
        line += 1;
    }
    // Check block: `before < len(nested)`, recomputed chain.
    try list.append(mkLabel(N_L_CHECK, line));
    line += 1;
    if (variant == .call_chain) {
        try list.append(mkLoad(N_C_LEN, N_F_BORROW, 8, line));
        line += 1;
    } else {
        try list.append(mkLoad(N_C_PTR, N_CONNS, 0, line));
        line += 1;
        try list.append(mkOp(N_C_MUL, .mul, .{ .reg = N_I }, .{ .imm_i64 = 8 }, line));
        line += 1;
        try list.append(mkPtrAdd(N_C_ADDR, N_C_PTR, N_C_MUL, line));
        line += 1;
        try list.append(mkLoad(N_C_ELEM, N_C_ADDR, 0, line));
        line += 1;
        try list.append(mkPtrAddImm(N_C_FADDR, N_C_ELEM, 24, line));
        line += 1;
        try list.append(mkLoad(N_C_FIELD, N_C_FADDR, 0, line));
        line += 1;
        try list.append(mkBorrow(N_C_BORROW, N_C_FIELD, line));
        line += 1;
        try list.append(mkLoad(N_C_LEN, N_C_BORROW, 8, line));
        line += 1;
    }
    try list.append(mkOp(N_C_COND, .ult, .{ .reg = N_BEFORE }, .{ .reg = N_C_LEN }, line));
    line += 1;
    try list.append(mkBr(N_C_COND, N_L_OK, N_L_OOB, line));
    line += 1;
    try list.append(mkLabel(N_L_OOB, line));
    line += 1;
    p = mk(.panic, line);
    p.operands[0] = .{ .text = "32" };
    try list.append(p);
    line += 1;
    // Increment the counter (not `i`), back edge.
    try list.append(mkLabel(N_L_OK, line));
    line += 1;
    try list.append(mkOp(N_INC, .add, .{ .reg = N_TOTAL }, .{ .reg = N_ONE }, line));
    line += 1;
    try list.append(mkOp(N_TOTAL, .add, .{ .reg = N_INC }, .{ .imm_i64 = 0 }, line));
    line += 1;
    try list.append(mkJmp(N_L_HEAD, line));
    line += 1;
    // Exit.
    try list.append(mkLabel(N_L_FALSE, line));
    line += 1;
    try list.append(mkJmp(N_L_EXIT, line));
    line += 1;
    try list.append(mkLabel(N_L_EXIT, line));
    line += 1;
    var ret = mk(.return_, line);
    ret.operands[0] = .{ .reg = N_TOTAL };
    try list.append(ret);
    return list.toOwnedSlice();
}

test "obligation proves a nested-vec check from a dominating body fact" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildNestedVecLoop(arena.allocator(), .base);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "nested_vec");
    // 3 checks: the header's own `i < len(conns)` check, the body's
    // intermediate `i < len(conns)` check, and the nested `before`
    // check. The header check cannot prove itself; the other two are
    // proven (the intermediate from the entry fact, the nested one
    // from the body's `ugt` fact).
    try std.testing.expectEqual(@as(u32, 1), result.stats.loops_found);
    try std.testing.expectEqual(@as(u32, 3), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 2), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 2), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 1), result.stats.not_target_class);
    try std.testing.expectEqual(@as(u32, 3), result.obligations.len);
    try std.testing.expect(result.obligations[0].status == .not_target_class);
    try std.testing.expect(result.obligations[1].status == .proven);
    try std.testing.expect(result.obligations[2].status == .proven);
    try std.testing.expectEqualStrings("proved from a dominating loop-entry check and verified by the Farkas checker", result.obligations[2].reason);
}

test "obligation refuses a nested-vec check when a store writes the field slot" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildNestedVecLoop(arena.allocator(), .store_in_interval);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "nested_store");
    // The intermediate check still proves (the store's base is a load
    // result, so the round-3 scan allows it); the nested check must
    // refuse: the Rung-1 chain scan rejects any store in the interval.
    try std.testing.expectEqual(@as(u32, 3), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 1), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 1), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 2), result.stats.not_target_class);
    try std.testing.expect(result.obligations[1].status == .proven);
    try std.testing.expect(result.obligations[2].status == .not_target_class);
}

test "obligation refuses a nested-vec check when a call sits in the interval" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildNestedVecLoop(arena.allocator(), .call_in_interval);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "nested_call");
    // The call is in both checks' intervals: the intermediate check
    // refuses (no symbol table to check the call's arguments), and the
    // nested check refuses (the Rung-1 chain scan rejects any call).
    try std.testing.expectEqual(@as(u32, 3), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 0), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 3), result.stats.not_target_class);
    try std.testing.expect(result.obligations[1].status == .not_target_class);
    try std.testing.expect(result.obligations[2].status == .not_target_class);
}

test "obligation refuses a nested-vec check when the fact guards the false side" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildNestedVecLoop(arena.allocator(), .fact_false_side);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "nested_false_side");
    // The check sits on the fact's false edge, so the `ugt` fact does
    // not dominate it on its true edge: Rung 1 takes no fact here.
    try std.testing.expectEqual(@as(u32, 2), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 0), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 2), result.stats.not_target_class);
    try std.testing.expect(result.obligations[1].status == .not_target_class);
}

test "obligation refuses a nested-vec check when the bound chain runs through a call" {
    const alloc = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const insts = try buildNestedVecLoop(arena.allocator(), .call_chain);
    const result = try analyzeFunction(arena.allocator(), insts, 0, "nested_call_chain");
    // The fact's bound base is borrowed from a call result: D6' pure
    // chain fails, so the fact is skipped even though the check reuses
    // the same borrow register (D4 short-circuit).
    try std.testing.expectEqual(@as(u32, 2), result.stats.checks_found);
    try std.testing.expectEqual(@as(u32, 0), result.stats.target_class);
    try std.testing.expectEqual(@as(u32, 0), result.stats.proven);
    try std.testing.expectEqual(@as(u32, 0), result.stats.unproven);
    try std.testing.expectEqual(@as(u32, 2), result.stats.not_target_class);
    try std.testing.expect(result.obligations[1].status == .not_target_class);
}
