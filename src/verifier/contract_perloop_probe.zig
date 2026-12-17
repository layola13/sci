// Probe for contract-perloop-20261217: per-loop distinct invariants
// (muse 58825, baseline d55e5e1d contract-userinv-20261217; the
// @invariant spelling is approved, the per-loop binding form is not
// fixed by the dispatch). Minimal surface: @invariant(LABEL, P)
// before a called function binds P to the loop whose head is LABEL;
// plain @invariant(P) keeps applying at every back edge. During
// callee body re-verification the atoms bound to a back edge's head
// join the ensures (ret excluded) plus any global invariant as the
// obligations of establishment/preservation segments ending at that
// back edge, and the atoms bound to a head join the entry facts of
// preservation/exit segments starting at that head. A label that is
// not a back-edge head in the callee body traps E2103 loudly, never
// silently applied to another loop; ret/unbound/disjunctive atoms
// trap as in plain @invariant (E2100/E2103). No per-loop invariant =
// userinv behavior unchanged.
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

test "per loop: nested distinct invariants honest passes" {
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
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    t = -1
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

test "per loop: inner preservation breaks traps E2101" {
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
        \\    !t
        \\    t = -1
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
    , 2101);
}

test "per loop: outer preservation breaks traps E2101" {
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
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    !s
        \\    s = -2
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
    , 2101);
}

test "per loop: inner invariant not established traps E2101" {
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
        \\    t = -5
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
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
    , 2101);
}

test "per loop: unknown loop label traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(L_NOPE, t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    !t
        \\    t = 6
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return t
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2103);
}

test "per loop: label not a loop head traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(L_DONE, t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    !t
        \\    t = 6
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return t
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2103);
}

test "per loop: ret in per-loop invariant traps E2100" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(L_LOOP, ret >= 0)
        \\@bump(p: ptr) -> i64:
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    !t
        \\    t = 6
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return t
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2100);
}

test "per loop: unbound name traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(L_LOOP, q >= 0)
        \\@bump(p: ptr) -> i64:
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    !t
        \\    t = 6
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return t
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2103);
}

test "per loop: uncalled function traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(L_LOOP, t >= 0)
        \\@main(x: i64) -> i64:
        \\    t = 5
        \\    return t
    , 2103);
}

test "per loop: mixed global and per-loop passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(s >= 0)
        \\@invariant(L_IN, t >= 0)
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
        \\    t = -1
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

test "per loop: exit cannot prove ensures traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 10)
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
    , 2101);
}

test "per loop: disjunctive per-loop invariant traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(L_LOOP, t >= 0 || t <= -1)
        \\@bump(p: ptr) -> i64:
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    !t
        \\    t = 6
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return t
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2103);
}

test "per loop: same label two lines merge passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@invariant(L_IN, t <= 100)
        \\@invariant(L_OUT, s >= 0)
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
        \\    t = -1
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

test "per loop: inner only invariant outer ensures only passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(L_IN, t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    s = 5
        \\    t = 7
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    !t
        \\    t = -1
        \\    !t
        \\    !s
        \\    s = -3
        \\    !s
        \\    jmp L_OUT
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !s
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}
