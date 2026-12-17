// Probe for contract-memcpy-20261217: memcpy/memmove destination
// constant establishment (muse 59165, baseline 49dbd269
// constcredit). A memcpy/memmove destination established nothing:
// the source pointee constant was not tracked (registered residual
// since constcredit). Expansion, all values provable in scan order:
// a write-through establishment at offset +0 (store/atomic_store
// constant, memset zero covering the width, memcpy/memmove from a
// proven source) records the destination name's pointee constant
// for this scan until the name is mutated, rebound, consumed or
// handed to a call; memcpy/memmove at destination offset +0 from a
// source name (offset +0, not a borrow alias) whose pointee
// constant is proven, with a resolvable length covering the
// contract width, establishes that value for the destination
// subject. Unknown/short/offset/alias/scalar sources and a source
// overwritten or handed to a call since establishment establish
// nothing and trap loudly.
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
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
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

test "memcpy-credit: memcpy from store-established source re-establishes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    );
}

test "memcpy-credit: memmove from store-established source re-establishes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    memmove p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    );
}

test "memcpy-credit: memcpy from memset-zero source establishes zero" {
    try expectOk(
        \\@ensures(p >= 0 && p <= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    memset q, 0, 8
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    );
}

test "memcpy-credit: chained memcpy propagates proven constant" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr, r: ptr) -> i32:
        \\    store r+0, 5
        \\    memcpy q, r, 8
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    !r
        \\    return 0
        \\
        \\@main(x: i64, y: i64, z: i64) -> i32:
        \\    call @f(&x, &y, &z)
        \\    return 0
    );
}

test "memcpy-credit: length via local constant credits" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    n = 8
        \\    memcpy p, q, n
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    );
}

test "memcpy-credit: self memcpy keeps proven pointee" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    store p+0, 5
        \\    memcpy p, p, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memcpy-credit: atomic_store-established source credits" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    atomic_store q+0, 5
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    );
}

test "memcpy-credit: destination borrow alias credits root subject" {
    try expectOk(
        \\@ensures(n >= 0)
        \\@f(n: i64, q: ptr) -> i32:
        \\    store q+0, 5
        \\    y = &n
        \\    memcpy y, q, 8
        \\    !y
        \\    !q
        \\    return 0
        \\
        \\@main(a: i64, b: i64) -> i32:
        \\    call @f(a, &b)
        \\    return 0
    );
}

test "memcpy-credit: short length establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    memcpy p, q, 4
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    , 2101);
}

test "memcpy-credit: source overwritten unknown establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr, r: ptr) -> i32:
        \\    store q+0, 5
        \\    store q+0, r
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    !r
        \\    return 0
        \\
        \\@main(x: i64, y: i64, z: i64) -> i32:
        \\    call @f(&x, &y, &z)
        \\    return 0
    , 2101);
}

test "memcpy-credit: source memset nonzero overwrites proven value E2101" {
    try expectTrap(
        \\@ensures(p >= 5 && p <= 5)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    memset q, 1, 8
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    , 2101);
}

test "memcpy-credit: negative source value violates ensures E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, -1
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    , 2101);
}

test "memcpy-credit: source offset establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    memcpy p, q+8, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    , 2101);
}

test "memcpy-credit: destination offset establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    memcpy p+8, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    , 2101);
}

test "memcpy-credit: scalar local constant source establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    t = 5
        \\    memcpy p, t, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , 2101);
}

test "memcpy-credit: borrow alias source establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    y = &q
        \\    memcpy p, y, 8
        \\    !y
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, w: i64) -> i32:
        \\    call @f(&x, &w)
        \\    return 0
    , 2101);
}

test "memcpy-credit: source handed to call forgets pointee E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    call @g(&q)
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@g(s: ptr) -> i32:
        \\    !s
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    , 2101);
}
