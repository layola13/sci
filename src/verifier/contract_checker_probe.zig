// Probe for contract-checker-56348 (muse 56348): registry 7317a6b2 wired
// into the checker main path (verifyWithOptions). Contract facts are
// issued under the checker stamp inside verify; contract requires must
// discharge or verification traps. No contract options = no change.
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

const src =
    \\@main() -> i32:
    \\    return 0
;

fn run(options: @import("reg_state_change.zig").VerifyOptions) !@import("reg_state_change.zig").VerifyResult {
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, options);
}

test "contract main path: dominance chain discharges" {
    const facts = [_]cf.Comparison{ cmp(v("a"), .le, v("b")), cmp(v("b"), .le, v("c")) };
    const reqs = [_]cf.Comparison{cmp(v("a"), .le, v("c"))};
    var result = try run(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

test "contract main path: unproven requires traps E2101" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .lt, k(0))};
    const result = try run(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, 2101), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

test "contract main path: contradictory facts trap" {
    const facts = [_]cf.Comparison{ cmp(v("x"), .le, k(0)), cmp(v("x"), .ge, k(1)) };
    const reqs = [_]cf.Comparison{cmp(v("x"), .le, k(0))};
    const result = try run(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .trap => |report| try testing.expectEqual(trap.Trap.contract_unproven, report.trap),
        .ok => return error.TestUnexpectedResult,
    }
}

test "contract main path: out-of-width constant traps E2111" {
    const facts = [_]cf.Comparison{cmp(v("x"), .le, k(3000000000))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .le, k(3000000000))};
    const result = try run(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs });
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, 2111), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

test "contract main path: no contract options unchanged" {
    var result = try run(.{ .jobs = 1 });
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}
