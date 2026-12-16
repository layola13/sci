// Probe for contract-sa-facts (muse 56075): SA minimal fact registry +
// checker-stamped facts. Cases mirror CONTRACT-CORPUS-135 (CB135) at the
// registry level: P3/P4 positives, SA-01/02/03/08, SB-02/03/07,
// SC-03/04/05/06, plus stamp/generation/width binding (P0).
const std = @import("std");
const cf = @import("contract_facts.zig");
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

test "P4 dominance chain discharges a<=c" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("a"), .le, v("b")), "L1:10");
    _ = try reg.issue(stamp, cmp(v("b"), .le, v("c")), "L1:22");
    _ = try reg.issue(stamp, cmp(v("ret"), .eq, v("a")), "L4:5");
    try testing.expect(try reg.discharge(cmp(v("a"), .le, v("c"))));
    try testing.expect(try reg.discharge(cmp(v("ret"), .eq, v("a"))));
    try testing.expect(!try reg.discharge(cmp(v("c"), .le, v("a"))));
}

test "P3 constant bound clamp" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("ret"), .le, k(1024)), "L6:9");
    _ = try reg.issue(stamp, cmp(v("ret"), .ge, v("n")), "L6:9");
    try testing.expect(try reg.discharge(cmp(v("ret"), .le, k(1024))));
    try testing.expect(try reg.discharge(cmp(v("ret"), .lt, k(1025))));
    try testing.expect(!try reg.discharge(cmp(v("ret"), .lt, k(1024))));
}

test "SA-01 false postcondition not discharged" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("x"), .ge, k(0)), "L1:10");
    _ = try reg.issue(stamp, cmp(v("ret"), .eq, v("x")), "L1:40");
    try testing.expect(!try reg.discharge(cmp(v("x"), .lt, k(0))));
    try testing.expectError(error.PostconditionUnproven, reg.require(cmp(v("x"), .lt, k(0))));
}

test "SA-02 invalidated fact cannot discharge (E2108)" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    const f = try reg.issue(stamp, cmp(v("n"), .le, k(8)), "L1:10");
    try testing.expect(try reg.discharge(cmp(v("n"), .le, k(8))));
    try reg.invalidateSubject(stamp, "n", "L1:52");
    try testing.expect(!try reg.discharge(cmp(v("n"), .le, k(8))));
    try testing.expectError(error.FactInvalidated, reg.dischargeById(f, cmp(v("n"), .le, k(8))));
    try testing.expectError(error.FactInvalidated, reg.require(cmp(v("n"), .le, k(8))));
    // Re-issue after invalidation binds to the new generation and works.
    const f2 = try reg.issue(stamp, cmp(v("n"), .eq, k(100)), "L1:52");
    try testing.expect(f2 != f);
    try testing.expect(try reg.discharge(cmp(v("n"), .eq, k(100))));
    try testing.expect(!try reg.discharge(cmp(v("n"), .le, k(8))));
}

test "SA-08 dominance chain broken by mutation" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("a"), .le, v("b")), "L1:10");
    _ = try reg.issue(stamp, cmp(v("b"), .le, v("c")), "L1:22");
    try reg.invalidateSubject(stamp, "b", "L1:60");
    try testing.expect(!try reg.discharge(cmp(v("a"), .le, v("c"))));
}

test "SC-05 unrelated assignment keeps fact valid" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("x"), .ge, k(0)), "L1:10");
    _ = try reg.issue(stamp, cmp(v("y"), .eq, v("x")), "L1:52");
    try testing.expect(try reg.discharge(cmp(v("y"), .ge, k(0))));
}

test "SB-02 interval direction not inverted" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("a"), .ge, v("b")), "L1:10");
    _ = try reg.issue(stamp, cmp(v("b"), .ge, v("c")), "L1:22");
    try testing.expect(try reg.discharge(cmp(v("a"), .ge, v("c"))));
    try testing.expect(!try reg.discharge(cmp(v("c"), .ge, v("a"))));
}

test "SB-07 strictness preserved" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("x"), .ge, k(0)), "L1:10");
    _ = try reg.issue(stamp, cmp(v("ret"), .eq, v("x")), "L1:48");
    try testing.expect(try reg.discharge(cmp(v("ret"), .le, v("x"))));
    try testing.expect(!try reg.discharge(cmp(v("ret"), .lt, v("x"))));
}

test "SB-03 constant out of width rejected, not truncated" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    try testing.expectError(error.ConstantBound, reg.issue(stamp, cmp(v("ret"), .le, k(4294967296)), "L1:32"));
    try testing.expectError(error.ConstantBound, reg.discharge(cmp(v("ret"), .le, k(4294967296))));
}

test "SC-03 boundary equality discharges" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("ret"), .eq, k(1024)), "L1:52");
    try testing.expect(try reg.discharge(cmp(v("ret"), .le, k(1024))));
}

test "SC-06 wrapped add at i32 max yields negative" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("x"), .eq, k(2147483647)), "L1:10");
    const r = try reg.issueWrappedAdd(stamp, "ret", "x", 1, "L1:62");
    try testing.expect(r.wrapped);
    try testing.expect(try reg.discharge(cmp(v("ret"), .lt, k(0))));
    try testing.expect(try reg.discharge(cmp(v("ret"), .eq, k(-2147483648))));
}

test "SA-03 wrapped add with only upper bound cannot prove ret>x" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("x"), .le, k(2147483647)), "L1:10");
    const r = try reg.issueWrappedAdd(stamp, "ret", "x", 1, "L1:64");
    try testing.expect(r.wrap_possible);
    try testing.expect(!try reg.discharge(cmp(v("ret"), .gt, v("x"))));
}

test "forged stamp rejected" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const forged: cf.CheckerStamp = .{ .magic = 0 };
    try testing.expectError(error.BadStamp, reg.issue(forged, cmp(v("x"), .ge, k(0)), "L1:1"));
    try testing.expectError(error.BadStamp, reg.invalidateSubject(forged, "x", "L1:2"));
}

test "width mismatch rejected" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    try testing.expectError(error.WidthMismatch, reg.issueWidth(stamp, .i64, cmp(v("x"), .ge, k(0)), "L1:1"));
}

test "contradictory requires detected" {
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    _ = try reg.issue(stamp, cmp(v("x"), .ge, k(5)), "L1:10");
    _ = try reg.issue(stamp, cmp(v("x"), .le, k(3)), "L1:20");
    try testing.expect(reg.isContradictory());
    try testing.expectError(error.PreconditionUnproven, reg.require(cmp(v("x"), .ge, k(0))));
}

test "ne is outside strict subset: issuance and discharge rejected" {
    // contract-strict-56892: ne was exact-match only; now loud E2103.
    var reg = cf.Registry.init(testing.allocator, .i32);
    defer reg.deinit();
    const stamp = cf.checkerStamp();
    try testing.expectError(error.OutsideSubset, reg.issue(stamp, cmp(v("x"), .ne, k(0)), "L1:10"));
    try testing.expectError(error.OutsideSubset, reg.discharge(cmp(v("x"), .ne, k(0))));
    try testing.expectError(error.OutsideSubset, reg.require(cmp(v("x"), .ne, k(0))));
}
