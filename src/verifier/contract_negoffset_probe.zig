// Probe for contract-negoffset-20261217: negative-offset
// conservative pricing implementation (muse 59340, baseline
// 883b8aa1 memset). A store/atomic_store at a positive offset at
// or past the subject width already preserves the subject
// (disjoint bytes, contract-constcredit-20261217), but a negative
// offset was never proven disjoint because the store width was
// not parsed, so it kept the conservative mutation treatment.
// Pricing: disjointness on the negative side is credited only
// when the store width is provable from an explicit `as <type>`
// suffix with a known byte width and the whole written interval
// ends strictly before offset +0 (offset + width < 0); an
// edge-touching interval (offset + width == 0), an overlapping
// interval, a missing `as` suffix (width unknown) and an unknown
// type name all keep the conservative mutation treatment. A
// disjoint negative-offset store neither establishes nor
// destroys: no credit, no invalidation/taint, and the pointee
// table entry survives, exactly like the positive side.
// memcpy/memmove/memset destinations at a disjoint negative
// offset are not in this face and still taint. Pricing note: the
// SA surface syntax has no negative-offset address form at all
// (parseAddress splits on '+' only and the layout offset parses
// as u64), so `store p-16, ...` is InvalidSyntax at the
// flattener and no frontend can emit it today; the credit below
// is verifier-level pricing for the raw_text form, exercised by
// flattening a legal placeholder store and rewriting that one
// instruction's raw_text, so the interval arithmetic is proven
// before any surface form exists. No syntax is added.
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

fn runMutated(src: []const u8, needle: []const u8, replacement: []const u8) !@import("reg_state_change.zig").VerifyResult {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(0))};
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    var replaced = false;
    for (flat.instructions) |*instruction| {
        if (std.mem.indexOf(u8, instruction.raw_text, needle) != null) {
            instruction.raw_text = replacement;
            replaced = true;
        }
    }
    try testing.expect(replaced);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, .{ .jobs = 1, .contract_width = .i64, .contract_facts = &facts, .contract_requires = &reqs });
}

fn expectOkMutated(src: []const u8, needle: []const u8, replacement: []const u8) !void {
    var result = try runMutated(src, needle, replacement);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectTrapMutated(src: []const u8, needle: []const u8, replacement: []const u8, code: u32) !void {
    const result = try runMutated(src, needle, replacement);
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, code), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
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

test "neg-offset: disjoint negative store with as i64 preserves subject" {
    try expectOkMutated(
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
    , "store p+8", "    store p-16, -1 as i64");
}

test "neg-offset: atomic_store negative form is forbidden syntax" {
    // The atomic layer re-parses the address (plus-only), so the
    // negative atomic_store form is rejected before contract
    // pricing can apply; registering, not expanding syntax.
    const result = try runMutated(
        \\@requires(p >= 0)
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    atomic_store p+8, -1
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , "atomic_store p+8", "    atomic_store p-16, -1 as i64");
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.forbidden_syntax, report.trap);
            try testing.expectEqual(@as(?u32, 1001), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

test "neg-offset: interval ending one byte before zero preserves" {
    try expectOkMutated(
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
    , "store p+8", "    store p-9, -1 as i64");
}

test "neg-offset: narrow as i32 width prices the interval" {
    try expectOkMutated(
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
    , "store p+8", "    store p-5, -1 as i32");
}

test "neg-offset: disjoint negative store keeps pointee proof" {
    try expectOkMutated(
        \\@ensures(p == 5)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    store q+0, 5
        \\    store q+8, -1
        \\    memcpy p, q, 8
        \\    !p
        \\    !q
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, &y)
        \\    return 0
    , "store q+8", "    store q-16, -1 as i64");
}

test "neg-offset: edge-touching interval still taints E2108" {
    try expectTrapMutated(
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
    , "store p+8", "    store p-8, -1 as i64", 2108);
}

test "neg-offset: overlapping negative interval still taints E2108" {
    try expectTrapMutated(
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
    , "store p+8", "    store p-4, -1 as i64", 2108);
}

test "neg-offset: missing as suffix width unknown still taints E2108" {
    try expectTrapMutated(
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
    , "store p+8", "    store p-16, -1", 2108);
}

test "neg-offset: wide as i128 interval reaching zero taints E2108" {
    try expectTrapMutated(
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
    , "store p+8", "    store p-16, -1 as i128", 2108);
}

test "neg-offset: memcpy negative destination still taints E2108" {
    try expectTrapMutated(
        \\@requires(p >= 0)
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
    , "memcpy p, q, 8", "    memcpy p-16, q, 8", 2108);
}

test "neg-offset: surface syntax has no negative address form" {
    try testing.expectError(error.InvalidSyntax, @import("../flattener.zig").flatten(testing.allocator,
        \\@f(p: ptr) -> i32:
        \\    store p-16, -1 as i64
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    ));
}
