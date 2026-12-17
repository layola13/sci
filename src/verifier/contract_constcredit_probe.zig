// Probe for contract-constcredit-20261217: constant-write credit
// expansion (muse 59032, baseline 7993651f dominator). Credit
// covered store/atomic_store at offset +0 with a literal value and
// plain constant assignment only; memset destinations, non-zero
// offsets, arithmetic re-establish (add/sub) and ret via a local
// constant over-rejected (registered residual since reverify).
// Expansion, all values provable in scan order: add/sub of
// resolvable constants (literal or a local name bound to a constant
// earlier in the scan and not mutated since), assignment/store
// from such a local constant, ret returning such a local constant,
// memset zero covering the contract width, store value with an
// `as <type>` suffix, and a store at a positive offset at or past
// the subject width preserving the subject (disjoint bytes, no
// credit and no taint). Non-constant operands, a mutated
// intermediate, a short memset, an overlapping offset store and a
// memcpy destination still establish nothing and trap loudly.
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

test "const-credit: add of constants re-establishes ensures" {
    try expectOk(
        \\@ensures(n >= 0)
        \\@f(n: i64) -> i32:
        \\    n = add 1, 2
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(x)
        \\    return 0
    );
}

test "const-credit: sub of constants re-establishes ensures" {
    try expectOk(
        \\@ensures(n >= 0)
        \\@f(n: i64) -> i32:
        \\    n = sub 5, 3
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(x)
        \\    return 0
    );
}

test "const-credit: assignment from local constant re-establishes" {
    try expectOk(
        \\@ensures(n >= 0)
        \\@f(n: i64) -> i32:
        \\    t = 5
        \\    n = t
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(x)
        \\    return 0
    );
}

test "const-credit: store from local constant re-establishes" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    t = 5
        \\    store p+0, t
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "const-credit: arithmetic via local constant re-establishes" {
    try expectOk(
        \\@ensures(n >= 0)
        \\@f(n: i64) -> i32:
        \\    t = 2
        \\    n = add t, 3
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(x)
        \\    return 0
    );
}

test "const-credit: memset zero over width establishes zero" {
    try expectOk(
        \\@ensures(p >= 0 && p <= 0)
        \\@f(p: ptr) -> i32:
        \\    memset p, 0, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "const-credit: store value with as-type suffix credits" {
    try expectOk(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    store p+0, 1 as i64
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "const-credit: ret via local constant discharges ensures" {
    try expectOk(
        \\@ensures(ret >= 0)
        \\@f(n: i64) -> i64:
        \\    r = 3
        \\    return r
        \\
        \\@main(x: i64) -> i32:
        \\    r = call @f(1)
        \\    !r
        \\    return 0
    );
}

test "const-credit: disjoint positive offset store preserves subject" {
    try expectOk(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    store p+8, -1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "const-credit: short memset establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    memset p, 0, 4
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , 2101);
}

test "const-credit: overlapping offset store still taints E2108" {
    try expectTrap(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    store p+4, -1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , 2108);
}

test "const-credit: mutated intermediate establishes nothing E2101" {
    try expectTrap(
        \\@ensures(n >= 0)
        \\@f(n: i64, q: i64) -> i32:
        \\    t = 5
        \\    t = q
        \\    n = t
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(x, 7)
        \\    return 0
    , 2101);
}

test "const-credit: arithmetic with unknown operand traps E2101" {
    try expectTrap(
        \\@ensures(n >= 0)
        \\@f(n: i64, q: i64) -> i32:
        \\    n = add q, 1
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(x, 7)
        \\    return 0
    , 2101);
}

test "const-credit: memcpy destination establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: ptr) -> i32:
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

test "const-credit: sub to negative violates ensures E2101" {
    try expectTrap(
        \\@ensures(n >= 0)
        \\@f(n: i64) -> i32:
        \\    n = sub 0, 1
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(x)
        \\    return 0
    , 2101);
}
