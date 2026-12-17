// Probe for contract-memset-20261217: memset non-zero byte
// constant establishment (muse 59261, baseline 36577f34
// contract-memcpy-20261217). A memset with a non-zero byte
// established nothing (registered residual since
// contract-constcredit-20261217). Expansion, all values provable
// in scan order: `memset dst, <byte>, <len>` at destination
// offset +0 with a resolvable-constant byte and a
// resolvable-constant length covering the contract width
// establishes the byte repeated across the width (4 bytes i32,
// 8 bytes i64), signed-wrapped like the machine value it models.
// The byte operand truncates to its low 8 bits, as the
// llvm.memset intrinsic the SA primitive lowers to. A short
// length, an unknown byte, and a non-zero destination offset
// establish nothing and trap loudly; a memset establishing a
// value that falsifies the ensures taints exactly like a
// falsifying store.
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

fn runWidth(src: []const u8, width: cf.Width) !@import("reg_state_change.zig").VerifyResult {
    return runWidthFloor(src, width, 0);
}

fn runWidthFloor(src: []const u8, width: cf.Width, floor: i128) !@import("reg_state_change.zig").VerifyResult {
    const facts = [_]cf.Comparison{cmp(v("x"), .ge, k(floor))};
    const reqs = [_]cf.Comparison{cmp(v("x"), .ge, k(floor))};
    var flat = try @import("../flattener.zig").flatten(testing.allocator, src);
    defer flat.deinit(testing.allocator);
    return verifyWithOptions(testing.allocator, flat.instructions, flat.const_decls, .{ .jobs = 1, .contract_width = width, .contract_facts = &facts, .contract_requires = &reqs });
}

fn expectOk(src: []const u8) !void {
    var result = try runWidth(src, .i64);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectOkFloor(src: []const u8, width: cf.Width, floor: i128) !void {
    var result = try runWidthFloor(src, width, floor);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectOk32(src: []const u8) !void {
    var result = try runWidth(src, .i32);
    switch (result) {
        .ok => |*ok| ok.deinit(testing.allocator),
        .trap => return error.TestUnexpectedResult,
    }
}

fn expectTrap(src: []const u8, code: u32) !void {
    const result = try runWidth(src, .i64);
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, code), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

fn expectTrap32(src: []const u8, code: u32) !void {
    const result = try runWidth(src, .i32);
    switch (result) {
        .trap => |report| {
            try testing.expectEqual(trap.Trap.contract_unproven, report.trap);
            try testing.expectEqual(@as(?u32, code), report.trap_code);
        },
        .ok => return error.TestUnexpectedResult,
    }
}

test "memset-credit: byte 1 over i64 width establishes repeated byte" {
    try expectOk(
        \\@ensures(p >= 72340172838076673 && p <= 72340172838076673)
        \\@f(p: ptr) -> i32:
        \\    memset p, 1, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memset-credit: byte 127 over i64 width establishes repeated byte" {
    try expectOk(
        \\@ensures(p >= 9187201950435737471 && p <= 9187201950435737471)
        \\@f(p: ptr) -> i32:
        \\    memset p, 127, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memset-credit: byte -1 over i64 width establishes -1" {
    try expectOkFloor(
        \\@ensures(p >= -1 && p <= -1)
        \\@f(p: ptr) -> i32:
        \\    memset p, -1, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , .i64, -1);
}

test "memset-credit: byte 257 truncates to low 8 bits" {
    try expectOk(
        \\@ensures(p >= 72340172838076673 && p <= 72340172838076673)
        \\@f(p: ptr) -> i32:
        \\    memset p, 257, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memset-credit: byte via local constant establishes repeated byte" {
    try expectOk(
        \\@ensures(p >= 144680345676153346 && p <= 144680345676153346)
        \\@f(p: ptr) -> i32:
        \\    t = 2
        \\    memset p, t, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memset-credit: length via local constant credits" {
    try expectOk(
        \\@ensures(p >= 72340172838076673 && p <= 72340172838076673)
        \\@f(p: ptr) -> i32:
        \\    t = 8
        \\    memset p, 1, t
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memset-credit: byte 1 over i32 width establishes repeated byte" {
    try expectOk32(
        \\@ensures(p >= 16843009 && p <= 16843009)
        \\@f(p: ptr) -> i32:
        \\    memset p, 1, 4
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memset-credit: byte -1 over i32 width establishes -1" {
    try expectOkFloor(
        \\@ensures(p >= -1 && p <= -1)
        \\@f(p: ptr) -> i32:
        \\    memset p, -1, 4
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , .i32, -1);
}

test "memset-credit: length past i32 width still establishes" {
    try expectOk32(
        \\@ensures(p >= 16843009 && p <= 16843009)
        \\@f(p: ptr) -> i32:
        \\    memset p, 1, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    );
}

test "memset-credit: memcpy from memset non-zero source establishes" {
    try expectOk(
        \\@ensures(p >= 217020518514230019 && p <= 217020518514230019)
        \\@f(p: ptr, q: ptr) -> i32:
        \\    memset q, 3, 8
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

test "memset-credit: destination borrow alias credits root subject" {
    try expectOk(
        \\@ensures(n >= 72340172838076673 && n <= 72340172838076673)
        \\@f(n: i64) -> i32:
        \\    y = &n
        \\    memset y, 1, 8
        \\    !y
        \\    return 0
        \\
        \\@main(a: i64) -> i32:
        \\    call @f(a)
        \\    return 0
    );
}

test "memset-credit: short length establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    memset p, 1, 4
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , 2101);
}

test "memset-credit: short i32 length establishes nothing E2101" {
    try expectTrap32(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    memset p, 1, 3
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , 2101);
}

test "memset-credit: unknown byte establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr, q: i64) -> i32:
        \\    memset p, q, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64, y: i64) -> i32:
        \\    call @f(&x, y)
        \\    return 0
    , 2101);
}

test "memset-credit: destination offset establishes nothing E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    memset p+8, 1, 8
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , 2101);
}

test "memset-credit: falsifying byte on one arm traps E2101" {
    try expectTrap(
        \\@ensures(p >= 0)
        \\@f(p: ptr) -> i32:
        \\    cond = eq 1, 1
        \\    br cond -> L_A, L_B
        \\L_A:
        \\    memset p, -1, 8
        \\    jmp L_JOIN
        \\L_B:
        \\    store p+0, 1
        \\    jmp L_JOIN
        \\L_JOIN:
        \\    !cond
        \\    !p
        \\    return 0
        \\
        \\@main(x: i64) -> i32:
        \\    call @f(&x)
        \\    return 0
    , 2101);
}
