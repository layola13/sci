// Probe for contract-ret-20261217: ret in @ensures binds to the actual
// return value (CB135 1.1, muse 57959). ensures predicates over ret
// discharge against the real return operand (name or constant) at each
// return point; a violated ensures traps E2101, ret inside @requires
// stays E2100 (SB-04), and an ensures over ret with no bindable return
// operand traps loudly E2103. No ret = no change.
//
// Note: returning a name operand panics in the baseline body verifier
// unless the returned name also appears in an attribute line
// (parameter direct return and plain body-bound name return both
// panic; armReturn union field access,
// verify_body_arms_call_return.zig:313) before any contract check.
// Probes use shapes that reach the contract layer. Registered as a
// body-layer defect; parameter-return ret probes wait for that fix.
const std = @import("std");
const trap = @import("../common/trap.zig");
const verifyWithOptions = @import("free_annotated_slice.zig").verifyWithOptions;
const testing = std.testing;

fn run(src: []const u8) !@import("reg_state_change.zig").VerifyResult {
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, .{ .jobs = 1, .contract_width = .i32 });
}

fn expectOk(src: []const u8) !void {
    var result = try run(src);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectTrap(src: []const u8, code: u32) !void {
    const result = try run(src);
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, code), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

test "ret main path: ensures ret binds returned name" {
    try expectOk(
        \\@ensures(ret == y)
        \\@main() -> i32:
        \\    y = add 1, 0
        \\    return y
    );
}

test "ret main path: ensures ret binds returned constant" {
    try expectOk(
        \\@ensures(ret == 0)
        \\@main() -> i32:
        \\    return 0
    );
}

test "ret main path: ensures ret conjunctive bounds discharge" {
    try expectOk(
        \\@ensures(ret >= 0 && ret <= 8)
        \\@main() -> i32:
        \\    return 5
    );
}

test "ret main path: violated ensures ret traps E2101 SB-07 form" {
    try expectTrap(
        \\@ensures(ret < x)
        \\@main() -> i32:
        \\    x = add 1, 0
        \\    return x
    , 2101);
}

test "ret main path: constant return violating ensures traps E2101" {
    try expectTrap(
        \\@ensures(ret >= 1)
        \\@main() -> i32:
        \\    return 0
    , 2101);
}

test "ret main path: ret inside requires stays E2100 SB-04" {
    try expectTrap(
        \\@requires(ret >= 0)
        \\@ensures(x >= 0)
        \\@main() -> i32:
        \\    return 0
    , 2100);
}

test "ret main path: mutated subject returned cannot prove ensures" {
    try expectTrap(
        \\@ensures(ret >= 0 && ret == y)
        \\@main() -> i32:
        \\    y = sub 0, 1
        \\    return y
    , 2101);
}

test "ret main path: ensures without ret unchanged" {
    try expectOk(
        \\@requires(x >= 0)
        \\@ensures(x >= 0)
        \\@main() -> i32:
        \\    return 0
    );
}
