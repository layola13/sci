// Probe for contract-dominator-20261217: dominator interval
// determination for enclosing-loop invariant atoms (muse 58957,
// baseline f5b222a3 contract-otherloop-20261217). Enclosing was
// syntactic interval containment alone: a loop entered by a jump
// from outside its enclosing interval still got the enclosing
// assumption on its head segments and owed the enclosing atoms on
// its back-edge segments, with no dominator analysis. Minimal
// surface: an enclosing head's atoms join an enclosed head's
// segments only when the interval strictly contains AND the
// enclosing head dominates the enclosed head in the body CFG
// (every entry path to the enclosed head passes the enclosing
// head). No dominator basis, no assumption and no obligation:
// a bypass jump into the inner loop neither assumes nor owes the
// outer atoms, and a sibling loop jumping into the inner
// loop likewise. Interval
// containment is still required: overlapping intervals where the
// outer head dominates the inner head but does not contain its
// interval get no assumption (registered precision limit). True
// nesting, sibling
// loops, plain @invariant, and no invariant are unchanged.
const std = @import("std");
const cf = @import("contract_facts.zig");
const trap = @import("../common/trap.zig");
const verifyWithOptions = @import("free_annotated_slice.zig").verifyWithOptions;
const testing = std.testing;

fn v(name: []const u8) cf.Term {
    return .{ .var_name = name };
}
fn k(value: i128) cf.Term {
    return .{ .const_value = value };
}
fn cmp(lhs: cf.Term, op: cf.Op, rhs: cf.Term) cf.Comparison {
    return .{ .lhs = lhs, .op = op, .rhs = rhs };
}

fn run(src: []const u8) !@import("reg_state_change.zig").VerifyResult {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
}

fn expectOk(src: []const u8) !void {
    var result = try run(src);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectTrap(src: []const u8, code: u32) !void {
    var result = try run(src);
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, code), report.trap_code);
        },
        .ok => |*ok| {
            ok.deinit(testing.allocator);
            return error.TestUnexpectedResult;
        },
    }
}

test "dominator: bypass jump into inner owes no outer atom passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    t = 7
        \\    cond = eq 1, 1
        \\    br cond -> L_IN, L_OUT
        \\L_OUT:
        \\    br cond -> L_OUT2, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    !s
        \\    s = -1
        \\    br cond -> L_IN, L_EXIT
        \\L_OUT2:
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_EXIT:
        \\    !cond
        \\    !s
        \\    !p
        \\    return t
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "dominator: bypass jump into inner exit needing outer atom traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    t = 7
        \\    cond = eq 1, 1
        \\    br cond -> L_IN, L_OUT
        \\L_OUT:
        \\    br cond -> L_OUT2, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_EXIT
        \\L_OUT2:
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_EXIT:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2101);
}

test "dominator: jump into inner body past head exit needing outer atom traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    t = 7
        \\    cond = eq 1, 1
        \\    br cond -> L_IN2, L_OUT
        \\L_OUT:
        \\    br cond -> L_OUT2, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_EXIT
        \\L_OUT2:
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_EXIT:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2101);
}

test "dominator: sibling jump into inner owes no outer atom passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_SIB, t >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    t = 7
        \\    cond = eq 1, 1
        \\    br cond -> L_SIB, L_OUT
        \\L_SIB:
        \\    br cond -> L_SIB2, L_IN
        \\L_SIB2:
        \\    jmp L_SIB
        \\L_OUT:
        \\    br cond -> L_OUT2, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    !s
        \\    s = -1
        \\    br cond -> L_IN, L_EXIT
        \\L_OUT2:
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_EXIT:
        \\    !cond
        \\    !s
        \\    !p
        \\    return t
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "dominator: true nested exit needing outer invariant passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    t = 7
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_EXIT:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "dominator: true nested outer destroyed inside inner traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    t = 7
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    !s
        \\    s = -4
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_EXIT:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2101);
}

test "dominator: sibling top level loops assume nothing traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_A, s >= 0)
        \\@invariant(L_B, t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    cond = eq 1, 1
        \\L_A:
        \\    br cond -> L_A2, L_MID
        \\L_A2:
        \\    !s
        \\    s = 6
        \\    br cond -> L_A, L_MID
        \\L_MID:
        \\    t = 7
        \\    br cond -> L_B, L_DONE
        \\L_B:
        \\    br cond -> L_B2, L_EXIT
        \\L_B2:
        \\    !s
        \\    s = -2
        \\    !t
        \\    t = 8
        \\    br cond -> L_B, L_DONE
        \\L_EXIT:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\L_DONE:
        \\    !cond
        \\    !s
        \\    !p
        \\    return t
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2101);
}

test "dominator: jump to outer head keeps enclosing assumption passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    t = 7
        \\    cond = eq 1, 1
        \\    jmp L_OUT
        \\L_OUT:
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_EXIT:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "dominator: overlapping intervals outer dominates inner still no assumption traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    t = 7
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_OUT2:
        \\    !t
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_EXIT:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2101);
}
