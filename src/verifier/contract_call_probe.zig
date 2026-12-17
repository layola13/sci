// Probe for contract-call-20261217: call-argument write-through
// invalidation. Passing a contract subject (or its borrow alias) as a
// call argument lets the callee mutate through the parameter, so the
// caller entry fact must invalidate exactly like a direct write
// (57213/contract-assign/contract-alias). Passing another name, or a
// call with no subject argument, keeps the fact live.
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
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
}

fn expectInvalidated(src: []const u8) !void {
    var result = try run(src);
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, 2108), report.trap_code);
        },
        .ok => |*ok| {
            ok.deinit(testing.allocator);
            return error.TestUnexpectedResult;
        },
    }
}

fn expectLive(src: []const u8) !void {
    var result = try run(src);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

test "call write-through: borrow of subject passed to callee invalidates fact E2108" {
    try expectInvalidated(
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
test "call write-through: borrow of alias passed to callee invalidates fact E2108" {
    try expectInvalidated(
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
test "call write-through: alias passed bare to callee invalidates fact E2108" {
    try expectInvalidated(
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    y = &x
        \\    call @bump(y)
        \\    !y
        \\    return 0
    );
}
test "call write-through: subject passed bare to callee invalidates fact E2108" {
    try expectInvalidated(
        \\@use(v: i64) -> i32:
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @use(x)
        \\    return 0
    );
}
test "call write-through: subject among later arguments invalidates fact E2108" {
    try expectInvalidated(
        \\@mix(n: i64, p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @mix(1, &x)
        \\    return 0
    );
}
test "call write-through: result-binding call with subject argument invalidates E2108" {
    try expectInvalidated(
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @bump(&x)
        \\    !r
        \\    return 0
    );
}
test "call write-through: borrow of other name keeps fact live" {
    try expectLive(
        \\@bump(p: ptr) -> i32:
        \\    store p+0, 1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64, w: i64) -> i32:
        \\    call @bump(&w)
        \\    return 0
    );
}
test "call write-through: call without subject argument keeps fact live" {
    try expectLive(
        \\@seven() -> i32:
        \\    return 7
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @seven()
        \\    !r
        \\    return 0
    );
}
