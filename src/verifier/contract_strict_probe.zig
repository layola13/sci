// Probe for contract-strict-56892 (muse 56884/56892): strict subset
// boundary on top of a51bbedd. Inside the subset: single width (i32/i64),
// conjunctive atomic difference comparisons (lt/le/gt/ge/eq) over
// well-formed var/const terms with at least one subject, <=63 subjects.
// Outside: ne, const-const, malformed term, empty subject name, subject
// overflow -> loud trap contract_unproven code 2103 (provisional
// PSA-E2103 contract-non-conjunctive), never silent acceptance.
// Contradictory facts -> 2100 (CB135 precondition unsatisfiable).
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

fn expectOk(options: @import("reg_state_change.zig").VerifyOptions) !void {
    var result = try run(options);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectTrapCode(options: @import("reg_state_change.zig").VerifyOptions, code: u32) !void {
    const result = try run(options);
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, code), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

// ---- inside the strict subset: must pass, zero diagnostics ----

test "strict in: lt chain discharges" {
    const facts = [_]cf.Comparison{ cmp(v("a"), .lt, v("b")), cmp(v("b"), .lt, v("c")) };
    const reqs = [_]cf.Comparison{cmp(v("a"), .lt, v("c"))};
    try expectOk(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs });
}

test "strict in: eq fact discharges ge and le" {
    const facts = [_]cf.Comparison{cmp(v("x"), .eq, k(7))};
    const reqs = [_]cf.Comparison{ cmp(v("x"), .ge, k(7)), cmp(v("x"), .le, k(7)) };
    try expectOk(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs });
}

test "strict in: i64 boundary constant" {
    const facts = [_]cf.Comparison{cmp(v("x"), .le, k(9223372036854775807))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .le, k(9223372036854775807))};
    try expectOk(.{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
}

// ---- outside the strict subset: loud rejection 2103 ----

test "strict out: ne fact rejected 2103" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ne, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ne, k(0))};
    try expectTrapCode(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs }, 2103);
}

test "strict out: ne requires rejected 2103" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(1))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ne, k(0))};
    try expectTrapCode(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs }, 2103);
}

test "strict out: const-const fact rejected 2103" {
    const facts = [_]cf.Comparison{cmp(k(1), .le, k(2))};
    const reqs = [_]cf.Comparison{cmp(k(1), .le, k(2))};
    try expectTrapCode(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs }, 2103);
}

test "strict out: const-const requires rejected 2103" {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(k(1), .le, k(2))};
    try expectTrapCode(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs }, 2103);
}

test "strict out: malformed term var+const rejected 2103" {
    const bad: cf.Term = .{ .var_name = "x", .const_value = 5 };
    const facts = [_]cf.Comparison{cmp(bad, .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    try expectTrapCode(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs }, 2103);
}

test "strict out: empty subject name rejected 2103" {
    const facts = [_]cf.Comparison{cmp(v(""), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v(""), .ge, k(0))};
    try expectTrapCode(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs }, 2103);
}

test "strict: contradictory facts trap 2100" {
    const facts = [_]cf.Comparison{ cmp(v("x"), .le, k(0)), cmp(v("x"), .ge, k(1)) };
    const reqs = [_]cf.Comparison{cmp(v("x"), .le, k(0))};
    try expectTrapCode(.{ .jobs = 1, .contract_width = .i32, .contract_facts = &facts, .contract_requires = &reqs }, 2100);
}

// ---- registry level: capacity and ne issuance ----

test "strict out: registry ne issuance rejected" {
    var registry = cf.Registry.init(testing.allocator, .i32);
    defer registry.deinit();
    const stamp = cf.checkerStamp();
    if (registry.issue(stamp, cmp(v("x"), .ne, k(0)), "probe")) |_| {
        return error.TestUnexpectedResult;
    } else |_| {}
}

test "strict out: subject overflow rejected loudly" {
    var registry = cf.Registry.init(testing.allocator, .i32);
    defer registry.deinit();
    const stamp = cf.checkerStamp();
    var names: [64][]u8 = undefined;
    var issued: usize = 0;
    var rejected = false;
    for (0..64) |i| {
        names[i] = try std.fmt.allocPrint(testing.allocator, "v{d}", .{i});
    }
    defer for (names) |n| testing.allocator.free(n);
    for (names) |n| {
        if (registry.issue(stamp, cmp(v(n), .ge, k(0)), "probe")) |_| {
            issued += 1;
        } else |_| {
            rejected = true;
            break;
        }
    }
    try testing.expect(rejected);
    try testing.expectEqual(@as(usize, 63), issued);
}
