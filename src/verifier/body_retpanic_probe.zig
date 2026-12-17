// Probe for body-retpanic-20261217: body-layer return name operand
// panic fix (muse 58159, residual registered in contract-ret
// RESULT). Returning a name operand panicked in armReturn
// (verify_body_arms_call_return.zig:313, union field access on
// operands[0].text while the operand is .reg) unless the returned
// name also appeared in an attribute line. Parameter direct return
// and plain body-bound name return must verify normally; the
// parameter entry-fact transfer through ret probe registered in
// contract-ret is included here.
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

test "body retpanic: parameter direct return no attributes" {
    try expectOk(
        \\@main(x: i32) -> i32:
        \\    return x
    );
}

test "body retpanic: body bound name return no attributes" {
    try expectOk(
        \\@main() -> i32:
        \\    y = add 1, 0
        \\    return y
    );
}

test "body retpanic: returned name in attribute line regression" {
    try expectOk(
        \\@ensures(ret == y)
        \\@main() -> i32:
        \\    y = add 1, 0
        \\    return y
    );
}

test "body retpanic: parameter entry fact transfers through ret" {
    try expectOk(
        \\@requires(x >= 0)
        \\@ensures(ret >= 0)
        \\@main(x: i32) -> i32:
        \\    return x
    );
}

test "body retpanic: parameter return violating ensures traps E2101" {
    try expectTrap(
        \\@requires(x <= -1)
        \\@ensures(ret >= 0)
        \\@main(x: i32) -> i32:
        \\    return x
    , 2101);
}

test "body retpanic: constant return no attributes regression" {
    try expectOk(
        \\@main() -> i32:
        \\    return 0
    );
}

