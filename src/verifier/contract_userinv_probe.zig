// Probe for contract-userinv-20261217: user-written loop invariant
// surface (muse 58790, baseline d0bfaa8e contract-nestloop-20261217).
// CB135 defines no invariant spelling; the minimal surface is the
// same-family attribute line @invariant(P) before a called function,
// alongside @requires/@ensures. The bound invariant atoms join the
// ensures (ret atoms excluded) as the induction invariant at every
// back-edge instruction during callee body re-verification:
// establishment and preservation segments must discharge them, head
// and exit scans take them as entry facts, so a loop needing an
// invariant stronger than its ensures (a local rebuilt each
// iteration that the exit return depends on) verifies instead of
// over-rejecting. The call site is unchanged (the invariant is an
// internal proposition, never issued to the caller). Malformed
// invariant lines trap loudly: disjunction/ne/malformed E2103, ret
// inside @invariant E2100 (as in @requires), an invariant name bound
// to no parameter or body assignment E2103, and @invariant before a
// function that is never called E2103 (the surface is callee
// re-verification only, never an entry assumption). No @invariant =
// ensures-as-invariant behavior unchanged.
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

test "user inv: stronger invariant honest loop passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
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
    );
}

test "user inv: same body without invariant over-rejects E2101" {
    try expectTrap(
        \\@ensures(ret >= 0)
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
    , 2101);
}

test "user inv: invariant not established traps E2101" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    t = -5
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
    , 2101);
}

test "user inv: preservation breaks traps E2101" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    !t
        \\    t = -1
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
    , 2101);
}

test "user inv: exit cannot prove ensures traps E2101" {
    try expectTrap(
        \\@ensures(ret >= 10)
        \\@invariant(t >= 0)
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
    , 2101);
}

test "user inv: disjunctive invariant traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(t >= 0 || t <= -1)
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

test "user inv: ret in invariant traps E2100" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(ret >= 0)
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

test "user inv: unbound invariant name traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(q >= 0)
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

test "user inv: entry function invariant traps E2103" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(t >= 0)
        \\@main(x: i64) -> i64:
        \\    t = 5
        \\    return t
    , 2103);
}

test "user inv: nested loop stronger invariant passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 1
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    !t
        \\    t = 6
        \\    br cond -> L_IN, L_OUT2
        \\L_OUT2:
        \\    jmp L_OUT
        \\L_DONE:
        \\    !cond
        \\    !p
        \\    return t
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "user inv: invariant conjunction with ensures subject passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@invariant(p >= 1 && t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    store p+0, 2
        \\    t = 5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    store p+0, 3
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
    );
}

test "user inv: not established zero iteration still traps E2108" {
    try expectTrap(
        \\@ensures(ret >= 0)
        \\@invariant(t >= 0)
        \\@bump(p: ptr) -> i64:
        \\    t = -5
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    !t
        \\    t = 6
        \\    jmp L_LOOP
        \\L_DONE:
        \\    !cond
        \\    !t
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    , 2108);
}
