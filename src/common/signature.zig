const std = @import("std");
pub const instr = @import("instruction.zig");
const upstream = @import("upstream_loc.zig");

pub const ParseError = error{
    OutOfMemory,
    InvalidFunctionSig,
    UnsupportedType,
};

pub const PrimType = enum(u8) {
    void,
    i1,
    i8,
    i16,
    i32,
    i64,
    u8,
    u16,
    u32,
    u64,
    f32,
    f64,
    ptr,
    blob_handle,
    v128,
};

pub const FallibleInfo = struct {
    return_cap: ?instr.CapPrefix,
    return_ty: PrimType,
};

pub const ParamSpec = struct {
    name: []const u8,
    ty: PrimType,
    cap: instr.CapPrefix,
    /// VERIFIER-BFULL: nominal wrapper type name, e.g. `Fd` in `fd: Fd(i32)`.
    /// `ty` is the underlying primitive (codegen only ever reads `ty`).
    /// A non-null nominal opts the parameter OUT of scalar status: the
    /// verifier treats it as owning even when `ty` is a scalar primitive.
    nominal: ?[]const u8 = null,
};

pub const FunctionSig = struct {
    id: u32,
    name: []const u8,
    params: []const ParamSpec,
    kind: FunctionKind,
    return_cap: ?instr.CapPrefix,
    return_ty: PrimType,
    /// VERIFIER-BFULL: nominal wrapper name for the return type, e.g. `Fd`
    /// in `-> Fd(i32)`. Same opt-out semantics as `ParamSpec.nominal`.
    return_nominal: ?[]const u8 = null,
    return_fallible: bool = false,
    entry_inst_idx: u32,
    is_ffi_wrapper: bool,
    /// Extern variadic batch: the declaration/definition header ended its
    /// parameter list with a trailing `...` marker (C variadic). The marker
    /// is not a ParamSpec; `params` holds only the fixed parameters.
    is_variadic: bool = false,
    upstream_file: ?[]const u8 = null,
    upstream_loc: ?upstream.UpstreamLoc = null,
    param_ids: []const u32 = &.{},
    reg_ids: []const u32 = &.{},
    llvm_name: ?[]const u8 = null,
    ignored: bool = false,
    should_panic: bool = false,

    pub fn deinit(self: *FunctionSig, allocator: std.mem.Allocator) void {
        for (self.params) |param| {
            allocator.free(param.name);
            if (param.nominal) |nominal| allocator.free(nominal);
        }
        allocator.free(self.params);
        if (self.param_ids.len != 0) allocator.free(self.param_ids);
        if (self.reg_ids.len != 0) allocator.free(self.reg_ids);
        if (self.upstream_loc) |loc| {
            if (self.upstream_file == null or loc.file.ptr != self.upstream_file.?.ptr) {
                allocator.free(loc.file);
            }
        }
        if (self.upstream_file) |file| allocator.free(file);
        if (self.llvm_name) |name| allocator.free(name);
        if (self.return_nominal) |nominal| allocator.free(nominal);
        allocator.free(self.name);
        self.* = undefined;
    }

    pub fn slotOf(self: FunctionSig, global_id: u32) ?u32 {
        for (self.reg_ids, 0..) |reg_id, idx| {
            if (reg_id == global_id) return @intCast(idx);
        }
        return null;
    }

    pub fn globalId(self: FunctionSig, slot: u32) u32 {
        return self.reg_ids[@intCast(slot)];
    }
};

pub const FunctionKind = enum(u8) {
    normal,
    ffi_wrapper,
    external,
    exported,
    test_func,
    // Appended last: SAB encodes the kind as a raw byte, so existing
    // values must not move. GPU-eligible function (SA @gpu kind).
    gpu,
};

pub const HeaderSpec = struct {
    prefix: []const u8,
    require_colon: bool,
};

pub fn isIdentStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_';
}

pub fn isIdentChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

pub fn parsePrimType(text: []const u8) ParseError!PrimType {
    const trimmed = std.mem.trim(u8, text, " \t\r");
    inline for ([_]struct { name: []const u8, ty: PrimType }{
        .{ .name = "void", .ty = .void },
        .{ .name = "i1", .ty = .i1 },
        .{ .name = "i8", .ty = .i8 },
        .{ .name = "i16", .ty = .i16 },
        .{ .name = "i32", .ty = .i32 },
        .{ .name = "i64", .ty = .i64 },
        .{ .name = "u8", .ty = .u8 },
        .{ .name = "u16", .ty = .u16 },
        .{ .name = "u32", .ty = .u32 },
        .{ .name = "u64", .ty = .u64 },
        .{ .name = "f32", .ty = .f32 },
        .{ .name = "f64", .ty = .f64 },
        .{ .name = "ptr", .ty = .ptr },
        .{ .name = "blob_handle", .ty = .blob_handle },
        .{ .name = "v128", .ty = .v128 },
        // DEF-CSVSOCK (psa-csvsock, Muse DM 30734): csv/socket
        // flattening rejected bare `string`/`bool` parameters with
        // UnsupportedType (trap 1004). SA strings are pointers and
        // bools are i1, so accept them as aliases: string -> ptr,
        // bool -> i1. This keeps the flattener from refusing
        // signatures that name these types directly.
        .{ .name = "string", .ty = .ptr },
        .{ .name = "bool", .ty = .i1 },
    }) |item| {
        if (std.mem.eql(u8, trimmed, item.name)) return item.ty;
    }
    return ParseError.UnsupportedType;
}

/// VERIFIER-BFULL: true when a primitive type carries no ownership
/// obligation — a pure value that may be freely copied and dropped.
/// `ptr` is deliberately NOT scalar here: a bare `ptr` parameter's
/// obligation is decided by its cap (`.raw` = no obligation, anything
/// else = owning, conservative). `blob_handle` is owning. `void` has
/// no register and is never scalar.
pub fn isScalarPrimType(ty: PrimType) bool {
    return switch (ty) {
        .i1, .i8, .i16, .i32, .i64, .u8, .u16, .u32, .u64, .f32, .f64, .v128 => true,
        .void, .ptr, .blob_handle => false,
    };
}

pub const NominalType = struct {
    ty: PrimType,
    /// Nominal wrapper name, or null for a bare primitive.
    nominal: ?[]const u8,
};

/// VERIFIER-BFULL: parse a type position that may carry a nominal
/// wrapper: `Fd(i32)` is the nominal type `Fd` over primitive `i32`.
/// A bare primitive parses as before with `nominal = null`. Anything
/// else is `UnsupportedType`. The caller owns the returned `nominal`
/// slice when non-null (it aliases `text`; duplicate it if the
/// caller's storage outlives the input).
pub fn parseNominalType(text: []const u8) ParseError!NominalType {
    const trimmed = std.mem.trim(u8, text, " \t\r");
    const open = std.mem.indexOfScalar(u8, trimmed, '(') orelse
        return .{ .ty = try parsePrimType(trimmed), .nominal = null };
    const name = std.mem.trim(u8, trimmed[0..open], " \t\r");
    if (name.len == 0 or !isIdentStart(name[0])) return ParseError.UnsupportedType;
    for (name[1..]) |c| {
        if (!isIdentChar(c)) return ParseError.UnsupportedType;
    }
    if (trimmed[trimmed.len - 1] != ')') return ParseError.UnsupportedType;
    const inner = std.mem.trim(u8, trimmed[open + 1 .. trimmed.len - 1], " \t\r");
    if (std.mem.indexOfScalar(u8, inner, '(') != null) return ParseError.UnsupportedType;
    return .{ .ty = try parsePrimType(inner), .nominal = name };
}

pub fn primTypeName(ty: PrimType) []const u8 {
    return switch (ty) {
        .void => "void",
        .i1 => "i1",
        .i8 => "i8",
        .i16 => "i16",
        .i32 => "i32",
        .i64 => "i64",
        .u8 => "u8",
        .u16 => "u16",
        .u32 => "u32",
        .u64 => "u64",
        .f32 => "f32",
        .f64 => "f64",
        .ptr => "ptr",
        .blob_handle => "blob_handle",
        .v128 => "v128",
    };
}

pub fn primTypeBits(ty: PrimType) u32 {
    return switch (ty) {
        .void => 0,
        .i1 => 1,
        .i8, .u8 => 8,
        .i16, .u16 => 16,
        .i32, .u32, .f32 => 32,
        .i64, .u64, .f64, .ptr, .blob_handle => 64,
        .v128 => 128,
    };
}

pub fn returnValueType(return_cap: ?instr.CapPrefix, return_ty: PrimType) PrimType {
    if (return_ty == .void) return .void;
    return switch (return_cap orelse .by_value) {
        .raw, .borrow => .ptr,
        .move, .by_value => return_ty,
    };
}

pub fn primTypeBytes(ty: PrimType) u32 {
    return switch (ty) {
        .void => 0,
        else => @max(@as(u32, 1), primTypeBits(ty) / 8),
    };
}

pub fn testLLVMName(allocator: std.mem.Allocator, id: u32) ![]const u8 {
    return try std.fmt.allocPrint(allocator, "_saasm_test_{d}", .{id});
}

pub fn primTypeFromTag(tag: u32) ?PrimType {
    if (tag > @intFromEnum(PrimType.v128)) return null;
    return @enumFromInt(tag);
}

pub fn parseOptionalCap(text: []const u8) struct { cap: ?instr.CapPrefix, rest: []const u8 } {
    const trimmed = std.mem.trim(u8, text, " \t\r");
    if (trimmed.len == 0) return .{ .cap = null, .rest = trimmed };
    return switch (trimmed[0]) {
        '&' => .{ .cap = .borrow, .rest = std.mem.trim(u8, trimmed[1..], " \t\r") },
        '^' => .{ .cap = .move, .rest = std.mem.trim(u8, trimmed[1..], " \t\r") },
        '*' => .{ .cap = .raw, .rest = std.mem.trim(u8, trimmed[1..], " \t\r") },
        else => .{ .cap = null, .rest = trimmed },
    };
}

pub fn displayName(kind: FunctionKind, name: []const u8) []const u8 {
    if (kind != .test_func) return name;
    if (name.len >= 2 and name[0] == '"' and name[name.len - 1] == '"') {
        return name[1 .. name.len - 1];
    }
    return name;
}

fn parseParam(allocator: std.mem.Allocator, fragment: []const u8) ParseError!ParamSpec {
    const trimmed = std.mem.trim(u8, fragment, " \t\r");
    if (trimmed.len == 0) return ParseError.InvalidFunctionSig;

    const cap_split = parseOptionalCap(trimmed);
    const body = cap_split.rest;
    const colon = std.mem.indexOfScalar(u8, body, ':') orelse return ParseError.InvalidFunctionSig;
    const name = std.mem.trim(u8, body[0..colon], " \t\r");
    const ty_text = std.mem.trim(u8, body[colon + 1 ..], " \t\r");
    if (name.len == 0 or ty_text.len == 0) return ParseError.InvalidFunctionSig;
    if (!isIdentStart(name[0])) return ParseError.InvalidFunctionSig;
    for (name[1..]) |c| {
        if (!isIdentChar(c)) return ParseError.InvalidFunctionSig;
    }

    const parsed_ty = try parseNominalType(ty_text);

    return .{
        .name = try allocator.dupe(u8, name),
        .ty = parsed_ty.ty,
        .cap = cap_split.cap orelse .by_value,
        .nominal = if (parsed_ty.nominal) |nominal| try allocator.dupe(u8, nominal) else null,
    };
}

const ParamList = struct {
    params: []const ParamSpec,
    is_variadic: bool,
};

/// Parse a comma-separated SA parameter list. A final fragment that is
/// exactly `...` marks the signature variadic (C-style) and is consumed
/// rather than returned as a parameter. `...` anywhere else, or with no
/// fixed parameter before it, is an InvalidFunctionSig.
pub fn parseParamList(allocator: std.mem.Allocator, params_text: []const u8) ParseError!ParamList {
    var param_list = std.array_list.Managed(ParamSpec).init(allocator);
    errdefer {
        for (param_list.items) |param| {
            allocator.free(param.name);
            if (param.nominal) |nominal| allocator.free(nominal);
        }
        param_list.deinit();
    }

    var is_variadic = false;
    if (params_text.len != 0) {
        var iterator = std.mem.splitScalar(u8, params_text, ',');
        while (iterator.next()) |fragment| {
            const trimmed = std.mem.trim(u8, fragment, " \t\r");
            if (std.mem.eql(u8, trimmed, "...")) {
                if (iterator.rest().len != 0) return ParseError.InvalidFunctionSig;
                if (param_list.items.len == 0) return ParseError.InvalidFunctionSig;
                is_variadic = true;
                break;
            }
            try param_list.append(try parseParam(allocator, fragment));
        }
    }

    return .{ .params = try param_list.toOwnedSlice(), .is_variadic = is_variadic };
}

const TestModifiers = struct {
    ignored: bool = false,
    should_panic: bool = false,
    rest: []const u8,
};

pub fn parseTestModifiers(text: []const u8) ParseError!TestModifiers {
    var rest = std.mem.trimStart(u8, text, " \t");
    var ignored = false;
    var should_panic = false;

    while (rest.len != 0 and rest[0] != '"') {
        const token_end = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
        const token = rest[0..token_end];
        if (std.mem.eql(u8, token, "ignored")) {
            if (ignored) return ParseError.InvalidFunctionSig;
            ignored = true;
        } else if (std.mem.eql(u8, token, "should_panic")) {
            if (should_panic) return ParseError.InvalidFunctionSig;
            should_panic = true;
        } else {
            return ParseError.InvalidFunctionSig;
        }
        rest = std.mem.trimStart(u8, rest[token_end..], " \t");
    }

    return .{
        .ignored = ignored,
        .should_panic = should_panic,
        .rest = rest,
    };
}

/// VERIFIER-BFULL: find the `)` matching the `(` at `open`, by depth.
/// Returns null when unbalanced. Needed for nominal types: `Fd(i32)`
/// nests parens inside the parameter list and the return type, so the
/// last `)` in the line is no longer the parameter-list close.
fn findMatchingClose(text: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    for (text[open..], open..) |c, idx| {
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            depth -= 1;
            if (depth == 0) return idx;
        }
    }
    return null;
}

pub fn parseFunctionSig(
    allocator: std.mem.Allocator,
    text: []const u8,
    id: u32,
    entry_inst_idx: u32,
) ParseError!FunctionSig {
    const trimmed = std.mem.trim(u8, text, " \t\r");
    if (trimmed.len < 3 or trimmed[0] != '@' or trimmed[trimmed.len - 1] != ':') {
        return ParseError.InvalidFunctionSig;
    }

    const body = trimmed[1 .. trimmed.len - 1];
    const open = std.mem.indexOfScalar(u8, body, '(') orelse return ParseError.InvalidFunctionSig;
    const close = findMatchingClose(body, open) orelse return ParseError.InvalidFunctionSig;
    if (close <= open) return ParseError.InvalidFunctionSig;

    const name_text = std.mem.trim(u8, body[0..open], " \t\r");
    if (name_text.len == 0 or !isIdentStart(name_text[0])) return ParseError.InvalidFunctionSig;
    for (name_text[1..]) |c| {
        if (!isIdentChar(c)) return ParseError.InvalidFunctionSig;
    }

    const params_text = std.mem.trim(u8, body[open + 1 .. close], " \t\r");
    var tail = std.mem.trim(u8, body[close + 1 ..], " \t\r");

    var return_cap: ?instr.CapPrefix = null;
    var return_ty: PrimType = .void;
    var return_nominal: ?[]const u8 = null;
    var return_fallible = false;
    if (tail.len != 0) {
        if (!std.mem.startsWith(u8, tail, "->")) return ParseError.InvalidFunctionSig;
        var return_text = std.mem.trim(u8, tail[2..], " \t\r");
        if (return_text.len == 0) return ParseError.InvalidFunctionSig;
        if (return_text[return_text.len - 1] == '!') {
            return_fallible = true;
            return_text = std.mem.trimEnd(u8, return_text[0 .. return_text.len - 1], " \t\r");
            if (return_text.len == 0) return ParseError.InvalidFunctionSig;
        }
        const cap_split = parseOptionalCap(return_text);
        return_cap = cap_split.cap;
        const ty_text = std.mem.trimStart(u8, cap_split.rest, " \t\r");
        if (ty_text.len == 0) return ParseError.InvalidFunctionSig;
        if (ty_text.len != 0 and (ty_text[0] == '*' or ty_text[0] == '&' or ty_text[0] == '^')) {
            return_ty = .ptr;
        } else {
            const parsed_ty = try parseNominalType(ty_text);
            return_ty = parsed_ty.ty;
            return_nominal = if (parsed_ty.nominal) |nominal| try allocator.dupe(u8, nominal) else null;
        }
    }
    errdefer if (return_nominal) |nominal| allocator.free(nominal);

    const parsed_params = try parseParamList(allocator, params_text);
    errdefer {
        for (parsed_params.params) |param| {
            allocator.free(param.name);
            if (param.nominal) |nominal| allocator.free(nominal);
        }
        allocator.free(parsed_params.params);
    }

    const name = try allocator.dupe(u8, name_text);
    errdefer allocator.free(name);

    return .{
        .id = id,
        .name = name,
        .params = parsed_params.params,
        .kind = .normal,
        .return_cap = return_cap,
        .return_ty = return_ty,
        .return_nominal = return_nominal,
        .return_fallible = return_fallible,
        .entry_inst_idx = entry_inst_idx,
        .is_ffi_wrapper = false,
        .is_variadic = parsed_params.is_variadic,
        .upstream_file = null,
        .upstream_loc = null,
    };
}

pub fn parseFunctionHeader(
    allocator: std.mem.Allocator,
    text: []const u8,
    id: u32,
    entry_inst_idx: u32,
    kind: FunctionKind,
) ParseError!FunctionSig {
    const trimmed = std.mem.trim(u8, text, " \t\r");
    if (trimmed.len == 0) return ParseError.InvalidFunctionSig;

    const spec: HeaderSpec = switch (kind) {
        .normal => .{ .prefix = "@", .require_colon = true },
        .ffi_wrapper => .{ .prefix = "@ffi_wrapper", .require_colon = true },
        .external => .{ .prefix = "@extern", .require_colon = false },
        .exported => .{ .prefix = "@export", .require_colon = true },
        .test_func => .{ .prefix = "@test", .require_colon = true },
        .gpu => .{ .prefix = "@gpu", .require_colon = true },
    };

    if (!std.mem.startsWith(u8, trimmed, spec.prefix)) return ParseError.InvalidFunctionSig;
    if (spec.require_colon and trimmed[trimmed.len - 1] != ':') return ParseError.InvalidFunctionSig;

    var body = if (spec.require_colon)
        trimmed[spec.prefix.len .. trimmed.len - 1]
    else
        std.mem.trimEnd(u8, trimmed[spec.prefix.len..], " :\t\r");

    var ignored = false;
    var should_panic = false;
    if (kind == .test_func) {
        const modifiers = try parseTestModifiers(body);
        body = modifiers.rest;
        ignored = modifiers.ignored;
        should_panic = modifiers.should_panic;
    }

    const after_name = std.mem.trimStart(u8, body, " \t");
    const open = std.mem.indexOfScalar(u8, after_name, '(') orelse return ParseError.InvalidFunctionSig;
    const close = findMatchingClose(after_name, open) orelse return ParseError.InvalidFunctionSig;
    if (close <= open) return ParseError.InvalidFunctionSig;

    const name_text = std.mem.trim(u8, after_name[0..open], " \t\r");
    if (name_text.len == 0) return ParseError.InvalidFunctionSig;

    // For @test functions, allow string literals as names
    if (kind == .test_func) {
        if (name_text[0] != '"') return ParseError.InvalidFunctionSig;
        const end_quote = std.mem.indexOfScalarPos(u8, name_text, 1, '"') orelse return ParseError.InvalidFunctionSig;
        if (end_quote != name_text.len - 1) return ParseError.InvalidFunctionSig;
    } else {
        if (!isIdentStart(name_text[0])) return ParseError.InvalidFunctionSig;
        for (name_text[1..]) |c| {
            if (!isIdentChar(c)) return ParseError.InvalidFunctionSig;
        }
    }

    const params_text = std.mem.trim(u8, after_name[open + 1 .. close], " \t\r");
    var tail = std.mem.trim(u8, after_name[close + 1 ..], " \t\r");

    var return_cap: ?instr.CapPrefix = null;
    var return_ty: PrimType = .void;
    var return_nominal: ?[]const u8 = null;
    var return_fallible = false;
    if (tail.len != 0) {
        if (!std.mem.startsWith(u8, tail, "->")) return ParseError.InvalidFunctionSig;
        var return_text = std.mem.trim(u8, tail[2..], " \t\r");
        if (return_text.len == 0) return ParseError.InvalidFunctionSig;
        if (return_text[return_text.len - 1] == '!') {
            return_fallible = true;
            return_text = std.mem.trimEnd(u8, return_text[0 .. return_text.len - 1], " \t\r");
            if (return_text.len == 0) return ParseError.InvalidFunctionSig;
        }
        const cap_split = parseOptionalCap(return_text);
        return_cap = cap_split.cap;
        const ty_text = std.mem.trimStart(u8, cap_split.rest, " \t\r");
        if (ty_text.len == 0) return ParseError.InvalidFunctionSig;
        if (ty_text.len != 0 and (ty_text[0] == '*' or ty_text[0] == '&' or ty_text[0] == '^')) {
            return_ty = .ptr;
        } else {
            const parsed_ty = try parseNominalType(ty_text);
            return_ty = parsed_ty.ty;
            return_nominal = if (parsed_ty.nominal) |nominal| try allocator.dupe(u8, nominal) else null;
        }
    }
    errdefer if (return_nominal) |nominal| allocator.free(nominal);

    const parsed_params = try parseParamList(allocator, params_text);
    errdefer {
        for (parsed_params.params) |param| {
            allocator.free(param.name);
            if (param.nominal) |nominal| allocator.free(nominal);
        }
        allocator.free(parsed_params.params);
    }

    const name = try allocator.dupe(u8, name_text);
    errdefer allocator.free(name);
    const params = parsed_params.params;
    const llvm_name = if (kind == .test_func) try testLLVMName(allocator, id) else null;

    return .{
        .id = id,
        .name = name,
        .params = params,
        .kind = kind,
        .return_cap = return_cap,
        .return_ty = return_ty,
        .return_nominal = return_nominal,
        .return_fallible = return_fallible,
        .entry_inst_idx = entry_inst_idx,
        .is_ffi_wrapper = kind == .ffi_wrapper,
        .is_variadic = parsed_params.is_variadic,
        .upstream_file = null,
        .upstream_loc = null,
        .llvm_name = llvm_name,
        .ignored = ignored,
        .should_panic = should_panic,
    };
}

test "parse variadic extern header carries flag and fixed params only" {
    var sig = try parseFunctionHeader(std.testing.allocator, "@extern printf(fmt: ptr, ...) -> i32", 3, 0, .external);
    defer sig.deinit(std.testing.allocator);
    try std.testing.expect(sig.is_variadic);
    try std.testing.expectEqual(@as(usize, 1), sig.params.len);
    try std.testing.expectEqualStrings("fmt", sig.params[0].name);
    try std.testing.expectEqual(PrimType.i32, sig.return_ty);
}

test "parse variadic definition header" {
    var sig = try parseFunctionHeader(std.testing.allocator, "@sum(n: i32, ...) -> i32:", 4, 0, .normal);
    defer sig.deinit(std.testing.allocator);
    try std.testing.expect(sig.is_variadic);
    try std.testing.expectEqual(@as(usize, 1), sig.params.len);
}

test "variadic marker must be last and needs a fixed param" {
    try std.testing.expectError(ParseError.InvalidFunctionSig, parseFunctionHeader(std.testing.allocator, "@extern bad(..., x: i32) -> i32", 5, 0, .external));
    try std.testing.expectError(ParseError.InvalidFunctionSig, parseFunctionHeader(std.testing.allocator, "@extern bad(...) -> i32", 6, 0, .external));
    try std.testing.expectError(ParseError.InvalidFunctionSig, parseFunctionHeader(std.testing.allocator, "@extern bad(x: i32, ..., y: i32) -> i32", 7, 0, .external));
}

test "function signature carries prefix and params" {
    const params = [_]ParamSpec{
        .{ .name = "x", .ty = .i32, .cap = .borrow },
    };
    const sig = FunctionSig{
        .id = 1,
        .name = "main",
        .params = params[0..],
        .kind = .normal,
        .return_cap = .move,
        .return_ty = .i32,
        .return_fallible = true,
        .entry_inst_idx = 0,
        .is_ffi_wrapper = false,
        .upstream_file = "main.rs",
        .upstream_loc = .{ .file = "main.rs", .line = 1, .col = 1 },
        .param_ids = &.{},
        .reg_ids = &.{},
    };
    try std.testing.expectEqual(@as(u32, 1), sig.id);
    try std.testing.expectEqualStrings("main", sig.name);
    try std.testing.expectEqual(@as(usize, 1), sig.params.len);
    try std.testing.expectEqual(instr.CapPrefix.move, sig.return_cap.?);
    try std.testing.expect(sig.return_fallible);
}

test "parse function signature with params and return cap" {
    var sig = try parseFunctionSig(std.testing.allocator, "@sum(^lhs: i32, rhs: i32) -> ^i32!:", 7, 3);
    defer sig.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(u32, 7), sig.id);
    try std.testing.expectEqualStrings("sum", sig.name);
    try std.testing.expectEqual(@as(usize, 2), sig.params.len);
    try std.testing.expectEqual(instr.CapPrefix.move, sig.params[0].cap);
    try std.testing.expectEqual(PrimType.i32, sig.params[0].ty);
    try std.testing.expectEqual(instr.CapPrefix.by_value, sig.params[1].cap);
    try std.testing.expectEqual(instr.CapPrefix.move, sig.return_cap.?);
    try std.testing.expectEqual(PrimType.i32, sig.return_ty);
    try std.testing.expect(sig.return_fallible);
}

test "parse function headers cover all declaration kinds" {
    const cases = [_]struct {
        kind: FunctionKind,
        text: []const u8,
        name: []const u8,
        is_ffi_wrapper: bool,
        return_cap: ?instr.CapPrefix,
        return_ty: PrimType,
        return_fallible: bool,
        param_count: usize,
    }{
        .{
            .kind = .normal,
            .text = "@main() -> i32:",
            .name = "main",
            .is_ffi_wrapper = false,
            .return_cap = null,
            .return_ty = .i32,
            .return_fallible = false,
            .param_count = 0,
        },
        .{
            .kind = .ffi_wrapper,
            .text = "@ffi_wrapper bridge(*raw: ptr) -> ^ptr!:",
            .name = "bridge",
            .is_ffi_wrapper = true,
            .return_cap = .move,
            .return_ty = .ptr,
            .return_fallible = true,
            .param_count = 1,
        },
        .{
            .kind = .external,
            .text = "@extern memcpy(*dst: ptr, *src: ptr, len: u64) -> i32",
            .name = "memcpy",
            .is_ffi_wrapper = false,
            .return_cap = null,
            .return_ty = .i32,
            .return_fallible = false,
            .param_count = 3,
        },
        .{
            .kind = .exported,
            .text = "@export simd(v: v128) -> v128:",
            .name = "simd",
            .is_ffi_wrapper = false,
            .return_cap = null,
            .return_ty = .v128,
            .return_fallible = false,
            .param_count = 1,
        },
    };

    for (cases, 0..) |case, idx| {
        var parsed = try parseFunctionHeader(std.testing.allocator, case.text, @intCast(idx), @intCast(idx * 10), case.kind);
        defer parsed.deinit(std.testing.allocator);

        try std.testing.expectEqual(@as(u32, @intCast(idx)), parsed.id);
        try std.testing.expectEqual(case.kind, parsed.kind);
        try std.testing.expectEqual(case.is_ffi_wrapper, parsed.is_ffi_wrapper);
        try std.testing.expectEqual(case.return_cap, parsed.return_cap);
        try std.testing.expectEqual(case.return_ty, parsed.return_ty);
        try std.testing.expectEqual(case.return_fallible, parsed.return_fallible);
        try std.testing.expectEqual(case.param_count, parsed.params.len);
        try std.testing.expectEqualStrings(case.name, parsed.name);
    }
}

test "prim types accept all supported literals including v128" {
    const cases = [_]struct {
        text: []const u8,
        ty: PrimType,
    }{
        .{ .text = "void", .ty = .void },
        .{ .text = "i1", .ty = .i1 },
        .{ .text = "i8", .ty = .i8 },
        .{ .text = "i16", .ty = .i16 },
        .{ .text = "i32", .ty = .i32 },
        .{ .text = "i64", .ty = .i64 },
        .{ .text = "u8", .ty = .u8 },
        .{ .text = "u16", .ty = .u16 },
        .{ .text = "u32", .ty = .u32 },
        .{ .text = "u64", .ty = .u64 },
        .{ .text = "f32", .ty = .f32 },
        .{ .text = "f64", .ty = .f64 },
        .{ .text = "ptr", .ty = .ptr },
        .{ .text = "v128", .ty = .v128 },
    };

    for (cases) |case| {
        try std.testing.expectEqual(case.ty, try parsePrimType(case.text));
        try std.testing.expectEqualStrings(case.text, primTypeName(case.ty));
    }
}

const TypeCase = struct {
    name: []const u8,
    ty: PrimType,
};

const all_type_cases = [_]TypeCase{
    .{ .name = "void", .ty = .void },
    .{ .name = "i1", .ty = .i1 },
    .{ .name = "i8", .ty = .i8 },
    .{ .name = "i16", .ty = .i16 },
    .{ .name = "i32", .ty = .i32 },
    .{ .name = "i64", .ty = .i64 },
    .{ .name = "u8", .ty = .u8 },
    .{ .name = "u16", .ty = .u16 },
    .{ .name = "u32", .ty = .u32 },
    .{ .name = "u64", .ty = .u64 },
    .{ .name = "f32", .ty = .f32 },
    .{ .name = "f64", .ty = .f64 },
    .{ .name = "ptr", .ty = .ptr },
    .{ .name = "v128", .ty = .v128 },
};

const nonvoid_type_cases = [_]TypeCase{
    .{ .name = "i1", .ty = .i1 },
    .{ .name = "i8", .ty = .i8 },
    .{ .name = "i16", .ty = .i16 },
    .{ .name = "i32", .ty = .i32 },
    .{ .name = "i64", .ty = .i64 },
    .{ .name = "u8", .ty = .u8 },
    .{ .name = "u16", .ty = .u16 },
    .{ .name = "u32", .ty = .u32 },
    .{ .name = "u64", .ty = .u64 },
    .{ .name = "f32", .ty = .f32 },
    .{ .name = "f64", .ty = .f64 },
    .{ .name = "ptr", .ty = .ptr },
    .{ .name = "v128", .ty = .v128 },
};

pub fn capText(prefix: instr.CapPrefix) []const u8 {
    return switch (prefix) {
        .by_value => "",
        .borrow => "&",
        .move => "^",
        .raw => "*",
    };
}

pub fn writeFunctionHeader(writer: anytype, sig: FunctionSig) !void {
    switch (sig.kind) {
        .normal => try writer.writeAll("@"),
        .ffi_wrapper => try writer.writeAll("@ffi_wrapper "),
        .external => try writer.writeAll("@extern "),
        .exported => try writer.writeAll("@export "),
        .gpu => try writer.writeAll("@gpu "),
        .test_func => {
            try writer.writeAll("@test ");
            if (sig.ignored) try writer.writeAll("ignored ");
            if (sig.should_panic) try writer.writeAll("should_panic ");
        },
    }
    if (sig.kind == .test_func and sig.name.len != 0 and sig.name[0] == '"') {
        try writer.writeAll(sig.name);
    } else {
        try writer.writeAll(sig.name);
    }
    try writer.writeByte('(');
    for (sig.params, 0..) |param, idx| {
        if (idx != 0) try writer.writeAll(", ");
        if (param.cap != .by_value) try writer.writeAll(capText(param.cap));
        try writer.print("{s}: {s}", .{ param.name, primTypeName(param.ty) });
    }
    // Extern variadic batch: the trailing marker is part of the shared
    // declaration surface; dropping it here would silently de-variadise
    // any signature that round-trips through its text form (the SAB
    // reader synthesises decl raw_text with this writer and the
    // verifier re-parses it).
    if (sig.is_variadic) {
        if (sig.params.len != 0) try writer.writeAll(", ");
        try writer.writeAll("...");
    }
    try writer.writeByte(')');
    if (sig.return_ty != .void) {
        try writer.writeAll(" -> ");
        if (sig.return_cap) |cap| try writer.writeAll(capText(cap));
        try writer.writeAll(primTypeName(sig.return_ty));
        if (sig.return_fallible) try writer.writeByte('!');
    }
    if (sig.kind != .external) try writer.writeByte(':');
}

pub fn expectSigEqual(expected: FunctionSig, actual: FunctionSig) !void {
    try std.testing.expectEqual(expected.id, actual.id);
    try std.testing.expectEqual(expected.kind, actual.kind);
    try std.testing.expectEqual(expected.return_cap, actual.return_cap);
    try std.testing.expectEqual(expected.return_ty, actual.return_ty);
    try std.testing.expectEqual(expected.return_fallible, actual.return_fallible);
    try std.testing.expectEqual(expected.entry_inst_idx, actual.entry_inst_idx);
    try std.testing.expectEqual(expected.is_ffi_wrapper, actual.is_ffi_wrapper);
    try std.testing.expectEqualSlices(u32, expected.param_ids, actual.param_ids);
    try std.testing.expectEqualSlices(u32, expected.reg_ids, actual.reg_ids);
    try std.testing.expectEqual(expected.ignored, actual.ignored);
    try std.testing.expectEqual(expected.should_panic, actual.should_panic);
    try std.testing.expectEqual(expected.is_variadic, actual.is_variadic);
    try std.testing.expectEqualStrings(expected.name, actual.name);
    try std.testing.expectEqual(expected.params.len, actual.params.len);
    for (expected.params, actual.params) |lhs, rhs| {
        try std.testing.expectEqual(lhs.ty, rhs.ty);
        try std.testing.expectEqual(lhs.cap, rhs.cap);
        try std.testing.expectEqualStrings(lhs.name, rhs.name);
    }
}

test "function signature parsing is deterministic across random headers" {
    var prng = std.Random.DefaultPrng.init(0x5A5A_4111);
    const random = prng.random();
    const kinds = [_]FunctionKind{ .normal, .ffi_wrapper, .external, .exported };
    const caps = [_]instr.CapPrefix{ .by_value, .borrow, .move, .raw };

    for (0..64) |idx| {
        const kind = kinds[random.intRangeLessThan(usize, 0, kinds.len)];
        const param_count = random.intRangeAtMost(usize, 0, 3);
        const include_return = random.boolean();
        const return_fallible = include_return and random.boolean();
        var return_case = all_type_cases[random.intRangeLessThan(usize, 0, all_type_cases.len)];
        if (return_fallible and return_case.ty == .void) {
            return_case = nonvoid_type_cases[random.intRangeLessThan(usize, 0, nonvoid_type_cases.len)];
        }
        const return_cap = if (include_return and return_case.ty != .void and random.boolean())
            caps[random.intRangeLessThan(usize, 0, caps.len)]
        else
            instr.CapPrefix.by_value;

        var buf: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer buf.deinit();
        var expected = FunctionSig{
            .id = @intCast(idx),
            .name = try std.fmt.allocPrint(std.testing.allocator, "f_{d}", .{idx}),
            .params = &.{},
            .kind = kind,
            .return_cap = if (include_return and return_case.ty != .void) return_cap else null,
            .return_ty = if (include_return) return_case.ty else .void,
            .return_fallible = include_return and return_fallible,
            .entry_inst_idx = @intCast(idx * 10),
            .is_ffi_wrapper = kind == .ffi_wrapper,
            .upstream_file = null,
            .upstream_loc = null,
        };
        defer std.testing.allocator.free(expected.name);
        const param_buf = try std.testing.allocator.alloc(ParamSpec, param_count);
        defer std.testing.allocator.free(param_buf);
        expected.params = param_buf;
        for (0..param_count) |pidx| {
            const param_cap = caps[random.intRangeLessThan(usize, 0, caps.len)];
            const param_ty = nonvoid_type_cases[random.intRangeLessThan(usize, 0, nonvoid_type_cases.len)];
            param_buf[pidx] = .{
                .name = try std.fmt.allocPrint(std.testing.allocator, "p{d}", .{pidx}),
                .ty = param_ty.ty,
                .cap = param_cap,
            };
        }
        try writeFunctionHeader(&buf.writer, expected);
        for (param_buf) |param| {
            std.testing.allocator.free(param.name);
        }

        var first = try parseFunctionHeader(std.testing.allocator, buf.writer.buffered(), @intCast(idx), @intCast(idx * 10), kind);
        defer first.deinit(std.testing.allocator);
        var second = try parseFunctionHeader(std.testing.allocator, buf.writer.buffered(), @intCast(idx), @intCast(idx * 10), kind);
        defer second.deinit(std.testing.allocator);

        try expectSigEqual(first, second);
    }
}

test "test signatures receive stable internal llvm names" {
    const name = try testLLVMName(std.testing.allocator, 7);
    defer std.testing.allocator.free(name);
    try std.testing.expectEqualStrings("_saasm_test_7", name);
}

test "test signatures parse ignored and should_panic modifiers" {
    var sig = try parseFunctionHeader(
        std.testing.allocator,
        "@test ignored should_panic \"panic path\"():",
        9,
        90,
        .test_func,
    );
    defer sig.deinit(std.testing.allocator);

    try std.testing.expect(sig.ignored);
    try std.testing.expect(sig.should_panic);
    try std.testing.expectEqualStrings("\"panic path\"", sig.name);
    try std.testing.expectEqualStrings("panic path", displayName(sig.kind, sig.name));
    try std.testing.expectEqualStrings("_saasm_test_9", sig.llvm_name.?);
}

test "type literal PBT accepts supported names and rejects near misses" {
    var prng = std.Random.DefaultPrng.init(0x5A5A_4112);
    const random = prng.random();

    for (0..96) |idx| {
        const chosen = all_type_cases[random.intRangeLessThan(usize, 0, all_type_cases.len)];
        const padded = try std.fmt.allocPrint(std.testing.allocator, " \t{s}\r ", .{chosen.name});
        defer std.testing.allocator.free(padded);
        try std.testing.expectEqual(chosen.ty, try parsePrimType(padded));

        const invalid = switch (idx % 3) {
            0 => try std.fmt.allocPrint(std.testing.allocator, "{s}_x", .{chosen.name}),
            1 => try std.fmt.allocPrint(std.testing.allocator, "{s}{d}", .{ chosen.name, idx }),
            else => try std.fmt.allocPrint(std.testing.allocator, "x_{s}", .{chosen.name}),
        };
        defer std.testing.allocator.free(invalid);
        try std.testing.expectError(ParseError.UnsupportedType, parsePrimType(invalid));
    }
}

test "verifier-bfull: scalar primitive classification" {
    for ([_]PrimType{ .i1, .i8, .i16, .i32, .i64, .u8, .u16, .u32, .u64, .f32, .f64, .v128 }) |ty| {
        try std.testing.expect(isScalarPrimType(ty));
    }
    for ([_]PrimType{ .void, .ptr, .blob_handle }) |ty| {
        try std.testing.expect(!isScalarPrimType(ty));
    }
}

test "verifier-bfull: nominal wrapper type in param and return positions" {
    var sig = try parseFunctionHeader(std.testing.allocator, "@open_fd(fd: Fd(i32)) -> Fd(i32):", 11, 0, .normal);
    defer sig.deinit(std.testing.allocator);
    try std.testing.expectEqual(PrimType.i32, sig.params[0].ty);
    try std.testing.expectEqualStrings("Fd", sig.params[0].nominal.?);
    try std.testing.expectEqual(PrimType.i32, sig.return_ty);
    try std.testing.expectEqualStrings("Fd", sig.return_nominal.?);

    var plain = try parseFunctionHeader(std.testing.allocator, "@double(x: u64) -> u64:", 12, 0, .normal);
    defer plain.deinit(std.testing.allocator);
    try std.testing.expectEqual(PrimType.u64, plain.params[0].ty);
    try std.testing.expect(plain.params[0].nominal == null);
    try std.testing.expect(plain.return_nominal == null);

    try std.testing.expectError(ParseError.UnsupportedType, parseFunctionHeader(std.testing.allocator, "@bad(x: Fd(i33)) -> i32:", 13, 0, .normal));
    try std.testing.expectError(ParseError.UnsupportedType, parseFunctionHeader(std.testing.allocator, "@bad(x: 9Fd(i32)) -> i32:", 14, 0, .normal));
    try std.testing.expectError(ParseError.InvalidFunctionSig, parseFunctionHeader(std.testing.allocator, "@bad(x: Fd(i32)) -> i32", 15, 0, .normal));
}

test "csvsock: string and bool parse as ptr and i1 aliases" {
    try std.testing.expectEqual(PrimType.ptr, try parsePrimType("string"));
    try std.testing.expectEqual(PrimType.i1, try parsePrimType("bool"));
    var sig = try parseFunctionHeader(std.testing.allocator, "@bad_token(s: string, b: bool) -> i32:", 16, 0, .normal);
    defer sig.deinit(std.testing.allocator);
    try std.testing.expectEqual(PrimType.ptr, sig.params[0].ty);
    try std.testing.expectEqual(PrimType.i1, sig.params[1].ty);
}
