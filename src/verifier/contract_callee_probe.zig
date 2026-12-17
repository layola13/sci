// Probe for contract-callee-20261217: callee @requires/@ensures
// summary consulted at call sites (muse 58484). Attribute lines
// before a called function are its summary: substituted requires
// must discharge from caller facts before the call (E2100 when
// unproven), subject arguments still invalidate at the call, then
// substituted ensures are issued as fresh facts, so an ensures that
// re-establishes the caller predicate restores it instead of the
// call segment's unconditional invalidation. A callee without a
// summary, or an ensures not mentioning the parameter, keeps the
// unconditional invalidation (E2108). Attribute lines before an
// uncalled function keep the existing global merge (entry contract).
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

test "callee summary: ensures re-establishing subject predicate restores fact" {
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

test "callee summary: weaker ensures does not restore stronger fact E2108" {
    try expectTrap(
        \\@ensures(p >= -5)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2108);
}

test "callee summary: satisfied requires plus ensures keeps fact" {
    try expectOk(
        \\@requires(p >= 0)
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

test "callee summary: unsatisfied requires traps E2100" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(-5))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(-5))};
    var result = try runWith(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , &facts, &reqs);
    try expectTrapResult(&result, 2100);
}

test "callee summary: callee without summary still invalidates E2108" {
    try expectTrap(
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2108);
}

test "callee summary: ensures restores through borrow alias argument" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    y = &x
        \\    call @bump(&y)
        \\    !y
        \\    return 0
    );
}

test "callee summary: ret ensures binds result name" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("r"), .ge, k(0))};
    var result = try runWith(
        \\@ensures(ret >= 0)
        \\@calc(p: ptr) -> i64:
        \\    store p+0, 1
        \\    !p
        \\    return 3
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @calc(&x)
        \\    !r
        \\    return 0
    , &facts, &reqs);
    try expectOkResult(&result);
}

test "callee summary: ensures over other var does not restore E2108" {
    try expectTrap(
        \\@ensures(q >= 0)
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @bump(&x)
        \\    return 0
    , 2108);
}
