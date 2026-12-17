// Probe for contract-otherloop-20261217: other-loop invariant
// atoms on a segment (muse 58907, baseline 6a62d0b0
// contract-perloop-20261217; the @invariant(LABEL, P) form is
// adopted, muse 58907). Per-loop segments neither owed nor assumed
// other loops' atoms, so an exit proof needing an enclosing loop's
// invariant and an inner establishment needing the outer hypothesis
// over-rejected. Minimal surface: when one loop head's interval
// [head, last back edge] strictly contains another's, the
// enclosing head's atoms join the enclosed head's segments both as
// entry facts (segments starting at the enclosed head) and as
// obligations (segments ending at a back edge to the enclosed
// head) -- assumption paired with obligation, so the enclosing
// invariant must hold at enclosed head arrivals and be preserved
// across enclosed iterations, never assumed without basis.
// Sibling loops (neither interval contains the other) keep the
// per-loop behavior: no cross assumption. Plain @invariant,
// @invariant(LABEL, P) without nesting, and no invariant are
// unchanged.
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

test "other loop: exit needing outer invariant passes" {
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

test "other loop: outer invariant destroyed inside inner loop exit traps E2101" {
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

test "other loop: outer invariant not preserved across inner iteration traps E2101" {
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
        \\    !s
        \\    !p
        \\    return t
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

test "other loop: sibling inner establishment needing outer assumption passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@invariant(L_B, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    t = 7
        \\    br cond -> L_A, L_DONE
        \\L_A:
        \\    !t
        \\    t = 6
        \\    br cond -> L_A, L_MID
        \\L_MID:
        \\    !t
        \\    u = 3
        \\    br cond -> L_B, L_OUT2
        \\L_B:
        \\    !u
        \\    u = 4
        \\    br cond -> L_B, L_OUT2
        \\L_OUT2:
        \\    !u
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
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

test "other loop: sibling top level loops assume nothing traps E2101" {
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

test "other loop: three level exit needing grandparent invariant passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@invariant(L_MID, m >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    m = 3
        \\    br cond -> L_MID, L_DONE
        \\L_MID:
        \\    t = 7
        \\    br cond -> L_IN, L_MID2
        \\L_IN:
        \\    br cond -> L_IN2, L_EXIT
        \\L_IN2:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_MID2
        \\L_MID2:
        \\    !t
        \\    !m
        \\    m = 4
        \\    br cond -> L_MID, L_OUT2
        \\L_OUT2:
        \\    !m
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
        \\    !m
        \\    !p
        \\    return s
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "other loop: inner establishment from outer head passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_OUT, s >= 1)
        \\@invariant(L_IN, s >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = 5
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    t = 7
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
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

test "other loop: outer invariant established after inner loop traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_OUT, s >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    s = -1
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    t = 7
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    !s
        \\    s = 8
        \\    jmp L_OUT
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
