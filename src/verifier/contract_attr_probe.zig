// Probe for contract-attr-20261217: source attribute surface
// @requires/@ensures (CB135 section 1.1) parsed on the checker main
// path into the existing registry/checker. Attribute facts are entry
// facts; ensures must discharge; outside-subset or malformed attribute
// forms trap loudly (E2103), never silently ignored. No attributes =
// no change. Width defaults to VerifyOptions.contract_width.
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

test "attr main path: requires facts discharge ensures" {
    try expectOk(
        \\@requires(x >= 0 && x <= 8)
        \\@ensures(x >= 0 && x <= 8)
        \\@main() -> i32:
        \\    return 0
    );
}

test "attr main path: multiple attribute lines conjoin" {
    try expectOk(
        \\@requires(a <= b)
        \\@requires(b <= c)
        \\@ensures(a <= c)
        \\@main() -> i32:
        \\    return 0
    );
}

test "attr main path: unproven ensures traps E2101" {
    try expectTrap(
        \\@requires(x >= 0)
        \\@ensures(x < 0)
        \\@main() -> i32:
        \\    return 0
    , 2101);
}

test "attr main path: disjunction traps E2103" {
    try expectTrap(
        \\@requires(x >= 0)
        \\@ensures(x > 0 || x < -1)
        \\@main() -> i32:
        \\    return 0
    , 2103);
}

test "attr main path: ne comparison traps E2103" {
    try expectTrap(
        \\@requires(x != 0)
        \\@ensures(x >= 0)
        \\@main() -> i32:
        \\    return 0
    , 2103);
}

test "attr main path: malformed attribute traps E2103" {
    try expectTrap(
        \\@requires(x >>)
        \\@main() -> i32:
        \\    return 0
    , 2103);
}

test "attr main path: body assignment invalidates attr fact E2108" {
    try expectTrap(
        \\@requires(n <= 8)
        \\@ensures(n <= 8)
        \\@main() -> i32:
        \\    n = add 100, 0
        \\    !n
        \\    return 0
    , 2108);
}

test "attr main path: no attributes unchanged" {
    try expectOk(
        \\@main() -> i32:
        \\    return 0
    );
}
