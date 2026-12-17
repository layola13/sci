// Probe for contract-reverify-20261217: callee @ensures summary
// re-verified against the callee body in the same stream (muse
// 58544). The callee segment trusted the summary (CB135 modular
// assumption): a body violating its own @ensures could restore a
// caller fact its body broke. Now each summarized callee body is
// checked once with its @requires as entry facts and its bound
// @ensures atoms as discharge obligations (ret binds per return
// point as contract-ret). A constant store through an ensures
// subject re-establishes subject == const in a straight-line body;
// any other mutation of an ensures subject (non-constant write,
// control-flow body, call without re-establishing ensures) taints
// it and the obligation traps loudly instead of restoring the
// caller fact. Honest callees keep the callee-segment restore.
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

test "callee reverify: body store violating ensures traps E2101 not restore" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, -1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "callee reverify: honest constant store body restores fact" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "callee reverify: non-constant store body cannot prove ensures E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr, q: i64) -> i32:
        \\    store p+0, q
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x, 7)
        \\    return 0
    , 2101);
}

test "callee reverify: ensures without requires or write unprovable E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "callee reverify: requires preserved by body restores fact" {
    try expectOk(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    );
}

test "callee reverify: partial ensures conjunct violated traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0 && p <= 8)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 9
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2101);
}

test "callee reverify: branch-only re-establish traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_SET, L_SKIP
        \\L_SET:
        \\    store p+0, 1
        \\    jmp L_JOIN
        \\L_SKIP:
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

test "callee reverify: nested summarized callee re-establishes ensures" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("r"), .ge, k(0))};
    var result = try runWith(
        \\@ensures(ret >= 0)
        \\@inner(n: i64) -> i64:
        \\    return 3
        \\
        \\@ensures(ret >= 0)
        \\@outer(n: i64) -> i64:
        \\    r = call @inner(n)
        \\    return r
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @outer(x)
        \\    !r
        \\    return 0
    , &facts, &reqs);
    try expectOkResult(&result);
}

test "callee reverify: recursive honest ret ensures passes" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("r"), .ge, k(0))};
    var result = try runWith(
        \\@ensures(ret >= 0)
        \\@calc(n: i64) -> i64:
        \\    r = call @calc(n)
        \\    return r
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @calc(x)
        \\    !r
        \\    return 0
    , &facts, &reqs);
    try expectOkResult(&result);
}

test "callee reverify: recursive body violating ret ensures traps E2101" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("r"), .ge, k(0))};
    var result = try runWith(
        \\@ensures(ret >= 0)
        \\@calc(n: i64) -> i64:
        \\    r = call @calc(n)
        \\    !r
        \\    return -1
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @calc(x)
        \\    !r
        \\    return 0
    , &facts, &reqs);
    try expectTrapResult(&result, 2101);
}
