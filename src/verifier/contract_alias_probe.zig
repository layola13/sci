// Probe for contract-alias-20261217: alias/borrow write-through
// invalidation. A borrow binding `y = &x` aliases the contract
// subject x; writing through the alias (store/atomic_store/memset/
// memcpy destination, including through a borrow chain z = &y) must
// invalidate x entry facts before requires discharge, same as a
// direct write (57213/contract-assign). Read-only use of the alias
// and writes through an alias of another name keep the fact live.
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

test "alias write-through: store via borrow alias invalidates subject fact E2108" {
    try expectInvalidated(
        \\@main(x: i64) -> i32:
        \\    y = &x
        \\    store y+0, 1
        \\    !y
        \\    return 0
    );
}
test "alias write-through: memset via borrow alias invalidates subject fact E2108" {
    try expectInvalidated(
        \\@main(x: i64) -> i32:
        \\    y = &x
        \\    memset y, 0, 8
        \\    !y
        \\    return 0
    );
}
test "alias write-through: atomic_store via borrow alias invalidates subject fact E2108" {
    try expectInvalidated(
        \\@main(x: i64) -> i32:
        \\    y = &x
        \\    atomic_store y+0, 1
        \\    !y
        \\    return 0
    );
}
test "alias write-through: memcpy destination alias invalidates subject fact E2108" {
    try expectInvalidated(
        \\@main(x: i64, w: i64) -> i32:
        \\    y = &x
        \\    z = &w
        \\    memcpy y, z, 8
        \\    !y
        \\    !z
        \\    return 0
    );
}
test "alias write-through: borrow chain store invalidates subject fact E2108" {
    try expectInvalidated(
        \\@main(x: i64) -> i32:
        \\    y = &x
        \\    z = &y
        \\    store z+0, 1
        \\    !z
        \\    !y
        \\    return 0
    );
}
test "alias write-through: read-only alias load keeps fact live" {
    try expectLive(
        \\@main(x: i64) -> i32:
        \\    y = &x
        \\    v = load y+0
        \\    !y
        \\    return 0
    );
}
test "alias write-through: store via alias of other name keeps fact live" {
    try expectLive(
        \\@main(x: i64, w: i64) -> i32:
        \\    y = &w
        \\    store y+0, 1
        \\    !y
        \\    return 0
    );
}
test "alias write-through: ptr subject alias store with release regression E2108" {
    try expectInvalidated(
        \\@main(x: ptr) -> i32:
        \\    y = &x
        \\    store y+0, 1
        \\    !y
        \\    !x
        \\    return 0
    );
}
