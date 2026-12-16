// Probe for contract-subjectgen-57213 (muse 57213): subject-generation
// invalidation hooked into the checker main path. A body assignment to a
// contract subject must invalidate facts issued about its entry value
// (generation bump via Registry.invalidateSubject) before requires are
// discharged; unrelated assignments must not. Registry-level re-issue
// after invalidation binds the new generation and discharges again.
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

fn run(src: []const u8, options: @import("reg_state_change.zig").VerifyOptions) !@import("reg_state_change.zig").VerifyResult {
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, options);
}

const src_no_assign =
    \\@main() -> i32:
    \\    return 0
;
const src_assign_x =
    \\@main() -> i32:
    \\    x = add 1, 2
    \\    !x
    \\    return 0
;
const src_assign_y =
    \\@main() -> i32:
    \\    y = add 1, 2
    \\    !y
    \\    return 0
;
const src_assign_b =
    \\@main() -> i32:
    \\    b = add 1, 2
    \\    !b
    \\    return 0
;

test "subjectgen main path: fact discharges when subject unassigned" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    var result = try run(src_no_assign, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

test "subjectgen main path: body assignment invalidates subject fact E2108" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const result = try run(src_assign_x, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, 2108), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

test "subjectgen main path: unrelated assignment keeps fact live" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    var result = try run(src_assign_y, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

test "subjectgen main path: assignment breaks dominance chain E2101" {
    const facts = [_]cf.Comparison{ cmp(v("a"), .le, v("b")), cmp(v("b"), .le, v("c")) };
    const reqs = [_]cf.Comparison{cmp(v("a"), .le, v("c"))};
    const result = try run(src_assign_b, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, 2101), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

test "subjectgen registry: re-issue after invalidation binds new generation" {
    var reg = cf.Registry.init(testing.allocator, .i64);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("x"), .ge, k(0)), "entry");
    try reg.invalidateSubject(stamp, "x", "assign");
    try testing.expectError(error.FactInvalidated, reg.require(cmp(v("x"), .ge, k(0))));
    _ = try reg.issue(stamp, cmp(v("x"), .ge, k(0)), "reissue");
    try reg.require(cmp(v("x"), .ge, k(0)));
}
