// Probe for contract-loopinv-20261217: loop-invariant callee body
// re-verification (muse 58677, baseline 9b08c6ae). The cfgbody
// segment enumerated acyclic CFG paths and fell back to the
// conservative linear scan for any body with a back edge, so an
// honest loop callee that re-establishes its @ensures over-rejected
// loudly. Now a body with exactly one back edge is checked by
// induction with the ensures as the loop invariant, the invariant
// point at the back-edge instruction: zero-iteration paths from
// entry to a return without crossing the back edge discharge as
// before; the establishment segment from entry to the first reach
// of the back-edge instruction discharges the ensures (ret atoms
// excluded); the preservation segment from the back-edge target
// back to the back-edge instruction discharges the ensures with
// requires+ensures as entry facts; exit paths from the loop head
// to a return without crossing the back edge discharge with
// requires+ensures as entry facts and ret bound at the return.
// Nested loops (more than one back edge), try/early_return/panic,
// unresolvable targets, and over-cap bodies keep the conservative
// linear fallback: over-reject, never silently accept.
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

test "loop inv: establish preserve exit passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store p+0, 2
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "loop inv: store at loop head br back edge passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    store p+0, 1
        \\    br cond -> L_LOOP, L_DONE
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "loop inv: invariant not established traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store p+0, 1
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "loop inv: preserve breaks invariant traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store p+0, -1
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "loop inv: preserve one arm breaks traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    br cond -> L_BAD, L_GOOD
        \\L_BAD:
        \\    store p+0, -1
        \\    jmp L_LOOP
        \\L_GOOD:
        \\    store p+0, 2
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "loop inv: exit falsifies ensures traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store p+0, 2
        \\    jmp L_LOOP
        \\L_DONE:
        \\    store p+0, -1
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "loop inv: requires preserved zero iteration passes" {
    try expectOk(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store p+0, 1
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

// Expectation updated by contract-nestloop-20261217: nested
// loops are now checked by multi-back-edge induction.
test "loop inv: nested loop passes via multi-back-edge induction" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    store p+0, 2
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    jmp L_OUT
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "loop inv: mixed ret and subject ensures passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store p+0, 2
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return 3
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "loop inv: preserve via nested summarized call passes" {
    try expectOk(
        \\@ensures(ret >= 0)
        \\@inner(n: i64) -> i64:
        \\    return 3
        \\
        \\@requires(n >= 0)
        \\@ensures(n >= 0)
        \\@bump(n: i64) -> i32:
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    n = call @inner(n)
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(x)
        \\    return 0
    );
}

test "loop inv: second subject preserve breaks traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(q >= 0)
        \\@bump(p: ptr, q: ptr) -> i32:
        \\    store p+0, 1
        \\    store q+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store q+0, -1
        \\    store p+0, 2
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @bump(&x, &y)
        \\    return 0
    , 2101);
}
