// Probe for contract-nestloop-20261217: nested-loop multi-back-edge
// invariant callee body re-verification (muse 58742, baseline
// dad28c47). The loopinv segment checked a body with exactly one
// back edge by induction and fell back to the conservative linear
// scan for more than one back edge, so an honest nested-loop callee
// (or one loop with several continue back edges to the same head)
// over-rejected loudly. Now up to four back edges are checked by
// induction with the bound @ensures as the invariant at every
// back-edge instruction: the entry pass records establishment
// segments (entry to each back edge reached, ensures obligations
// with ret atoms excluded) and zero-iteration acyclic paths; a
// head pass from each distinct back-edge target records
// preservation segments (head to each back edge reached,
// requires+ensures entry facts) and exit paths (head to a return,
// full ensures, ret bound). Crossing a back-edge instruction
// continues only along its non-back-edge forward target. More
// than four back edges, try/early_return/panic, unresolvable
// targets, and over-cap bodies keep the conservative linear
// fallback: over-reject, never silently accept.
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

test "nest loop: two level honest passes" {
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

test "nest loop: inner breaks invariant traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    store p+0, -1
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
    , 2101);
}

test "nest loop: outer preserve breaks traps E2101" {
    try expectTrap(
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
        \\    store p+0, -1
        \\    jmp L_OUT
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

test "nest loop: inner zero iteration passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    br cond -> L_INCHK, L_DONE
        \\L_INCHK:
        \\    br cond -> L_INBODY, L_OUT2
        \\L_INBODY:
        \\    store p+0, 2
        \\    jmp L_INCHK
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

test "nest loop: exit falsifies ensures traps E2101" {
    try expectTrap(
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

test "nest loop: same head two back edges passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    br cond -> L_ARM1, L_ARM2
        \\L_ARM1:
        \\    store p+0, 2
        \\    jmp L_LOOP
        \\L_ARM2:
        \\    store p+0, 3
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

test "nest loop: three level honest passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_L1:
        \\    br cond -> L_L2, L_DONE
        \\L_L2:
        \\    br cond -> L_L3, L_B1
        \\L_L3:
        \\    store p+0, 2
        \\    br cond -> L_L3, L_B2
        \\L_B2:
        \\    jmp L_L2
        \\L_B1:
        \\    jmp L_L1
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

test "nest loop: inner one arm breaks traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    br cond -> L_BAD, L_GOOD
        \\L_BAD:
        \\    store p+0, -1
        \\    jmp L_IN
        \\L_GOOD:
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
    , 2101);
}

test "nest loop: mixed ret and subject ensures passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@ensures(ret >= 0)
        \\@bump(p: ptr) -> i64:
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
        \\    return 3
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}

test "nest loop: over back edge cap stays conservative E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    cond = eq 1, 1
        \\L_LOOP:
        \\    br cond -> L_BODY, L_DONE
        \\L_BODY:
        \\    br cond -> L_A1, L_A2
        \\L_A1:
        \\    store p+0, 2
        \\    jmp L_LOOP
        \\L_A2:
        \\    br cond -> L_A3, L_A4
        \\L_A3:
        \\    store p+0, 3
        \\    jmp L_LOOP
        \\L_A4:
        \\    br cond -> L_A5, L_A6
        \\L_A5:
        \\    store p+0, 4
        \\    jmp L_LOOP
        \\L_A6:
        \\    br cond -> L_A7, L_A8
        \\L_A7:
        \\    store p+0, 5
        \\    jmp L_LOOP
        \\L_A8:
        \\    store p+0, 6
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

test "nest loop: requires preserved zero iteration passes" {
    try expectOk(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\L_OUT:
        \\    br cond -> L_IN, L_DONE
        \\L_IN:
        \\    store p+0, 1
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
