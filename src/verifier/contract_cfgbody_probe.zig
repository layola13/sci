// Probe for contract-cfgbody-20261217: CFG-aware callee body
// re-verification (muse 58584, baseline 526689e3). The reverify
// segment checked callee bodies with a linear scan and only
// credited a re-establishing write in a straight-line body, so an
// honest branchy or multi-return callee that re-establishes its
// @ensures on every path over-rejected loudly. Now body mode
// enumerates acyclic CFG paths from entry to each return and runs
// the registry scan per path: every path must discharge the bound
// ensures obligations (ret binds at that path's return), a path
// that does not re-establish traps E2101, and a constant write
// after a tainting write on the same path re-establishes (the last
// write on the path decides the value). Bodies with a back edge
// (loop), try/early_return, an unresolvable branch target, or more
// paths than the cap fall back to the conservative linear scan
// (taint never clears, no credit in a control-flow body), so the
// fallback over-rejects but never silently accepts.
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

fn runWith(src: []const u8, facts: []const cf.Comparison, reqs: []const cf.Comparison) !@import("reg_state_change.zig").VerifyResult {
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, .{ .jobs = 1, .contract_width = .i64, .contract_facts = facts, .contract_requires = reqs });
}

fn run(src: []const u8) !@import("reg_state_change.zig").VerifyResult {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    return runWith(src, &facts, &reqs);
}

fn expectOkResult(result: *@import("reg_state_change.zig").VerifyResult) !void {
    switch (result.*) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectTrapResult(result: *@import("reg_state_change.zig").VerifyResult, code: u32) !void {
    switch (result.*) {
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

fn expectOk(src: []const u8) !void {
    var result = try run(src);
    try expectOkResult(&result);
}

fn expectTrap(src: []const u8, code: u32) !void {
    var result = try run(src);
    try expectTrapResult(&result, code);
}

test "cfg body: branch both arms re-establish ensures passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    store p+0, 1
        \\    jmp L_JOIN
        \\L_B:
        \\    store p+0, 2
        \\    jmp L_JOIN
        \\L_JOIN:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "cfg body: re-establish after join passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    jmp L_JOIN
        \\L_B:
        \\    jmp L_JOIN
        \\L_JOIN:
        \\    store p+0, 1
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "cfg body: multi-return every path re-establishes passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    store p+0, 1
        \\    !cond
        \\    !p
        \\    return 0
        \\L_B:
        \\    store p+0, 2
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "cfg body: multi-return one path not re-established traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    store p+0, 1
        \\    !cond
        \\    !p
        \\    return 0
        \\L_B:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "cfg body: taint then re-establish on same branch path passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr, q: i64) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    store p+0, q
        \\    store p+0, 1
        \\    jmp L_JOIN
        \\L_B:
        \\    store p+0, 2
        \\    jmp L_JOIN
        \\L_JOIN:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x, 7)
        \\    return 0
    );
}

test "cfg body: straight-line taint then re-establish passes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr, q: i64) -> i32:
        \\    store p+0, q
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x, 7)
        \\    return 0
    );
}

test "cfg body: one arm falsifying ensures traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    store p+0, -1
        \\    jmp L_JOIN
        \\L_B:
        \\    store p+0, 1
        \\    jmp L_JOIN
        \\L_JOIN:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "cfg body: one arm breaking preserved requires traps E2108" {
    try expectTrap(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    store p+0, -1
        \\    jmp L_JOIN
        \\L_B:
        \\    jmp L_JOIN
        \\L_JOIN:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2108);
}

test "cfg body: requires preserved across branch passes" {
    try expectOk(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    jmp L_JOIN
        \\L_B:
        \\    jmp L_JOIN
        \\L_JOIN:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

// Loop bodies moved to the loop-invariant check in
// contract-loopinv-20261217: this shape now discharges by
// induction (see contract_loopinv_probe.zig).
test "cfg body: loop body re-establish passes via loop invariant" {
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

test "cfg body: nested summarized call both arms ret ensures passes" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("r"), .ge, k(0))};
    var result = try runWith(
        \\@ensures(ret >= 0)
        \\@inner(n: i64) -> i64:
        \\    return 3
        \\
        \\@ensures(ret >= 0)
        \\@outer(n: i64) -> i64:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    r = call @inner(n)
        \\    !cond
        \\    return r
        \\L_B:
        \\    r = call @inner(n)
        \\    !cond
        \\    return r
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @outer(x)
        \\    !r
        \\    return 0
    , &facts, &reqs);
    try expectOkResult(&result);
}
