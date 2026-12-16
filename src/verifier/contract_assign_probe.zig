// Probe for contract-assign-20261217: assignment recognition beyond the
// raw_text left-value form. Body forms that rebind or mutate a contract
// subject without a leading `name =` (store/atomic_store write-through,
// memcpy/memset/memmove destination, transfer container, ^move/!release
// consumption, type-annotated left value) must invalidate entry facts
// before requires discharge, same as plain assignment (57213).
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

fn expectInvalidated(src: []const u8) !void {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const result = try run(src, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, 2108), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

const src_store =
    \\@main(x: ptr) -> i32:
    \\    store x+0, 1
    \\    !x
    \\    return 0
;
const src_memset =
    \\@main(x: ptr) -> i32:
    \\    memset x, 0, 16
    \\    !x
    \\    return 0
;
const src_transfer =
    \\@main(x: ptr, y: ptr) -> i32:
    \\    transfer x, y
    \\    !x
    \\    return 0
;
const src_move =
    \\@main(x: ptr) -> i32:
    \\    ^x
    \\    return 0
;
const src_typed_lhs =
    \\@main(x: i64) -> i32:
    \\    x: i64 = add 1, 2
    \\    return 0
;
const src_store_other =
    \\@main(x: ptr, y: ptr) -> i32:
    \\    store y+0, 1
    \\    !y
    \\    !x
    \\    return 0
;

test "assign recognition: store write-through invalidates subject fact E2108" {
    try expectInvalidated(src_store);
}
test "assign recognition: memset destination invalidates subject fact E2108" {
    try expectInvalidated(src_memset);
}
test "assign recognition: transfer container invalidates subject fact E2108" {
    try expectInvalidated(src_transfer);
}
test "assign recognition: move consumption invalidates subject fact E2108" {
    try expectInvalidated(src_move);
}
test "assign recognition: type-annotated left value invalidates subject fact E2108" {
    try expectInvalidated(src_typed_lhs);
}
test "assign recognition: store through other subject keeps fact live" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    var result = try run(src_store_other, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}
