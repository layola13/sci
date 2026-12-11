//! SA2 expander — formal toolchain component (promoted from
//! experiments/sa2/expand.zig in segment 18). Pure text expansion: `.sa2` in,
//! `.sa` out, no new semantics. The CLI `main` and the import-time hook in
//! src/sa2/import_cache.zig share the same `expandSource` core.
//!
//! Layers: phase 1 if/else + loops + phase 2 scope-exit auto-!
//! + phase 3 integer expressions + phase 4 ternary expressions.
//!
//! Reads .sa2 text and writes .sa text. Everything except structured
//! `if <cond> { ... } [else { ... }]`, `while <cond> { ... }`,
//! `for <cond> { ... }`, `break`, `continue`, integer expressions and
//! `cond ? a : b` is passed through verbatim. No type inference, no closures,
//! no new semantics. `while` and `for` share one expansion:
//! labels + `br` + `jmp`.
//!
//! Phase 5 (segment 25) adds string literal sugar: a bare `"..."` assignment
//! RHS lowers to the hand-written c07 shape (native `utf8:` constant + a
//! `Slice_SIZE` record + `Slice_ptr`/`Slice_len` stores), and `<name>.len` /
//! `<name>.ptr` lower to the corresponding field loads. The receiver must be
//! bound to a literal by an earlier construction; no type inference and no
//! format-chain sugar. See SA2-DESIGN.md §66-70.
//!
//! Phase 6 (segment 27) adds Vec method sugar: an explicit `vec NAME ELEM`
//! declaration (i64 or an already-declared struct) binds a Vec name; methods
//! on a value constructed by `NAME.new()` lower to the c06 handwritten
//! sa_vec_* / Vec_ptr / ptr_add / load / store protocol. An undeclared
//! receiver is a loud boundary — no type inference, no ownership tracking.
//! See SA2-DESIGN.md §72-76.
//!
//! Phase 7 (segment 28) adds struct field dot access: whole-RHS `p.x` and
//! bare-statement `p.x = expr` lower to the hand-written `load p+OFF as i64`
//! / `store p+OFF, expr as i64` protocol. The receiver must be bound by an
//! earlier struct literal in this or an enclosing block; field names, slot
//! offsets and types come only from that declaration. Chains, unknown fields,
//! struct-typed fields and non-struct receivers are loud boundaries.
//! See SA2-DESIGN.md §77-81.
//!
//! Phase 8 (segment 29) widens string receivers from literal-only to every
//! provably string binding inside a function: a `: string` parameter
//! annotation is erased to `: ptr` and binds the parameter, and a whole-RHS
//! copy of an already-provable binding stays provable. `.len` / `.ptr` then
//! lower to the same Slice loads as before. Unprovable receivers and unknown
//! dot members stay loud; no type inference crosses function boundaries.
//! See SA2-DESIGN.md §82-86.
//!
//! Phase 9 (segment 30) supplies a function's entry label when the author
//! omitted one: after a top-level `@name(...) -> type:` header, if the first
//! body line (skipping blanks/comments) is not an `L_<ident>:` label, a bare
//! `L_ENTRY:` is emitted before it. An explicit label of any `L_*` name is
//! preserved verbatim, so already-labelled sources expand byte-for-byte as
//! before. This is the same pure-insertion rule llvm2sa already applies in
//! `src/llvm2sa/translate.zig`; no new semantics. See SA2-DESIGN.md §87-91.
//!
//! Phase 10 (segment 31) removes the two most visible assembly smells in the
//! user's own example. A source-declared function may be called as `f(args)`
//! (expression position, or as a bare statement when its signature returns
//! void/unit) and lowers to the byte-identical hand-written `call @f(args)`.
//! A function header may omit the `@` prefix (`main() -> i32:`), which is
//! restored at expansion. Both forms are file-wide and mixable; explicit
//! `@` headers / `call @` lines are untouched. Callees must be provable
//! (declared in this source and not a variable name) — every other surface is
//! a loud, line-numbered boundary. See SA2-DESIGN.md §92-96.
//!
//! Phase 12 (segment 36) widens the segment-31 call sugar to two more
//! provable callee classes. A function declared in a `.sai` interface imported
//! by this source may be called as `name(args)` when its signature is complete;
//! it lowers to the byte-identical hand-written `call @name(args)`. A name
//! provably bound to a function pointer (a `: fnptr` parameter, a whole-RHS
//! copy of one, or a vtable slot loaded from an `@const ... = vtable` binding)
//! lowers to `call_indirect name(args)`. Everything else is a loud,
//! line-numbered, name-bearing boundary. `@sa:` verbatim blocks are untouched.
//! See SA2-DESIGN.md §112-116.
//!
//! Phase 13 (segment 38) adds a narrow enumerated-type declaration and
//! variant construction. `enum NAME { Variant(field: i64|ptr, ...) }` is a
//! zero-byte declaration; `x = NAME.Variant(v, ...)` lowers to `stack_alloc`
//! plus an i64 tag store (the variant's declaration index) and one store per
//! payload slot, in a record of `1 + widest payload` 8-byte slots. Reads go
//! through the segment-28 struct dot-access lowering on a synthetic record.
//! Only statically declared enums/variants/arities are admitted; every other
//! surface is a loud, named, line-numbered boundary. No inference, no new
//! semantics. See SA2-DESIGN.md §117-121.
//!
//! Phase 14 (segment 39) adds `match` dispatch over a binding provably built
//! from a declared enum: `match v { Variant(bind, ...): { ... } ... }`. The
//! subject must be a segment-38 enum binding; an ordinary integer or any
//! unprovable receiver is a loud, named boundary. Each arm is an independent
//! lexical scope whose auto-! follows phase 2, and the whole match lowers to
//! a tag-comparison if/else chain plus payload loads, byte-identical to the
//! hand-written SA. An arm naming an unknown/duplicate variant, a wrong
//! binding count, or a non-exhaustive match (no wildcard and missing variants)
//! is refused loudly — never a silent fall-through. No inference, no new SA
//! instruction. See SA2-DESIGN.md §122-126.
//!
//! Phase 15 (segment 40) adds a built-in two-variant Result enum (Ok/Err)
//! built with the exact segment-38 layout, a function return annotation
//! `-> Result(<ty>):` that fixes the payload type from the declaration only,
//! and postfix `x?` on a provably-Result binding. `?` is lowered by synthesising
//! the hand-written match and reusing the segment-39 `parseMatch`, so the
//! emitted bytes are identical to the hand-written match form. `?` outside a
//! Result function, on a non-Result binding, and a mismatched Ok/Err payload
//! are loud, named boundaries. No generics, no inference. See §127-131.
//! N2(a): `-> Result(<ty>):` returns a bare payload (payload-return semantic);
//! `return Ok(...)`, `return Err(...)`, `return Result.Ok(...)` /
//! `return Result.Err(...)`, and returning a Result record are loud named
//! `ResultReturnNotPayload`; `?` is only on a locally-constructed Result
//! binding, never on a call result (no `?`-on-call). No Result-propagation
//! redesign.
//!
//! Phase 16 (segment 42) adds trait contracts. `trait NAME { fn sig ... }`
//! is a named, zero-byte contract; `impl TRAIT for TYPE` checks *at expansion
//! time* that the type's methods cover every signature — struct-block methods
//! (segment 41) plus associated top-level `sa_<Type>_<method>` functions. A
//! missing or mismatched method is a loud, named, line-numbered boundary that
//! prints the offending method names. The contract emits no code: with and
//! without trait/impl the expansion is byte-for-byte identical. No generics,
//! no trait objects/vtables, no default method bodies. See §137-141.
//!
//! Phase 11 (segment 33) adds fixed-length buffer declarations and index
//! access: `buf NAME TYPE LEN` binds a source-declared buffer and lowers to
//! `stack_alloc` plus deterministic per-slot zero stores; the explicit `raw`
//! variant lowers to the allocation alone so an author who initialises every
//! slot can match the existing hand-written c03/c09 byte-for-byte. `x = a[i]`
//! and `a[i] = v` lower to the hand-written off / addr / load-or-store chain
//! (byte offset = element width * index; width 1 skips the off line). Only
//! whole-RHS reads and bare write statements are released; every other
//! bracket surface is a loud, line-numbered boundary. No bounds checks, no
//! type inference, no ownership tracking. See SA2-DESIGN.md §107-111.
//!
//! Phase 2 adds a purely mechanical scope-exit rule: every variable declared
//! in a lexical scope (`x = ...` inside the body) is released with `!x` on
//! every exit path from that scope (block end, break, continue, return), in
//! reverse declaration order / innermost-scope-first. A name already released
//! or moved on that path is not emitted again. There is no last-use analysis:
//! scope exit is the only release point the expander knows.
//!
//! Phase 3 lowers infix integer expressions in assignment RHS / structured
//! conditions to the canonical SA integer instructions used by sa_std
//! (`add`, `sub`, `mul`, `sdiv`, `srem`, `eq`, `ne`, `slt`, `sle`, `sgt`,
//! `sge`). C precedence and parentheses are honoured; compound assignments
//! `+=` / `-=` / `*=` become `x = x op e`. Every generated register uses a
//! deterministic `__sa2_e_N` name. Floats and any form that cannot be mapped
//! to a real corpus instruction are hard errors (boundaries), never silent
//! fallbacks.
//!
//! Phase 4 lowers `cond ? a : b` in expression position using the phase-1
//! stack-slot merge shape: evaluate the condition (the phase-3 comparison
//! expansion), allocate a stack slot, branch to a "then"/"else" arm, evaluate
//! only the taken arm into the slot, rejoin, and load the slot. Arms are
//! expressions only; a statement in an arm, a non-expression condition, or a
//! result assigned to a release-eligible (owned) register are hard boundaries.
//! See SA2-DESIGN.md.

const std = @import("std");

const max_source_bytes: usize = 64 * 1024 * 1024;

// Minimal process-wide Io shim (same shape as src/sa_io.zig, kept local so
// this prototype builds as a standalone single-file module).
const Shim = struct {
    var threaded: ?std.Io.Threaded = null;

    fn get() std.Io {
        if (threaded == null) threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
        return (&threaded.?).io();
    }
};

fn readFile(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const dir = std.Io.Dir.cwd();
    return try dir.readFileAlloc(Shim.get(), path, allocator, .limited(max_source_bytes));
}

fn writeFile(path: []const u8, bytes: []const u8) !void {
    const dir = std.Io.Dir.cwd();
    const file = try dir.createFile(Shim.get(), path, .{ .truncate = true });
    defer file.close(Shim.get());
    var buf: [8192]u8 = undefined;
    var writer = file.writerStreaming(Shim.get(), &buf);
    try writer.interface.writeAll(bytes);
    try writer.interface.flush();
}

const IfNode = struct {
    cond: []const u8, // boolean register fed to `br`
    cond_prelude: []const u8, // generated instruction lines evaluating the condition
    indent: []const u8,
    then_nodes: []Node,
    else_nodes: ?[]Node,
};

const LoopNode = struct {
    cond: []const u8, // boolean register fed to `br`
    cond_prelude: []const u8, // generated instruction lines evaluating the condition
    indent: []const u8,
    body_nodes: []Node,
};

const SaBlock = struct { content: []const u8, line: usize };

const Node = union(enum) {
    raw: []const u8, // original SA line, subject to phase-2 scope tracking
    generated: []const u8, // expander-generated SA line, emitted verbatim
    // Segment 32: verbatim embedded SA. The content is dedented by the `@sa:`
    // header indent but never parsed, substituted or scope-tracked; the
    // emitter writes the bytes straight through. `line` = `@sa:` header line.
    sa_block: SaBlock,
    if_node: IfNode,
    loop_node: LoopNode,
    break_node: []const u8, // indent of the `break` line
    continue_node: []const u8, // indent of the `continue` line
};

// ---- Segment 31: source-declared function signatures --------------------
//
// A file-wide prescan collects every function header (both `@name(...)`
// and the segment-31 bare `name(...)` form) and every assignment/parameter
// name. A `name(args)` call site lowers only when `name` is a declared
// function and is not also a variable name; anything else is a loud boundary.
const FuncSig = struct {
    name: []const u8,
    returns_unit: bool,
    scalar_result: bool,
};

// ---- Segment 36: imported signatures and provable fnptr bindings ---------
//
// Imported `.sai` declarations are collected by the caller (CLI / import
// hook) and handed to `expandSourceWithImports`; `expandSource` keeps the
// original no-file-I/O contract with an empty import set. A declaration only
// counts as a callable signature when `@extern name(params) -> ret` is fully
// spelled out; an incomplete declaration is remembered by name so that a
// call to it is rejected loudly instead of being guessed at.
const ImportSig = struct {
    name: []const u8,
    returns_unit: bool,
    complete: bool,
};

/// One function-local fnptr table, reset at every function header and pushed
/// for every nested block exactly like the string-binding table. `vtable`
/// holds names bound to `&<vtable const>`; `fnptr` holds provable function
/// pointer bindings (parameters, copies, and vtable slot loads).
const FnptrScope = struct {
    fnptr: std.ArrayListUnmanaged([]const u8) = .empty,
    vtable: std.ArrayListUnmanaged([]const u8) = .empty,
};

// ---- Segment 42: trait contracts (checked, zero footprint) ---------------
//
// A trait is a named list of method signatures only — no bodies, no defaults,
// no generics, no dispatch. `impl TRAIT for TYPE` is a checked promise that
// TYPE provides every signature. Nothing here emits a byte: the contract is
// a pure expansion-time check over the method table already built by segment
// 41 (struct-block methods) plus hand-written top-level `sa_<Type>_<method>`
// functions captured by a file prescan.

/// One signature line inside a trait block:
/// `fn NAME(self[, param: type, ...]) -> RET`. The receiver is written bare
/// (`self`) because the implementing type comes from the `impl` target; the
/// signature constrains only the non-self parameter types and the return type.
const TraitSig = struct {
    name: []const u8,
    param_types: [][]const u8,
    ret: []const u8,
    line_no: usize,
};

const TraitDecl = struct {
    name: []const u8,
    methods: []TraitSig,
    line_no: usize,
};

const ImplDecl = struct {
    trait_name: []const u8,
    type_name: []const u8,
    line_no: usize,
    checked: bool = false,
};

/// A hand-written top-level function whose name starts with `sa_`. Its full
/// parameter list is kept; association with a type is decided later by the
/// `sa_<Type>_<method>` prefix and the set of declared type names.
const SaFunc = struct {
    name: []const u8,
    param_types: [][]const u8, // all parameters, including `self`
    ret: []const u8,
};

/// Extract just the type token of each `name: type` parameter in a comma
/// list. A leading comma (struct method `params_tail`, e.g. `, k: i64`) is
/// skipped because empty segments are ignored. Used by trait signatures,
/// struct methods and associated top-level functions so all three compare
/// shapes the same way.
fn paramTypesFromList(allocator: std.mem.Allocator, params: []const u8) ![][]const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    var it = std.mem.splitScalar(u8, params, ',');
    while (it.next()) |part| {
        const p = trim(part);
        if (p.len == 0) continue;
        const colon = std.mem.indexOfScalar(u8, p, ':') orelse return error.ParamMalformed;
        const ty = trim(p[colon + 1 ..]);
        if (ty.len == 0) return error.ParamMalformed;
        try out.append(ty);
    }
    return try out.toOwnedSlice();
}

fn sameTypes(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!std.mem.eql(u8, x, y)) return false;
    return true;
}

const Ctx = struct {
    line_no: usize = 0,
    msg: []const u8 = "",
    loop_depth: usize = 0,
    expr_counter: usize = 0, // deterministic temp-name allocator for phase 3
    tern_counter: usize = 0, // deterministic label allocator for phase 4
    // Segment 21: one const scope per parseBlock (index 0 = file scope).
    const_scopes: std.ArrayListUnmanaged(ConstScope) = .empty,
    // Segment 24: one struct table per parseBlock (same shadowing rule as
    // const). A declaration is visible only after its line, to its own block
    // and nested blocks.
    struct_scopes: std.ArrayListUnmanaged(StructScope) = .empty,
    // Segment 25/29: one string-binding table per parseBlock (same shadowing
    // rule as const/struct). A `<name>.len` / `<name>.ptr` access is legal only
    // when `name` is provably a string: bound by a literal in this or an
    // enclosing block (§25), or bound as a `: string` parameter / copied from
    // another provable binding in the current function (§29). Index 0 is
    // reset at every function header so parameter bindings never leak.
    string_scopes: std.ArrayListUnmanaged(StringScope) = .empty,
    // Deterministic, global across the file: names the generated utf8 consts.
    string_counter: usize = 0,
    // Segment 27: one Vec declaration/binding table per parseBlock (same
    // block/shadow rule as const/struct/string). A method call is legal only
    // when the receiver was explicitly constructed from a declared Vec name
    // in this or an enclosing block. No type inference, no ownership tracking.
    vec_scopes: std.ArrayListUnmanaged(VecScope) = .empty,
    // Deterministic collision-free names for get/set pointer temporaries.
    vec_temp_counter: usize = 0,
    // Segment 31: file-wide function table and variable-name set (see above).
    funcs: std.ArrayListUnmanaged(FuncSig) = .empty,
    var_names: std.ArrayListUnmanaged([]const u8) = .empty,
    // Segment 33: one buffer declaration/binding table per parseBlock (same
    // block/shadow rule as vec/struct/string). A `buf NAME TYPE LEN` line
    // declares and binds NAME immediately; index access is legal only for a
    // name bound here. No type inference, no bounds checks.
    buf_scopes: std.ArrayListUnmanaged(BufScope) = .empty,
    // Segment 36: imported `.sai` signatures (complete and incomplete), and
    // file-wide `@const NAME = vtable { ... }` names.
    import_sigs: std.ArrayListUnmanaged(ImportSig) = .empty,
    vtable_names: std.ArrayListUnmanaged([]const u8) = .empty,
    // Segment 36: function-local provable fnptr / vtable bindings.
    fnptr_scopes: std.ArrayListUnmanaged(FnptrScope) = .empty,
    // Segment 38: one enum declaration table per parseBlock (same block /
    // shadow rule as struct), plus a file-wide name set so a construction
    // whose enum is declared but not visible here is refused as unprovable.
    enum_scopes: std.ArrayListUnmanaged(EnumScope) = .empty,
    enum_names: std.ArrayListUnmanaged([]const u8) = .empty,
    // Segment 41: struct methods declared inside a struct block. Each method
    // is a file-wide table entry (so a call resolves to a method declared in
    // an earlier struct block) and lowers to one ordinary top-level function.
    method_defs: std.ArrayListUnmanaged(StructMethodDef) = .empty,
    // Segment 42: file-wide contract tables. Trait/impl declarations emit no
    // bytes; the impls are checked once after the whole source is parsed so a
    // contract may precede or follow the type/methods it names. `all_type_names`
    // records every struct/enum declaration (regardless of lexical scope) and
    // `sa_funcs` captures hand-written top-level `sa_*` signatures.
    trait_decls: std.ArrayListUnmanaged(TraitDecl) = .empty,
    impl_decls: std.ArrayListUnmanaged(ImplDecl) = .empty,
    all_type_names: std.ArrayListUnmanaged([]const u8) = .empty,
    sa_funcs: std.ArrayListUnmanaged(SaFunc) = .empty,
    // Segment 39: deterministic temp-name allocator for match tag/eq temps.
    match_counter: usize = 0,
    // Segment 40: a function header may declare `-> Result(<ty>):`. The payload
    // type comes only from that annotation; nothing is inferred. The built-in
    // Result enum/record below are rebuilt at every function header, so `?`
    // and Ok/Err construction share the exact segment-38/39 paths.
    result_payload_ty: []const u8 = "", // empty = current fn does not return Result
    result_enum: EnumDecl = undefined,
    result_record: StructDecl = undefined,
    result_counter: usize = 0, // deterministic suffix for `?` payload bindings
    // Set by failNamed so a diagnostic can carry the offending callee name.
    msg_name: []const u8 = "",
};

// ---- Segment 21: `const` literal constants -------------------------------
//
// `const NAME = <literal>` is a declaration-position alias for a literal
// token. It has no storage, no type and no value: expansion replaces each
// whole-word use with the literal text *before* any expression parsing, then
// feeds the result through the exact existing paths. A const declaration
// line is consumed and emits nothing. See SA2-DESIGN.md §57-59.

const ConstEntry = struct {
    name: []const u8,
    literal: []const u8, // verbatim literal token, e.g. "8", "-3", "3.14"
};

const ConstScope = struct {
    entries: std.ArrayListUnmanaged(ConstEntry) = .empty,
    // Names declared later in this same block (filled by a pre-scan at block
    // entry). A use of one of these before its declaration is a loud
    // boundary instead of silently passing through as a register name.
    future: std.ArrayListUnmanaged([]const u8) = .empty,
};

// ---- Phase 2: scope-exit auto-! state ------------------------------------

/// One lexical scope. `decls` is the declaration-order list of register names
/// introduced by `x = ...` lines inside this scope. `is_loop_body` marks a
/// loop-body scope: `break`/`continue` stop unwinding there.
const Scope = struct {
    decls: std.ArrayListUnmanaged([]const u8) = .empty,
    // Only declarations whose RHS is a resource-producing form (`alloc`,
    // `call`) are release-eligible. This is a lexical RHS classification:
    // stack_alloc results are non-releasable (StackEscape trap), and a
    // scalar `!x` flips the register to Consumed, which SA's verifier
    // rejects at any merge where the other path leaves x untracked. No
    // type inference and no last-use analysis is involved.
    eligible: std.ArrayListUnmanaged([]const u8) = .empty,
    is_loop_body: bool = false,
};

/// Emission state carried through the AST walk. `scopes` is the active scope
/// stack (index 0 = function body); `consumed` is the path-local set of names
/// already released or moved on the current path, so an exit never emits a
/// second `!` for them.
const EmitState = struct {
    scopes: std.ArrayListUnmanaged(Scope) = .empty,
    consumed: std.ArrayListUnmanaged([]const u8) = .empty,
};

/// At emission time bare SA2 headers have already been normalized to @name.
/// Only a definition opens a new ownership domain. In particular @extern
/// has no body, and L_* labels do not end the current function's scope.
fn startsOwnershipBody(t: []const u8) bool {
    if (t.len < 4 or t[0] != '@' or t[t.len - 1] != ':') return false;
    const open = std.mem.indexOfScalar(u8, t, '(') orelse return false;
    const close = std.mem.lastIndexOfScalar(u8, t, ')') orelse return false;
    if (open >= close) return false;
    const head = trim(t[1..open]);
    const sep = std.mem.indexOfAny(u8, head, " \t") orelse return isIdentifier(head);
    const kind = head[0..sep];
    const name = trim(head[sep..]);
    if (std.mem.eql(u8, kind, "test")) return name.len != 0;
    return (std.mem.eql(u8, kind, "export") or std.mem.eql(u8, kind, "ffi_wrapper") or
        std.mem.eql(u8, kind, "gpu")) and isIdentifier(name);
}

fn inNames(list: []const []const u8, name: []const u8) bool {
    for (list) |n| {
        if (std.mem.eql(u8, n, name)) return true;
    }
    return false;
}

fn consumeName(allocator: std.mem.Allocator, state: *EmitState, name: []const u8) !void {
    if (name.len == 0) return;
    if (!inNames(state.consumed.items, name)) try state.consumed.append(allocator, name);
}

fn cloneNames(allocator: std.mem.Allocator, list: []const []const u8) !std.ArrayListUnmanaged([]const u8) {
    var out: std.ArrayListUnmanaged([]const u8) = .empty;
    try out.appendSlice(allocator, list);
    return out;
}

/// Names consumed on *all* incoming paths are definitely consumed at a merge.
fn intersectNames(allocator: std.mem.Allocator, a: []const []const u8, b: []const []const u8) !std.ArrayListUnmanaged([]const u8) {
    var out: std.ArrayListUnmanaged([]const u8) = .empty;
    for (a) |n| {
        if (inNames(b, n)) try out.append(allocator, n);
    }
    return out;
}

/// The operand token of `return <tok>` / `ret <tok>` when `<tok>` is a single
/// identifier (the moved value). Literals and expressions are not moves.
fn returnOperandIdent(t: []const u8) ?[]const u8 {
    if (!(std.mem.startsWith(u8, t, "return ") or std.mem.startsWith(u8, t, "ret "))) return null;
    const rest = if (std.mem.startsWith(u8, t, "return ")) t[7..] else t[4..];
    const tok = trim(rest);
    if (isIdentifier(tok)) return tok;
    return null;
}

/// N3 `@sa:` boundary. `@sa:` content is verbatim raw SA, never re-parsed;
/// phase-2 scope tracking does not enter it. Names bound inside `@sa:` are
/// NOT scope-tracked. Returns true when a raw `name = ...` inside `@sa:`
/// re-binds a name currently scope-tracked AND release-eligible (auto-`!`,
/// alloc/call RHS) in an enclosing scope, which would silently shadow it and
/// cannot be kept auto-`!`-consistent. Conservative:
/// not flagged when the outer name is `!`-consumed, or the inner name is
/// `!`-released / `transfer`-red inside the block. No output change. (R-2.)
fn saBlockShadowsTrackedName(state: *const EmitState, content: []const u8) bool {
    var it = std.mem.splitScalar(u8, content, '\n');
    while (it.next()) |raw_ln| {
        const ln = trim(raw_ln);
        if (ln.len == 0 or std.mem.startsWith(u8, ln, "//")) continue;
        if (std.mem.startsWith(u8, ln, "@const")) continue;
        const nm = saBlockAssignName(ln) orelse continue;
        if (inNames(state.consumed.items, nm)) continue;
        if (saBlockReleases(content, nm)) continue;
        for (state.scopes.items) |scope| {
            // only names phase-2 would auto-`!` (release-eligible) are broken by shadowing
            if (inNames(scope.eligible.items, nm)) return true;
        }
    }
    return false;
}

fn saBlockAssignName(ln: []const u8) ?[]const u8 {
    const eq = std.mem.indexOfScalar(u8, ln, '=') orelse return null;
    if (eq == 0) return null;
    if (ln[eq - 1] == '=' or ln[eq - 1] == '!' or ln[eq - 1] == '<' or ln[eq - 1] == '>') return null;
    const name = trim(ln[0..eq]);
    if (!isIdentifier(name)) return null;
    return name;
}

fn saBlockReleases(content: []const u8, name: []const u8) bool {
    var it = std.mem.splitScalar(u8, content, '\n');
    while (it.next()) |raw_ln| {
        const ln = trim(raw_ln);
        if (std.mem.startsWith(u8, ln, "!") and std.mem.eql(u8, trim(ln[1..]), name)) return true;
        if (std.mem.startsWith(u8, ln, "transfer ") and std.mem.eql(u8, trim(ln["transfer ".len..]), name)) return true;
    }
    return false;
}

fn saBlockNameNotTrackedMessage() []const u8 {
    return "SaBlockNameNotTracked: name bound inside `@sa:` is not scope-tracked; `@sa:` disables phase-2 scope tracking and scope-exit auto-`!` inside the block (no `name =`, no auto `!`, no `transfer`/`return` processing) and `@sa:` content is verbatim — re-binding a name already bound outside `@sa:` silently shadows it and cannot be kept auto-`!`-consistent (SA2-DESIGN.md §97; R-2). Use a distinct inner name or `!name`-release it.";
}

fn isReturnLine(t: []const u8) bool {
    return std.mem.eql(u8, t, "return") or std.mem.startsWith(u8, t, "return ") or
        std.mem.eql(u8, t, "ret") or std.mem.startsWith(u8, t, "ret ");
}

/// Register name defined by a leading `name = ...` assignment, else null.
/// Only a plain identifier before `=` counts; `buf+0 = ...` or `= x` do not.
fn declName(t: []const u8) ?[]const u8 {
    const eq = std.mem.indexOfScalar(u8, t, '=') orelse return null;
    // Reject comparison operators (==, !=, <=, >=) before the assignment.
    if (eq > 0) {
        const prev = t[eq - 1];
        if (prev == '=' or prev == '!' or prev == '<' or prev == '>') return null;
    }
    const name = trim(t[0..eq]);
    if (!isIdentifier(name)) return null;
    return name;
}

/// Consume the moved value of `transfer <container>, <value>` and of a bare
/// `^x` move line. These (plus `return v`) are the SA forms that actually
/// transfer ownership: `sa check` verifies that a plain `store ... , p` or
/// `call @f(p)` leaves p Active (a leak), so those are NOT moves here.
fn transferMoveOperand(t: []const u8) ?[]const u8 {
    if (std.mem.startsWith(u8, t, "transfer ")) {
        const comma = std.mem.indexOfScalar(u8, t, ',') orelse return null;
        const value = trim(t[comma + 1 ..]);
        if (isIdentifier(value)) return value;
    }
    if (t.len > 1 and t[0] == '^') {
        const name = trim(t[1..]);
        if (isIdentifier(name)) return name;
    }
    return null;
}

/// A call by value is not a move. An explicit `^name` argument is,
/// independent of the callee's signature. Track only whole, marked SA
/// operands: `&name`, literals and a name in an unrelated line are not moves.
fn consumeCallMoves(a: std.mem.Allocator, state: *EmitState, t: []const u8, dst: ?[]const u8) !void {
    if (std.mem.indexOfScalar(u8, t, '^') == null) return;
    const rhs = if (dst != null) trim(t[std.mem.indexOfScalar(u8, t, '=').? + 1 ..]) else t;
    const space = std.mem.indexOfAny(u8, rhs, " \t") orelse return;
    const op = rhs[0..space];
    if (!std.mem.eql(u8, op, "call") and !std.mem.eql(u8, op, "call_indirect")) return;
    const start = std.mem.indexOfScalarPos(u8, rhs, space, '(') orelse return;
    const end = std.mem.indexOfScalarPos(u8, rhs, start + 1, ')') orelse return;
    var args = std.mem.splitScalar(u8, rhs[start + 1 .. end], ',');
    while (args.next()) |raw| {
        const arg = trim(raw);
        if (arg.len < 2 or arg[0] != '^' or !isIdentifier(arg[1..])) continue;
        // In p = call @f(^p) the old binding moved but the produced p is live.
        if (dst) |name| if (std.mem.eql(u8, arg[1..], name)) continue;
        try consumeName(a, state, arg[1..]);
    }
}

/// Emit `!<name>` for every declared name of scopes[from_index..down_to_index]
/// (innermost scope first, reverse declaration order) that has not been
/// consumed on this path. Marks emitted names consumed.
fn emitScopeExits(
    out: *std.array_list.Managed(u8),
    allocator: std.mem.Allocator,
    state: *EmitState,
    from_index: usize,
    down_to_index: usize,
    indent: []const u8,
) !void {
    if (state.scopes.items.len == 0) return;
    var si = from_index;
    while (true) {
        const scope = &state.scopes.items[si];
        var di = scope.decls.items.len;
        while (di > 0) {
            di -= 1;
            const name = scope.decls.items[di];
            if (!inNames(scope.eligible.items, name)) continue;
            if (!inNames(state.consumed.items, name)) {
                try appendLine(out, allocator, "{s}!{s}", .{ indent, name });
                try consumeName(allocator, state, name);
            }
        }
        if (si == down_to_index or si == 0) break;
        si -= 1;
    }
}

/// Drop a scope's declared names from the path-local consumed set (the names
/// leave scope, so they must not suppress a release of a same-named outer
/// variable later).
fn dropScopeNames(allocator: std.mem.Allocator, state: *EmitState, scope: *const Scope) !void {
    var kept: std.ArrayListUnmanaged([]const u8) = .empty;
    for (state.consumed.items) |name| {
        if (!inNames(scope.decls.items, name)) try kept.append(allocator, name);
    }
    state.consumed = kept;
}

fn oom() noreturn {
    std.debug.print("error: out of memory\n", .{});
    std.process.exit(1);
}

fn fail(ctx: *Ctx, line_no: usize, msg: []const u8, err: anyerror) anyerror {
    ctx.line_no = line_no;
    ctx.msg = msg;
    ctx.msg_name = "";
    return err;
}

/// Segment 36: like `fail`, but records the offending callee/import name so
/// the CLI and import hook can print it alongside the error class.
fn failNamed(ctx: *Ctx, line_no: usize, msg: []const u8, name: []const u8, err: anyerror) anyerror {
    ctx.line_no = line_no;
    ctx.msg = msg;
    ctx.msg_name = name;
    return err;
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r");
}

fn leadingWhitespace(s: []const u8) []const u8 {
    var i: usize = 0;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t')) : (i += 1) {}
    return s[0..i];
}

fn isIdentifier(s: []const u8) bool {
    if (s.len == 0) return false;
    if (!(std.ascii.isAlphabetic(s[0]) or s[0] == '_')) return false;
    for (s[1..]) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    }
    return true;
}

// ---- Phase 3: integer expression sugar -----------------------------------
//
// Grammar (lowest to highest binding):
//   expr        := ternary
//   ternary     := equality [ '?' expr ':' ternary ]   (phase 4)
//   equality    := relational (('==' | '!=') relational)*
//   relational  := bitOr (('<' | '<=' | '>' | '>=' |
//                          'u<' | 'u<=' | 'u>' | 'u>=') bitOr)*   (phase 6)
//   bitOr       := bitXor ('|' bitXor)*                 (phase 5)
//   bitXor      := bitAnd ('^' bitAnd)*                 (phase 5)
//   bitAnd      := shift ('&' shift)*                   (phase 5)
//   shift       := additive (('<<' | '>>') additive)*   (phase 5)
//   additive    := multiplicative (('+' | '-') multiplicative)*
//   multiplicative := unary (('*' | '/' | '%' | 'u/' | 'u%') unary)* (phase 6)
//   unary       := '-' unary | primary
//   primary     := INT | IDENT | call | '(' expr ')'
//   call        := 'call' '@' IDENT '(' <raw balanced args> ')'
//
// Phase 4 extends the lowest precedence level with the right-associative
// conditional operator (C-style): the condition is an `equality` (never a
// statement); the true arm is a full expr (so nested ternaries are allowed);
// the false arm is a ternary.
//
// Phase 5 inserts the bitwise/shift levels **between additive and comparison**
// (per the segment-12 design): shift binds tightest, then '&', '^', '|', all
// looser than '+'/'-' but tighter than the comparison levels. Among the five
// themselves the relative order follows the C convention (shift > & > ^ > |).
// Compared against full C this deliberately puts bitwise ops above comparison;
// see SA2-DESIGN.md §23 for the rationale. Parentheses always override.
//
// Phase 6 adds the unsigned variants with a single uniform surface rule: prefix
// `u` to the signed operator symbol (`u< u<= u> u>= u/ u%`). They occupy the
// exact same precedence tiers as their signed counterparts and map only to
// sa_std-verified opcodes; see SA2-DESIGN.md §27–30 for the corpus rationale.
//
// Every operator maps to a fixed SA instruction name that is actually used
// by handwritten sa_std. Signed forms are chosen once (no type inference);
// unsigned forms are chosen explicitly by the `u` prefix at each operator.
// A form with no mapping is a hard error, never an invented instruction.

const Op = enum {
    add, sub, mul, div, rem,
    udiv, urem, // unsigned div/mod (phase 6)
    shl, shr, // bitwise shifts (phase 5)
    and_, or_, xor_, // bitwise and/or/xor (phase 5)
    eq, ne, lt, le, gt, ge,
    ult, ule, ugt, uge, // unsigned comparisons (phase 6)
};

fn isCompareOp(op: Op) bool {
    return switch (op) {
        .eq, .ne, .lt, .le, .gt, .ge,
        .ult, .ule, .ugt, .uge => true,
        else => false,
    };
}

/// Canonical SA instruction for an operator. All names are verified against
/// the sa_std corpus; there is deliberately no fallback (no guessed mnemonics).
/// Phase 5 names (and/or/xor/shl/shr) were verified by counting `= <op> ` forms
/// in handwritten sa_std: and=759, or=202, xor=48, shl=147, shr=29.
/// Phase 6 names: ult=184, ule=264, ugt=65, uge=181, udiv=48, urem=79.
fn opInstr(op: Op) []const u8 {
    return switch (op) {
        .add => "add",
        .sub => "sub",
        .mul => "mul",
        .div => "sdiv",
        .rem => "srem",
        .udiv => "udiv",
        .urem => "urem",
        .shl => "shl",
        .shr => "shr",
        .and_ => "and",
        .or_ => "or",
        .xor_ => "xor",
        .eq => "eq",
        .ne => "ne",
        .lt => "slt",
        .le => "sle",
        .gt => "sgt",
        .ge => "sge",
        .ult => "ult",
        .ule => "ule",
        .ugt => "ugt",
        .uge => "uge",
    };
}

// ---- Phase 10 (segment 19): memory_addr expression forms ------------------
//
// The four opcodes below are the `memory_addr` class counted by the segment-16
// baseline (4,979 author-owned lines).  The SA2 surface keeps the SA spelling
// verbatim and merely lifts each form into an expression primary; this is a
// pure structural descent with zero new semantics and no type inference.  The
// accepted shapes are exactly the empirically attested ones enumerated in
// SA2-DESIGN.md §50-51 (survey_memaddr.py).  Anything else is a hard error.

const MemAddr = struct { base: []const u8, off: []const u8, ty: []const u8 };
const MemPtrAdd = struct { base: []const u8, off: []const u8 };
const MemStackAlloc = struct { size: []const u8 };
const MemStore = struct { base: []const u8, off: []const u8, val: []const u8, ty: []const u8 };

const Expr = union(enum) {
    int: []const u8,
    ident: []const u8,
    call: []const u8, // opaque `call @f(args)` text
    bin: struct { op: Op, lhs: *Expr, rhs: *Expr },
    neg: *Expr,
    ternary: struct { cond: *Expr, yes: *Expr, no: *Expr },
    mem_load: MemAddr,
    mem_ptr_add: MemPtrAdd,
    mem_stack_alloc: MemStackAlloc,
};

const MemForm = union(enum) {
    load: MemAddr,
    ptr_add: MemPtrAdd,
    stack_alloc: MemStackAlloc,
    store: MemStore,
};

const Tok = union(enum) {
    int: []const u8,
    ident: []const u8,
    call: []const u8,
    op: Op,
    lparen,
    rparen,
    question, // '?' — phase 4 ternary
    colon, // ':' — phase 4 ternary
    eof,
    bad,
};

const ExprError = error{ BadExpression, BadTernary, BadMemoryForm, OutOfMemory };

// ----- memory_addr form recognition (empirical shapes only) ----------------
// `IDENT` here also admits `%` (sa_std macro locals) because the corpus uses
// names like `%heap_reg`.  `INT` is decimal and non-negative; no negative,
// hex, scaled or spaced forms ever appear in the census.

fn memSkipSpace(src: []const u8, pos: *usize) void {
    while (pos.* < src.len and (src[pos.*] == ' ' or src[pos.*] == '\t')) pos.* += 1;
}
fn memIdentStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c == '%';
}
fn memIdentCont(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '%';
}
fn memParseIdent(src: []const u8, pos: *usize) ?[]const u8 {
    if (pos.* >= src.len or !memIdentStart(src[pos.*])) return null;
    const start = pos.*;
    pos.* += 1;
    while (pos.* < src.len and memIdentCont(src[pos.*])) pos.* += 1;
    return src[start..pos.*];
}
fn memParseInt(src: []const u8, pos: *usize) ?[]const u8 {
    if (pos.* >= src.len or src[pos.*] < '0' or src[pos.*] > '9') return null;
    const start = pos.*;
    while (pos.* < src.len and src[pos.*] >= '0' and src[pos.*] <= '9') pos.* += 1;
    return src[start..pos.*];
}
fn memParseOperand(src: []const u8, pos: *usize) ?[]const u8 {
    return memParseIdent(src, pos) orelse memParseInt(src, pos);
}
fn memParseType(src: []const u8, pos: *usize) ?[]const u8 {
    const t = memParseIdent(src, pos) orelse return null;
    const types = [_][]const u8{ "ptr", "u64", "u8", "u16", "u32", "i32", "i64" };
    for (types) |x| if (std.mem.eql(u8, t, x)) return t;
    return null;
}
fn memAtEnd(src: []const u8, start: usize) bool {
    var p = start;
    memSkipSpace(src, &p);
    return p == src.len;
}
/// In a larger expression the memory form may be followed by an operator;
/// only a token that can continue an expression is allowed there.
fn memAtBoundary(src: []const u8, start: usize) bool {
    var p = start;
    memSkipSpace(src, &p);
    if (p == src.len) return true;
    return switch (src[p]) {
        '+', '-', '*', '/', '%', '=', '<', '>', '&', '|', '^', '?', ':', ')' => true,
        else => false,
    };
}
fn memNeedWord(src: []const u8, pos: *usize, word: []const u8) bool {
    memSkipSpace(src, pos);
    if (!std.mem.startsWith(u8, src[pos.*..], word)) return false;
    const after = pos.* + word.len;
    if (after < src.len and memIdentCont(src[after])) return false;
    pos.* = after;
    return true;
}

const MemParse = struct { form: MemForm, end: usize };

/// Parse the tail of a memory form; `pos` points just after the opcode word.
/// `strict_end` requires end-of-string (standalone lines); when false the form
/// may be followed by an expression operator.  Returns null when the text is
/// not a memory form at all; callers turn a recognised opcode with an
/// unparseable tail into a hard boundary error.
fn parseMemTail(src: []const u8, word: []const u8, pos_in: usize, strict_end: bool) ?MemParse {
    var pos = pos_in;
    if (std.mem.eql(u8, word, "load")) {
        memSkipSpace(src, &pos);
        const base = memParseIdent(src, &pos) orelse return null;
        if (pos >= src.len or src[pos] != '+') return null;
        pos += 1;
        const off = memParseOperand(src, &pos) orelse return null;
        if (!memNeedWord(src, &pos, "as")) return null;
        memSkipSpace(src, &pos);
        const ty = memParseType(src, &pos) orelse return null;
        if (strict_end) {
            if (!memAtEnd(src, pos)) return null;
        } else if (!memAtBoundary(src, pos)) return null;
        return .{ .form = .{ .load = .{ .base = base, .off = off, .ty = ty } }, .end = pos };
    }
    if (std.mem.eql(u8, word, "ptr_add")) {
        memSkipSpace(src, &pos);
        const base = memParseIdent(src, &pos) orelse return null;
        if (pos >= src.len or src[pos] != ',') return null;
        pos += 1;
        memSkipSpace(src, &pos);
        const off = memParseOperand(src, &pos) orelse return null;
        if (strict_end) {
            if (!memAtEnd(src, pos)) return null;
        } else if (!memAtBoundary(src, pos)) return null;
        return .{ .form = .{ .ptr_add = .{ .base = base, .off = off } }, .end = pos };
    }
    if (std.mem.eql(u8, word, "stack_alloc")) {
        memSkipSpace(src, &pos);
        const size = memParseOperand(src, &pos) orelse return null;
        if (strict_end) {
            if (!memAtEnd(src, pos)) return null;
        } else if (!memAtBoundary(src, pos)) return null;
        return .{ .form = .{ .stack_alloc = .{ .size = size } }, .end = pos };
    }
    if (std.mem.eql(u8, word, "store")) {
        memSkipSpace(src, &pos);
        const base = memParseIdent(src, &pos) orelse return null;
        if (pos >= src.len or src[pos] != '+') return null;
        pos += 1;
        const off = memParseOperand(src, &pos) orelse return null;
        if (pos >= src.len or src[pos] != ',') return null;
        pos += 1;
        memSkipSpace(src, &pos);
        const val_start = pos;
        if (pos < src.len and src[pos] == '^') {
            // `^x` borrow/move value: empirically attested, identity-only.
            pos += 1;
            if (memParseIdent(src, &pos) == null) return null;
        } else if (memParseOperand(src, &pos) == null) return null;
        const val = src[val_start..pos];
        if (!memNeedWord(src, &pos, "as")) return null;
        memSkipSpace(src, &pos);
        const ty = memParseType(src, &pos) orelse return null;
        if (strict_end) {
            if (!memAtEnd(src, pos)) return null;
        } else if (!memAtBoundary(src, pos)) return null;
        return .{ .form = .{ .store = .{ .base = base, .off = off, .val = val, .ty = ty } }, .end = pos };
    }
    return null;
}

/// Opcode word at the start of `src`, recognised only when followed by a
/// delimiter (so an identifier like `loadp` stays an ordinary identifier).
fn memOpcodeWord(src: []const u8) ?[]const u8 {
    const words = [_][]const u8{ "load", "ptr_add", "stack_alloc", "store" };
    for (words) |w| {
        if (!std.mem.startsWith(u8, src, w)) continue;
        if (src.len == w.len or src[w.len] == ' ' or src[w.len] == '\t' or
            src[w.len] == '+' or src[w.len] == ',') return w;
    }
    return null;
}

/// Strict whole-string memory form (used for identity assignment lines).
fn parseMemWhole(src: []const u8) ?MemForm {
    const s = std.mem.trim(u8, src, " \t");
    const w = memOpcodeWord(s) orelse return null;
    const r = parseMemTail(s, w, w.len, true) orelse return null;
    return r.form;
}

const ExprParser = struct {
    allocator: std.mem.Allocator,
    src: []const u8,
    pos: usize = 0,
    saw_op: bool = false, // true once any operator or parenthesis was consumed
    float_seen: bool = false,
    question_seen: bool = false, // a '?' appeared: malformed ternary is a hard boundary

    fn atIntStart(c: u8) bool {
        return c >= '0' and c <= '9';
    }
    // `%` is the remainder operator, so it is deliberately NOT an identifier
    // character here. SA's `%`-prefixed macro locals inside an expression are
    // a boundary; plain SA lines containing them still pass through verbatim.
    fn atIdentStart(c: u8) bool {
        return std.ascii.isAlphabetic(c) or c == '_';
    }
    fn atIdentCont(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_';
    }

    fn skipSpace(self: *ExprParser) void {
        while (self.pos < self.src.len and (self.src[self.pos] == ' ' or self.src[self.pos] == '\t')) self.pos += 1;
    }

    fn next(self: *ExprParser) Tok {
        self.skipSpace();
        if (self.pos >= self.src.len) return .eof;
        const c = self.src[self.pos];
        if (atIntStart(c)) {
            const start = self.pos;
            while (self.pos < self.src.len and atIntStart(self.src[self.pos])) self.pos += 1;
            if (self.pos < self.src.len and self.src[self.pos] == '.') {
                self.float_seen = true; // e.g. 1.5 -> boundary
                return .bad;
            }
            return .{ .int = self.src[start..self.pos] };
        }
        if (c == '.') {
            self.float_seen = true;
            return .bad;
        }
        // Phase 6: one uniform lexical rule for all unsigned operators — `u`
        // immediately followed by `<`, `>`, `/` or `%`. `u<=` / `u>=` are
        // recognised first as three-character tokens. Anything else after
        // `u` falls through to the ordinary identifier path, so no identifier
        // is reserved (e.g. `ult`, `value` still lex as identifiers).
        if (c == 'u' and self.pos + 1 < self.src.len) {
            const n = self.src[self.pos + 1];
            if (n == '<' or n == '>') {
                if (self.pos + 2 < self.src.len and self.src[self.pos + 2] == '=') {
                    self.pos += 3;
                    self.saw_op = true;
                    return .{ .op = if (n == '<') .ule else .uge };
                }
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = if (n == '<') .ult else .ugt };
            }
            if (n == '/' or n == '%') {
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = if (n == '/') .udiv else .urem };
            }
        }
        if (atIdentStart(c)) {
            const start = self.pos;
            while (self.pos < self.src.len and atIdentCont(self.src[self.pos])) self.pos += 1;
            const word = self.src[start..self.pos];
            if (std.mem.eql(u8, word, "call")) {
                // Recognise the whole `call @name(args)` as one opaque primary.
                const save = self.pos;
                self.skipSpace();
                if (self.pos < self.src.len and self.src[self.pos] == '@') {
                    self.pos += 1;
                    if (self.pos >= self.src.len or !atIdentStart(self.src[self.pos])) {
                        self.pos = save;
                        return .bad;
                    }
                    self.pos += 1;
                    while (self.pos < self.src.len and atIdentCont(self.src[self.pos])) self.pos += 1;
                    self.skipSpace();
                    if (self.pos >= self.src.len or self.src[self.pos] != '(') {
                        self.pos = save;
                        return .bad;
                    }
                    var depth: usize = 1;
                    self.pos += 1;
                    while (self.pos < self.src.len and depth > 0) {
                        const d = self.src[self.pos];
                        if (d == '(') depth += 1 else if (d == ')') depth -= 1;
                        self.pos += 1;
                    }
                    if (depth != 0) {
                        self.pos = save;
                        return .bad;
                    }
                    return .{ .call = self.src[start..self.pos] };
                }
                self.pos = save;
            }
            return .{ .ident = word };
        }
        if (self.pos + 1 < self.src.len) {
            const two = self.src[self.pos .. self.pos + 2];
            if (std.mem.eql(u8, two, "==")) {
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = .eq };
            }
            if (std.mem.eql(u8, two, "!=")) {
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = .ne };
            }
            if (std.mem.eql(u8, two, "<=")) {
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = .le };
            }
            if (std.mem.eql(u8, two, ">=")) {
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = .ge };
            }
            // Phase 5: shifts are two-character tokens. Checked before the
            // single-character '<' / '>' fall-through so `<<`/`>>` win.
            if (std.mem.eql(u8, two, "<<")) {
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = .shl };
            }
            if (std.mem.eql(u8, two, ">>")) {
                self.pos += 2;
                self.saw_op = true;
                return .{ .op = .shr };
            }
        }
        // Phase 4: '?' and ':' are our syntax. Seeing a '?' marks this RHS as
        // a ternary; a malformed one is a hard boundary, never a pass-through.
        if (c == '?') {
            self.pos += 1;
            self.saw_op = true;
            self.question_seen = true;
            return .question;
        }
        if (c == ':') {
            self.pos += 1;
            return .colon;
        }
        self.pos += 1;
        return switch (c) {
            '+' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .add };
            },
            '-' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .sub };
            },
            '*' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .mul };
            },
            '/' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .div };
            },
            '%' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .rem };
            },
            // Phase 5 bitwise operators. Note `&`, `|` and `^` are NOT SA
            // operand syntax (unlike `%name` macro locals); seeing one commits
            // this RHS to the expression layer.
            '&' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .and_ };
            },
            '|' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .or_ };
            },
            '^' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .xor_ };
            },
            '<' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .lt };
            },
            '>' => blk: {
                self.saw_op = true;
                break :blk .{ .op = .gt };
            },
            '(' => .lparen,
            ')' => .rparen,
            else => .bad,
        };
    }

    fn peek(self: *ExprParser) Tok {
        const save = self.pos;
        const saw = self.saw_op;
        const fl = self.float_seen;
        const q = self.question_seen;
        const t = self.next();
        self.pos = save;
        self.saw_op = saw;
        self.float_seen = fl;
        self.question_seen = q;
        return t;
    }

    fn newExpr(self: *ExprParser, e: Expr) !*Expr {
        const p = try self.allocator.create(Expr);
        p.* = e;
        return p;
    }

    fn parsePrimary(self: *ExprParser) ExprError!*Expr {
        const t = self.next();
        return switch (t) {
            .int => |s| try self.newExpr(.{ .int = s }),
            .ident => |s| blk: {
                if (memOpcodeWord(s)) |w| {
                    // A memory opcode commits this operand to the empirical
                    // memory_addr grammar; a malformed tail is a hard error.
                    const r = parseMemTail(self.src, w, self.pos, false) orelse
                        return error.BadMemoryForm;
                    self.pos = r.end;
                    self.saw_op = true;
                    break :blk try self.newExpr(switch (r.form) {
                        .load => |m| .{ .mem_load = m },
                        .ptr_add => |m| .{ .mem_ptr_add = m },
                        .stack_alloc => |m| .{ .mem_stack_alloc = m },
                        // `store` is a statement, never an expression operand.
                        .store => return error.BadMemoryForm,
                    });
                }
                break :blk try self.newExpr(.{ .ident = s });
            },
            .call => |s| try self.newExpr(.{ .call = s }),
            .lparen => blk: {
                self.saw_op = true;
                const inner = try self.parseExpr();
                if (self.next() != .rparen) return error.BadExpression;
                break :blk inner;
            },
            else => error.BadExpression,
        };
    }

    fn parseUnary(self: *ExprParser) ExprError!*Expr {
        switch (self.peek()) {
            .op => |op| {
                if (op == .sub) {
                    _ = self.next(); // consume unary minus
                    // Fold `-<literal>` into a single negative literal, which
                    // SA accepts directly (e.g. `add a, -2`).
                    switch (self.peek()) {
                        .int => |s| {
                            _ = self.next();
                            const lit = try std.fmt.allocPrint(self.allocator, "-{s}", .{s});
                            return try self.newExpr(.{ .int = lit });
                        },
                        else => {},
                    }
                    const child = try self.parseUnary();
                    return try self.newExpr(.{ .neg = child });
                }
                return error.BadExpression; // unary `+` and others are not in scope
            },
            else => {},
        }
        return try self.parsePrimary();
    }

    fn parseMul(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseUnary();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .mul and op != .div and op != .rem and
                        op != .udiv and op != .urem) break;
                    _ = self.next();
                    const rhs = try self.parseUnary();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        return lhs;
    }

    fn parseAdd(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseMul();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .add and op != .sub) break;
                    _ = self.next();
                    const rhs = try self.parseMul();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        return lhs;
    }

    // Phase 5: shift binds tighter than bitwise ops but looser than additive.
    fn parseShift(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseAdd();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .shl and op != .shr) break;
                    _ = self.next();
                    const rhs = try self.parseAdd();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        return lhs;
    }

    // Phase 5 bitwise tiers: '&' > '^' > '|' (tighter to looser), matching the
    // relative order in C but placed above comparison (see grammar comment).
    fn parseBitAnd(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseShift();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .and_) break;
                    _ = self.next();
                    const rhs = try self.parseShift();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        return lhs;
    }

    fn parseBitXor(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseBitAnd();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .xor_) break;
                    _ = self.next();
                    const rhs = try self.parseBitAnd();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        return lhs;
    }

    fn parseBitOr(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseBitXor();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .or_) break;
                    _ = self.next();
                    const rhs = try self.parseBitXor();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        return lhs;
    }

    fn parseRelational(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseBitOr();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .lt and op != .le and op != .gt and op != .ge and
                        op != .ult and op != .ule and op != .ugt and op != .uge) break;
                    _ = self.next();
                    const rhs = try self.parseBitOr();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        return lhs;
    }

    fn parseExpr(self: *ExprParser) ExprError!*Expr {
        var lhs = try self.parseRelational();
        while (true) {
            switch (self.peek()) {
                .op => |op| {
                    if (op != .eq and op != .ne) break;
                    _ = self.next();
                    const rhs = try self.parseRelational();
                    lhs = try self.newExpr(.{ .bin = .{ .op = op, .lhs = lhs, .rhs = rhs } });
                },
                else => break,
            }
        }
        // Phase 4: right-associative ternary, lowest precedence. The true arm
        // is a full expr (nested ternaries allowed); the false arm recurses
        // here, also giving right associativity. Anything that fails to parse
        // as an expression (e.g. a statement in an arm) is a hard boundary.
        if (self.peek() == .question) {
            _ = self.next(); // consume '?'
            const yes = self.parseExpr() catch return error.BadTernary;
            if (self.next() != .colon) return error.BadTernary;
            const no = self.parseExpr() catch return error.BadTernary;
            lhs = try self.newExpr(.{ .ternary = .{ .cond = lhs, .yes = yes, .no = no } });
        }
        return lhs;
    }
};

/// Parse `src` as a full expression. Returns null when `src` is not an
/// expression the expander owns (plain SA operands are passed through), and a
/// hard error for forms that are explicitly out of scope (floats).
fn parseExpression(allocator: std.mem.Allocator, src: []const u8) !?*Expr {
    var p = ExprParser{ .allocator = allocator, .src = src };
    // Any '?' in an assignment RHS / condition commits to ternary syntax.
    // Pre-scan so a non-expression condition (`slt a, b ? 1 : 2`) is a hard
    // boundary even though the expression parser stops before reaching it.
    p.question_seen = std.mem.indexOfScalar(u8, src, '?') != null;
    const e = p.parseExpr() catch |err| {
        if (err == error.BadMemoryForm) return error.BadMemoryForm;
        if (p.float_seen) return error.FloatOutOfScope;
        // A '?' commits this RHS to ternary syntax: a malformed ternary is a
        // hard boundary (statement in an arm, non-expression condition, ...),
        // never a silent pass-through that lets `sa check` produce a cryptic error.
        if (p.question_seen or err == error.BadTernary) return error.BadTernary;
        return null;
    };
    if (p.float_seen) return error.FloatOutOfScope;
    switch (p.next()) {
        .eof => {},
        else => {
            if (p.question_seen) return error.BadTernary;
            return null; // trailing tokens -> not our expression; pass through
        },
    }
    if (!p.saw_op) {
        // A ternary syntax marker was seen but no operator/parenthesis was
        // consumed: the condition/arms were not a valid expression.
        if (p.question_seen) return error.BadTernary;
        return null; // a bare literal/identifier/call is plain SA
    }
    return e;
}

fn freshName(allocator: std.mem.Allocator, ctx: *Ctx, prefix: []const u8) ![]const u8 {
    const name = try std.fmt.allocPrint(allocator, "{s}{d}", .{ prefix, ctx.expr_counter });
    ctx.expr_counter += 1;
    return name;
}

fn newTemp(allocator: std.mem.Allocator, ctx: *Ctx) ![]const u8 {
    return freshName(allocator, ctx, "__sa2_e_");
}

/// Phase 4 stack slot: a distinct prefix so guardrail checks can recognise a
/// ternary result assignment (`__sa2_t_<N>`) without a separate AST node.
fn newSlot(allocator: std.mem.Allocator, ctx: *Ctx) ![]const u8 {
    return freshName(allocator, ctx, "__sa2_s_");
}

fn newTernResult(allocator: std.mem.Allocator, ctx: *Ctx) ![]const u8 {
    return freshName(allocator, ctx, "__sa2_t_");
}

// Explicit error set breaks the inferred-error-set loop between evalExpr and
// evalCondExpr (each calls the other for a ternary condition).
const EvalError = error{OutOfMemory};

/// Lower `expr` to SA instructions in `out`, returning the operand register
/// (or literal) holding the result. Emitted lines bypass phase-2 tracking:
/// generated temps are implementation details, never auto-released.
fn evalExpr(
    out: *std.array_list.Managed(u8),
    allocator: std.mem.Allocator,
    expr: *Expr,
    indent: []const u8,
    ctx: *Ctx,
) EvalError![]const u8 {
    switch (expr.*) {
        .int => |s| return s,
        .ident => |s| return s,
        .call => |s| {
            const tmp = try newTemp(allocator, ctx);
            try appendLine(out, allocator, "{s}{s} = {s}", .{ indent, tmp, s });
            return tmp;
        },
        .neg => |child| {
            const operand = try evalExpr(out, allocator, child, indent, ctx);
            const tmp = try newTemp(allocator, ctx);
            try appendLine(out, allocator, "{s}{s} = sub 0, {s}", .{ indent, tmp, operand });
            return tmp;
        },
        // Segment 19: each memory form descends to exactly one existing SA
        // instruction (no new opcode, no type inference). Standalone forms
        // take the identity path in expandAssignment; only nested forms use a
        // temp here.
        .mem_load => |m| {
            const tmp = try newTemp(allocator, ctx);
            try appendLine(out, allocator, "{s}{s} = load {s}+{s} as {s}", .{ indent, tmp, m.base, m.off, m.ty });
            return tmp;
        },
        .mem_ptr_add => |m| {
            const tmp = try newTemp(allocator, ctx);
            try appendLine(out, allocator, "{s}{s} = ptr_add {s}, {s}", .{ indent, tmp, m.base, m.off });
            return tmp;
        },
        .mem_stack_alloc => |m| {
            const tmp = try newTemp(allocator, ctx);
            try appendLine(out, allocator, "{s}{s} = stack_alloc {s}", .{ indent, tmp, m.size });
            return tmp;
        },
        .bin => |b| {
            const instr = opInstr(b.op);
            const lhs = try evalExpr(out, allocator, b.lhs, indent, ctx);
            const rhs = try evalExpr(out, allocator, b.rhs, indent, ctx);
            const tmp = try newTemp(allocator, ctx);
            try appendLine(out, allocator, "{s}{s} = {s} {s}, {s}", .{ indent, tmp, instr, lhs, rhs });
            return tmp;
        },
        .ternary => |t| {
            // Reuse the phase-3 condition expansion: a comparison root yields
            // its cmp register directly; any other root gets `ne <v>, 0`.
            const cond_reg = try evalCondExpr(out, allocator, t.cond, indent, ctx);
            const n = ctx.tern_counter;
            ctx.tern_counter += 1;
            const slot = try newSlot(allocator, ctx);

            // Phase-1 stack-slot merge shape: allocate, branch, evaluate only
            // the taken arm into the slot, rejoin, then load the slot.
            try appendLine(out, allocator, "{s}{s} = stack_alloc 8", .{ indent, slot });
            try appendLine(out, allocator, "{s}br {s} -> L_SA2_tern_then_{d}, L_SA2_tern_else_{d}", .{ indent, cond_reg, n, n });
            try appendLine(out, allocator, "L_SA2_tern_then_{d}:", .{n});
            const yes = try evalExpr(out, allocator, t.yes, indent, ctx);
            try appendLine(out, allocator, "{s}store {s}+0, {s} as i64", .{ indent, slot, yes });
            try appendLine(out, allocator, "{s}jmp L_SA2_tern_end_{d}", .{ indent, n });
            try appendLine(out, allocator, "L_SA2_tern_else_{d}:", .{n});
            const no = try evalExpr(out, allocator, t.no, indent, ctx);
            try appendLine(out, allocator, "{s}store {s}+0, {s} as i64", .{ indent, slot, no });
            try appendLine(out, allocator, "L_SA2_tern_end_{d}:", .{n});
            const result = try newTernResult(allocator, ctx);
            try appendLine(out, allocator, "{s}{s} = load {s}+0 as i64", .{ indent, result, slot });
            return result;
        },
    }
}

/// Evaluate an already-parsed condition expression into the boolean register
/// fed to `br`. Shared by `expandCondition` and the ternary condition so both
/// use exactly the phase-3 comparison/thuthiness expansion.
fn evalCondExpr(
    out: *std.array_list.Managed(u8),
    allocator: std.mem.Allocator,
    expr: *Expr,
    indent: []const u8,
    ctx: *Ctx,
) EvalError![]const u8 {
    const reg0 = try evalExpr(out, allocator, expr, indent, ctx);
    const is_cmp = switch (expr.*) {
        .bin => |b| isCompareOp(b.op),
        else => false,
    };
    if (is_cmp) return reg0;
    // A bare identifier is already a boolean register (phase-1 convention);
    // everything else uses the corpus `ne <v>, 0` truthiness form.
    switch (expr.*) {
        .ident => return reg0,
        else => {},
    }
    const reg = try newTemp(allocator, ctx);
    try appendLine(out, allocator, "{s}{s} = ne {s}, 0", .{ indent, reg, reg0 });
    return reg;
}

const CondExpansion = struct {
    prelude: []const u8,
    reg: []const u8,
};

/// Expand a structured condition into instruction lines plus the boolean
/// register to branch on. A comparison root lowers to `<cmp> + br` directly;
/// any other root lowers to arithmetic then `ne <v>, 0` (the truthiness form
/// used by sa_std, e.g. `has_rem = ne rem, 0`).
fn expandCondition(
    allocator: std.mem.Allocator,
    cond_text: []const u8,
    indent: []const u8,
    ctx: *Ctx,
) !CondExpansion {
    if (isIdentifier(cond_text)) return .{ .prelude = "", .reg = cond_text };
    const expr = (try parseExpression(allocator, cond_text)) orelse return error.BadCondition;
    var buf = std.array_list.Managed(u8).init(allocator);
    const reg = try evalCondExpr(&buf, allocator, expr, indent, ctx);
    return .{ .prelude = try buf.toOwnedSlice(), .reg = reg };
}

// ---- Segment 20: `let` declaration marker (pure erasure) -----------------
//
// `let` is a declaration-position marker only: `let name = <existing RHS>`.
// It is consumed and discarded; the de-let'd line is fed through the exact
// same paths as the bare `x = ...` form, so expansion output is byte-for-byte
// identical. No type inference, no mutability modifier, no scope change.
// See SA2-DESIGN.md §53 for the form table and the loud-rejection registry.

fn isLetKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "let")) return false;
    return t.len == 3 or t[3] == ' ' or t[3] == '\t';
}

/// `let` as a standalone word outside declaration position. Quote- and
/// comment-aware so prose/strings never trigger a false boundary.
fn containsLetToken(s: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and c == 'l' and i + 3 <= s.len and
            std.mem.eql(u8, s[i .. i + 3], "let"))
        {
            const before_ok = i == 0 or !(std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_');
            const after_ok = i + 3 == s.len or
                !(std.ascii.isAlphanumeric(s[i + 3]) or s[i + 3] == '_');
            if (before_ok and after_ok) return true;
        }
        i += 1;
    }
    return false;
}

/// Validate a declaration-position `let` line and return the line with the
/// keyword (and only the keyword plus its trailing whitespace) deleted. The
/// original bytes -- including trailing whitespace and indentation -- are
/// preserved so the result is exactly the "remove `let`" form.
fn deLetLine(allocator: std.mem.Allocator, line: []const u8) ![]const u8 {
    const indent = leadingWhitespace(line);
    var p = indent.len;
    if (!std.mem.startsWith(u8, line[p..], "let")) return error.NotLetLine;
    p += 3;
    if (p < line.len and line[p] != ' ' and line[p] != '\t') return error.NotLetLine;
    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
    const rest = line[p..]; // exact suffix, trailing whitespace included
    const core = std.mem.trimEnd(u8, rest, " \t");

    var n: usize = 0;
    while (n < core.len and (std.ascii.isAlphanumeric(core[n]) or core[n] == '_')) n += 1;
    if (n == 0) return error.LetMissingName;
    const name = core[0..n];
    if (!isIdentifier(name)) return error.LetMissingName;
    if (std.mem.eql(u8, name, "mut")) return error.LetMutNotReleased;

    var q = n;
    while (q < core.len and (core[q] == ' ' or core[q] == '\t')) q += 1;
    if (q >= core.len) return error.LetMissingEq;
    if (core[q] == ':') return error.LetTypedAnnotation;
    if (core[q] != '=' or (q + 1 < core.len and core[q + 1] == '=')) return error.LetMissingEq;
    q += 1;
    while (q < core.len and (core[q] == ' ' or core[q] == '\t')) q += 1;
    if (q >= core.len) return error.LetMissingValue;

    return try std.fmt.allocPrint(allocator, "{s}{s}", .{ indent, rest });
}

fn letErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.LetMissingName => "let declaration missing name (expected `let name = value`)",
        error.LetTypedAnnotation => "let type annotation is not released (SA2-DESIGN.md §53)",
        error.LetMutNotReleased => "let mut / mutability modifier is not released (SA2-DESIGN.md §53)",
        error.LetMissingEq => "let declaration missing '=' (expected `let name = value`)",
        error.LetMissingValue => "let declaration missing value (expected `let name = value`)",
        else => "malformed let declaration (SA2-DESIGN.md §53)",
    };
}

// ---- Segment 21: const helpers -------------------------------------------

fn isConstKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "const")) return false;
    return t.len == 5 or t[5] == ' ' or t[5] == '\t';
}

/// Whole-word `const` outside declaration position (quote/comment aware).
/// `@const` is SA's existing native constant and is deliberately not our
/// token; strings and `//` comments never create a false boundary.
fn containsConstToken(s: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and c == 'c' and i + 5 <= s.len and
            std.mem.eql(u8, s[i .. i + 5], "const"))
        {
            const before_ok = i == 0 or
                !(std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_' or s[i - 1] == '@');
            const after_ok = i + 5 == s.len or
                !(std.ascii.isAlphanumeric(s[i + 5]) or s[i + 5] == '_');
            if (before_ok and after_ok) return true;
        }
        i += 1;
    }
    return false;
}

/// Split `const NAME = RHS` into its name and literal/chain RHS. Indentation
/// and trailing whitespace are ignored, but nothing inside the RHS is
/// rewritten here -- the literal token is carried through verbatim.
fn constDeclParts(line: []const u8) !struct { name: []const u8, rhs: []const u8 } {
    const indent = leadingWhitespace(line);
    var p = indent.len;
    if (!std.mem.startsWith(u8, line[p..], "const")) return error.NotConstLine;
    p += 5;
    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
    const core = std.mem.trimEnd(u8, line[p..], " \t");

    var n: usize = 0;
    while (n < core.len and (std.ascii.isAlphanumeric(core[n]) or core[n] == '_')) n += 1;
    if (n == 0) return error.ConstMissingName;
    const name = core[0..n];
    if (!isIdentifier(name)) return error.ConstMissingName;
    if (std.mem.eql(u8, name, "mut")) return error.ConstMutNotReleased;

    var q = n;
    while (q < core.len and (core[q] == ' ' or core[q] == '\t')) q += 1;
    if (q >= core.len) return error.ConstMissingEq;
    if (core[q] == ':') return error.ConstTypedAnnotation;
    if (core[q] != '=' or (q + 1 < core.len and core[q + 1] == '=')) return error.ConstMissingEq;
    q += 1;
    while (q < core.len and (core[q] == ' ' or core[q] == '\t')) q += 1;
    if (q >= core.len) return error.ConstMissingValue;
    return .{ .name = name, .rhs = core[q..] };
}

/// Integer `-?[0-9]+` or float `-?[0-9]+\.[0-9]+`. No hex, no expressions,
/// no strings -- those are non-literal RHS and are rejected loudly.
fn isLiteralToken(s: []const u8) bool {
    var i: usize = 0;
    if (i < s.len and s[i] == '-') i += 1;
    if (i >= s.len) return false;
    var digits: usize = 0;
    while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) digits += 1;
    if (digits == 0) return false;
    if (i < s.len and s[i] == '.') {
        i += 1;
        var frac: usize = 0;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) frac += 1;
        if (frac == 0) return false;
    }
    return i == s.len;
}

/// Innermost-scope-first lookup; cross-scope same names shadow (§8.5).
fn lookupConst(ctx: *const Ctx, name: []const u8) ?[]const u8 {
    var si = ctx.const_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const es = ctx.const_scopes.items[si].entries.items;
        var ei = es.len;
        while (ei > 0) {
            ei -= 1;
            if (std.mem.eql(u8, es[ei].name, name)) return es[ei].literal;
        }
    }
    return null;
}

fn isFutureConst(ctx: *const Ctx, name: []const u8) bool {
    for (ctx.const_scopes.items) |scope| {
        for (scope.future.items) |n| {
            if (std.mem.eql(u8, n, name)) return true;
        }
    }
    return false;
}

fn isConstInCurrentScope(ctx: *const Ctx, name: []const u8) bool {
    if (ctx.const_scopes.items.len == 0) return false;
    const es = ctx.const_scopes.items[ctx.const_scopes.items.len - 1].entries.items;
    for (es) |e| if (std.mem.eql(u8, e.name, name)) return true;
    return false;
}

fn hasAnyConst(ctx: *const Ctx) bool {
    for (ctx.const_scopes.items) |scope| {
        if (scope.entries.items.len != 0 or scope.future.items.len != 0) return true;
    }
    return false;
}

fn resolveConstRhs(
    allocator: std.mem.Allocator,
    ctx: *const Ctx,
    self_name: []const u8,
    rhs: []const u8,
) ![]const u8 {
    if (isLiteralToken(rhs)) return try allocator.dupe(u8, rhs);
    if (isIdentifier(rhs)) {
        if (std.mem.eql(u8, rhs, self_name)) return error.ConstCycle;
        // Chain references may only name constants declared earlier. The
        // visited list is a defensive cycle guard for the general case.
        var cur = rhs;
        var seen = std.array_list.Managed([]const u8).init(allocator);
        while (true) {
            for (seen.items) |s| if (std.mem.eql(u8, s, cur)) return error.ConstCycle;
            try seen.append(cur);
            const lit = lookupConst(ctx, cur) orelse {
                if (isFutureConst(ctx, cur)) return error.ConstUseBeforeDecl;
                return error.ConstUndeclaredRef;
            };
            // Stored literals are always literal tokens today; the loop keeps
            // the chain/cycle rule correct if that ever changes.
            if (isIdentifier(lit)) {
                cur = lit;
                continue;
            }
            return lit;
        }
    }
    return error.ConstNonLiteralRhs;
}

fn constErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.ConstMissingName => "const declaration missing name (expected `const NAME = <literal>`)",
        error.ConstMutNotReleased => "const mut / mutability modifier is not released (SA2-DESIGN.md §59)",
        error.ConstTypedAnnotation => "const type annotation is not released (SA2-DESIGN.md §59)",
        error.ConstMissingEq => "const declaration missing '=' (expected `const NAME = <literal>`)",
        error.ConstMissingValue => "const declaration missing value (expected `const NAME = <literal>`)",
        error.ConstNonLiteralRhs => "const RHS must be an integer/float literal or an already-declared const name (no folding, SA2-DESIGN.md §59)",
        error.ConstUndeclaredRef => "const chain references an undeclared name (SA2-DESIGN.md §59)",
        error.ConstCycle => "const reference cycle / self-reference is not allowed (SA2-DESIGN.md §59)",
        error.ConstRedefinition => "const redefined in the same scope (SA2-DESIGN.md §58/§59)",
        error.ConstUseBeforeDecl => "const used before its declaration (SA2-DESIGN.md §59)",
        error.ConstNotDecl => "const is only allowed as a declaration at line start (SA2-DESIGN.md §57)",
        else => "malformed const declaration (SA2-DESIGN.md §57)",
    };
}

// ---- Segment 24: struct declarations and struct literals -----------------
//
// A struct declaration is a zero-byte-emission, declaration-position table
// entry. A struct literal in an assignment RHS lowers to the exact shape the
// c05 handwritten SA2 uses: `stack_alloc <8*n>` plus one `store` per field at
// offset 8*i. No new instruction, no type inference, no runtime support.
// See SA2-DESIGN.md §61-64.
//
// Field types are deliberately limited to `i64` and previously declared
// struct names: an 8-byte slot is the only shape c05 proves, and a guessed
// width for any other type would be a silent semantic change.

const struct_slot_size: usize = 8;

const StructField = struct {
    name: []const u8,
    type_name: []const u8,
    offset: usize,
};

const StructDecl = struct {
    name: []const u8,
    fields: []StructField,
    size: usize,
    // Segment 38: a synthetic record registered from an enum declaration.
    // Only these records release `ptr` slot reads through dot access.
    is_enum_record: bool = false,
};

/// A name bound by a struct literal in this block. Segment 28 field access
/// reads the field table of `type_name`; no type is inferred from the value.
const StructValue = struct {
    name: []const u8,
    type_name: []const u8,
};

const StructScope = struct {
    decls: std.ArrayListUnmanaged(StructDecl) = .empty,
    values: std.ArrayListUnmanaged(StructValue) = .empty,
};

// ---- Segment 41: struct methods (C-style, data + associated functions) ---
//
// A struct block may declare methods alongside its fields. A method is NOT an
// OOP class member: there is no inheritance, no overriding, no dynamic
// dispatch and no reference identity — the receiver is a plain value binding
// of the declared struct type. Each method lowers to an ordinary top-level
// function named `sa_<Struct>_<method>` (the same `sa_*` protocol-name family
// the Vec method sugar uses), and `x.m(args)` lowers to `call @sa_<Struct>_<m>`
// with the receiver passed as the first argument. See SA2-DESIGN.md §132-136.

/// A method header written inside a struct block:
/// `fn NAME(self: STRUCT[, params]) -> RET:`.
const StructMethodHeader = struct {
    name: []const u8,
    self_type: []const u8,
    params_tail: []const u8, // verbatim text after the `self` param, e.g. ", k: i64"
    ret: []const u8,
    indent: usize, // leading spaces of the header line
    arity: usize, // number of non-self parameters
};

/// A registered method. `body` lines are dedented to the 4-space function-body
/// indent and still contain SA2 sugar (e.g. `self.field`), so lowering the
/// body reuses the existing parseBlock/dot-access paths verbatim.
const StructMethodDef = struct {
    struct_name: []const u8,
    method_name: []const u8,
    lowered_name: []const u8,
    params_tail: []const u8,
    ret: []const u8,
    body: [][]const u8,
    arity: usize,
    line_no: usize,
    emitted: bool = false,
};

fn isStructKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "struct")) return false;
    return t.len == 6 or t[6] == ' ' or t[6] == '\t';
}

/// Whole-word `struct` outside declaration position (quote/comment aware).
fn containsStructToken(s: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and i + 6 <= s.len and std.mem.eql(u8, s[i .. i + 6], "struct")) {
            const before_ok = i == 0 or
                !(std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_' or s[i - 1] == '@');
            const after_ok = i + 6 == s.len or
                !(std.ascii.isAlphanumeric(s[i + 6]) or s[i + 6] == '_');
            if (before_ok and after_ok) return true;
        }
        i += 1;
    }
    return false;
}

/// Innermost-scope-first lookup; a nested block sees outer declarations, and
/// same-name declarations in an inner block shadow (SA2's usual name rule).
fn lookupStruct(ctx: *const Ctx, name: []const u8) ?*const StructDecl {
    // Segment 40: Result is a built-in synthetic enum record whose payload
    // type is fixed by the enclosing function's return annotation. It is not
    // written into a lexical scope, so it survives the nested parseBlocks a
    // `match` arm or a `?` lowering pushes.
    if (std.mem.eql(u8, name, "Result") and ctx.result_payload_ty.len != 0)
        return &ctx.result_record;
    var si = ctx.struct_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const es = ctx.struct_scopes.items[si].decls.items;
        var ei = es.len;
        while (ei > 0) {
            ei -= 1;
            if (std.mem.eql(u8, es[ei].name, name)) return &es[ei];
        }
    }
    return null;
}

/// Innermost-scope-first lookup for segment 28 field access receivers. A
/// later literal binding of the same name shadows an earlier one.
fn lookupStructValue(ctx: *const Ctx, name: []const u8) ?*const StructValue {
    var si = ctx.struct_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const vs = ctx.struct_scopes.items[si].values.items;
        var vi = vs.len;
        while (vi > 0) {
            vi -= 1;
            if (std.mem.eql(u8, vs[vi].name, name)) return &vs[vi];
        }
    }
    return null;
}

fn isOwnStructError(err: anyerror) bool {
    return switch (err) {
        error.StructMissingName, error.StructMalformed, error.StructFieldTypeUnsupported,
        error.StructFieldTypeUndeclared, error.StructDuplicateField, error.StructLiteralDuplicateField,
        error.StructRedefinition, error.StructUndeclaredType, error.StructUnknownField, error.StructFieldTypeMismatch,
        error.StructLiteralBadContext, error.StructLiteralMalformed, error.StructNotDecl,
        error.StructFieldReceiverNotDeclared, error.StructFieldUnknown, error.StructFieldChainUnsupported,
        error.StructFieldTypeNotReleased, error.StructFieldBadContext => true,
        else => false,
    };
}

fn structErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.StructMissingName => "struct declaration missing name (expected `struct NAME { ... }`)",
        error.StructMalformed => "malformed struct declaration or literal (SA2-DESIGN.md §61-64)",
        error.StructFieldTypeUnsupported => "struct field type not released: only `i64` and already-declared struct names form an 8-byte slot (SA2-DESIGN.md §62)",
        error.StructFieldTypeUndeclared => "struct field type must be `i64` or an already-declared struct name",
        error.StructDuplicateField => "duplicate field in struct declaration",
        error.StructLiteralDuplicateField => "duplicate field in struct literal",
        error.StructRedefinition => "struct redefined in the same scope",
        error.StructUndeclaredType => "struct literal names an undeclared type (SA2-DESIGN.md §63)",
        error.StructUnknownField => "struct literal has a field not in the declaration (SA2-DESIGN.md §63)",
        error.StructFieldTypeMismatch => "struct literal field value does not match its declared type (SA2-DESIGN.md §63)",
        error.StructLiteralBadContext => "struct literal is only allowed as an assignment RHS (SA2-DESIGN.md §63)",
        error.StructLiteralMalformed => "malformed struct literal (expected `NAME { field: value, ... }` on one line)",
        error.StructNotDecl => "struct is only allowed as a declaration at line start (SA2-DESIGN.md §61)",
        error.StructFieldReceiverNotDeclared => "`.` field access receiver is not bound by an earlier struct literal (SA2-DESIGN.md §78)",
        error.StructFieldUnknown => "field is not in the receiver's struct declaration (SA2-DESIGN.md §78)",
        error.StructFieldChainUnsupported => "chained field access (`p.inner.x`) is not released; one field per access (SA2-DESIGN.md §79)",
        error.StructFieldTypeNotReleased => "struct-typed field access is not released; only i64 fields have a released slot (SA2-DESIGN.md §79)",
        error.StructFieldBadContext => "struct field access is only allowed as a whole assignment RHS or a bare `p.x = expr` statement (SA2-DESIGN.md §80)",
        else => "struct boundary (SA2-DESIGN.md §61-64, §77-81, §132-136)",
    };
}

/// Segment 41: named, line-numbered boundaries for struct methods.
fn isOwnStructMethodError(err: anyerror) bool {
    return switch (err) {
        error.StructMethodMalformed, error.StructMethodDuplicate,
        error.StructMethodReceiverMismatch, error.StructMethodNameCollision,
        error.StructMethodReceiverNotDeclared, error.StructMethodUnknown,
        error.StructMethodArity, error.StructMethodBadContext => true,
        else => false,
    };
}

fn structMethodErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.StructMethodMalformed => "malformed struct method (expected `fn NAME(self: STRUCT[, params]) -> RET:` inside the struct block)",
        error.StructMethodDuplicate => "duplicate method name in the same struct declaration",
        error.StructMethodReceiverMismatch => "struct method receiver type must equal the enclosing struct declaration",
        error.StructMethodNameCollision => "struct method lowered name collides with an existing top-level function; cannot disambiguate",
        error.StructMethodReceiverNotDeclared => "struct method receiver is not provably bound as that struct type (SA2-DESIGN.md §134)",
        error.StructMethodUnknown => "method is not declared in the receiver's struct",
        error.StructMethodArity => "struct method call argument count does not match its declaration",
        error.StructMethodBadContext => "struct method call is only allowed as a whole assignment RHS or a bare `x.m(...)` statement (SA2-DESIGN.md §134)",
        else => "struct method boundary (SA2-DESIGN.md §132-136)",
    };
}

fn structWordEnd(s: []const u8, start: usize) usize {
    var i = start;
    while (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '_')) i += 1;
    return i;
}

fn skipStructSpace(s: []const u8, start: usize) usize {
    var i = start;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t')) i += 1;
    return i;
}

/// Index of the `}` matching the `{` at `open`, ignoring braces in strings.
/// Nested literals are handled by depth counting; null means unbalanced.
fn findStructClose(s: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    var in_string = false;
    var i = open;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            continue;
        }
        if (in_string) continue;
        if (c == '{') {
            depth += 1;
        } else if (c == '}') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
}

/// Split a comma-separated field list (declaration body or literal body).
/// Commas inside nested `{}` / `()` / strings do not split a field.
fn nextStructComma(s: []const u8, from: usize) ?usize {
    var depth: usize = 0;
    var in_string = false;
    var i = from;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            continue;
        }
        if (in_string) continue;
        switch (c) {
            '{', '(', '[' => depth += 1,
            '}', ')', ']' => {
                if (depth > 0) depth -= 1;
            },
            ',' => if (depth == 0) return i,
            else => {},
        }
    }
    return null;
}

/// Colon separating `name: value` at top level. The first such colon is the
/// separator; a later `:` may belong to a ternary field value.
fn structFieldColon(s: []const u8) ?usize {
    var depth: usize = 0;
    var in_string = false;
    for (s, 0..) |c, i| {
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            continue;
        }
        if (in_string) continue;
        switch (c) {
            '{', '(', '[' => depth += 1,
            '}', ')', ']' => {
                if (depth > 0) depth -= 1;
            },
            ':' => if (depth == 0) return i,
            else => {},
        }
    }
    return null;
}

fn parseStructDeclFields(
    allocator: std.mem.Allocator,
    ctx: *const Ctx,
    body: []const u8,
) ![]StructField {
    var fields = std.array_list.Managed(StructField).init(allocator);
    var from: usize = 0;
    while (true) {
        const comma = nextStructComma(body, from);
        const end = comma orelse body.len;
        const seg = trim(body[from..end]);
        if (seg.len != 0) {
            const colon = structFieldColon(seg) orelse return error.StructMalformed;
            const name = trim(seg[0..colon]);
            const type_name = trim(seg[colon + 1 ..]);
            if (!isIdentifier(name) or !isIdentifier(type_name)) return error.StructMalformed;
            if (!std.mem.eql(u8, type_name, "i64") and lookupStruct(ctx, type_name) == null) {
                if (std.mem.eql(u8, type_name, "ptr") or std.mem.eql(u8, type_name, "i32") or
                    std.mem.eql(u8, type_name, "u64") or std.mem.eql(u8, type_name, "u8"))
                    return error.StructFieldTypeUnsupported;
                return error.StructFieldTypeUndeclared;
            }
            for (fields.items) |f| {
                if (std.mem.eql(u8, f.name, name)) return error.StructDuplicateField;
            }
            try fields.append(.{
                .name = name,
                .type_name = type_name,
                .offset = fields.items.len * struct_slot_size,
            });
        }
        if (comma == null) break;
        from = comma.? + 1;
    }
    return try fields.toOwnedSlice();
}

/// `sa_<Struct>_<method>` — the same `sa_*` protocol-name family as the Vec
/// method sugar (`sa_vec_new`, `sa_vec_push`, ...). No `__sa2_` prefix: that
/// prefix is reserved in *input*, and the hand-written oracle must be able to
/// spell the same top-level function name verbatim.
fn structMethodLoweredName(allocator: std.mem.Allocator, struct_name: []const u8, method_name: []const u8) ![]const u8 {
    return std.fmt.allocPrint(allocator, "sa_{s}_{s}", .{ struct_name, method_name });
}

/// Parse one method header line inside a struct block:
/// `fn NAME(self: STRUCT[, params]) -> RET:`. The first parameter must be
/// spelled `self: <STRUCT>`; its type is checked against the enclosing
/// declaration by `parseStructDecl`. Extra parameters and the return type are
/// copied verbatim into the generated top-level function header.
fn parseStructMethodHeader(t_in: []const u8) ?StructMethodHeader {
    const t = trim(t_in);
    if (!std.mem.startsWith(u8, t, "fn ") or !std.mem.endsWith(u8, t, ":")) return null;
    const rest = t[3 .. t.len - 1];
    const open = std.mem.indexOfScalar(u8, rest, '(') orelse return null;
    const name = trim(rest[0..open]);
    if (!isIdentifier(name)) return null;
    const close = std.mem.lastIndexOfScalar(u8, rest, ')') orelse return null;
    if (close < open) return null;
    const params = rest[open + 1 .. close];
    const tail_after = trim(rest[close + 1 ..]);
    const arrow = std.mem.indexOf(u8, tail_after, "->") orelse return null;
    const ret = trim(tail_after[arrow + 2 ..]);
    if (ret.len == 0) return null;
    for (ret) |c| if (std.ascii.isWhitespace(c) or c == ',') return null;
    // First parameter: `self: TYPE` (optional leading `&`/`^` is not allowed
    // here — the receiver is a plain value).
    const first_comma = std.mem.indexOfScalar(u8, params, ',');
    const self_param = trim(params[0 .. first_comma orelse params.len]);
    const sc = std.mem.indexOfScalar(u8, self_param, ':') orelse return null;
    const self_name = trim(self_param[0..sc]);
    const self_type = trim(self_param[sc + 1 ..]);
    if (!std.mem.eql(u8, self_name, "self") or !isIdentifier(self_type)) return null;
    var arity: usize = 0;
    if (first_comma) |c| {
        const tail = trim(params[c + 1 ..]);
        if (tail.len == 0) return null; // trailing comma with no parameters
        var it = std.mem.splitScalar(u8, tail, ',');
        while (it.next()) |part| {
            const p = trim(part);
            if (p.len == 0 or std.mem.indexOfScalar(u8, p, ':') == null) return null;
            arity += 1;
        }
    }
    return .{
        .name = name,
        .self_type = self_type,
        .params_tail = if (first_comma) |c| params[c..] else "",
        .ret = ret,
        .indent = leadingWhitespace(t_in).len,
        .arity = arity,
    };
}

/// Consume `struct NAME { ... }` (single-line, one-field-per-line, or with
/// methods) at declaration position. `idx` finishes on the closing line; the
/// caller advances past it. The declaration's fields emit no bytes; any
/// methods are registered in `ctx.method_defs` for `parseBlock` to emit as
/// ordinary top-level functions.
fn parseStructDecl(
    allocator: std.mem.Allocator,
    lines: []const []const u8,
    idx: *usize,
    ctx: *Ctx,
) !void {
    const header_line = lines[idx.*];
    const t = trim(header_line);
    var p = skipStructSpace(t, 6);
    const name_end = structWordEnd(t, p);
    if (name_end == p) return error.StructMissingName;
    const name = t[p..name_end];
    if (!isIdentifier(name)) return error.StructMissingName;
    p = skipStructSpace(t, name_end);
    if (p >= t.len or t[p] != '{') return error.StructMalformed;
    p += 1;

    var fields_text = std.array_list.Managed(u8).init(allocator);
    const PendingMethod = struct {
        header: StructMethodHeader,
        body: [][]const u8,
        line_no: usize,
    };
    var methods = std.array_list.Managed(PendingMethod).init(allocator);

    const tail = t[p..];
    if (std.mem.indexOfScalar(u8, tail, '}')) |close| {
        // Single-line struct: fields only, no methods (legacy shape).
        try fields_text.appendSlice(tail[0..close]);
    } else {
        try fields_text.appendSlice(tail);
        try fields_text.append(' ');
        var li = idx.* + 1;
        while (li < lines.len) {
            const line = lines[li];
            const lt = trim(line);
            if (lt.len == 0) {
                li += 1;
                continue;
            }
            if (lt[0] == '}') break;
            if (parseStructMethodHeader(line)) |mh| {
                if (!std.mem.eql(u8, mh.self_type, name))
                    return error.StructMethodReceiverMismatch;
                var body = std.array_list.Managed([]const u8).init(allocator);
                var j = li + 1;
                while (j < lines.len) {
                    const bl = lines[j];
                    if (trim(bl).len == 0) {
                        j += 1;
                        continue;
                    }
                    if (leadingWhitespace(bl).len <= mh.indent) break;
                    // Dedent by the method header's indent so the body sits
                    // at the ordinary 4-space function-body indent.
                    try body.append(if (bl.len >= mh.indent) bl[mh.indent..] else trim(bl));
                    j += 1;
                }
                if (body.items.len == 0) return error.StructMethodMalformed;
                try methods.append(.{
                    .header = mh,
                    .body = try body.toOwnedSlice(),
                    .line_no = li + 1,
                });
                li = j;
                continue;
            }
            try fields_text.appendSlice(lt);
            try fields_text.append(' ');
            li += 1;
        }
        if (li >= lines.len) return error.StructMalformed;
        idx.* = li; // closing line; caller advances past it
    }

    const fields = try parseStructDeclFields(allocator, ctx, fields_text.items);
    const decl = StructDecl{
        .name = name,
        .fields = fields,
        .size = fields.len * struct_slot_size,
        .is_enum_record = false,
    };
    if (ctx.struct_scopes.items.len == 0) return error.StructMalformed;
    const scope = &ctx.struct_scopes.items[ctx.struct_scopes.items.len - 1];
    for (scope.decls.items) |old| {
        if (std.mem.eql(u8, old.name, decl.name)) return error.StructRedefinition;
    }
    // Register every method before any body is emitted, so one method may
    // call another regardless of their order inside the block.
    for (methods.items, 0..) |m, mi| {
        for (methods.items[0..mi]) |prev| {
            if (std.mem.eql(u8, prev.header.name, m.header.name))
                return error.StructMethodDuplicate;
        }
    }
    for (methods.items) |m| {
        const lowered = try structMethodLoweredName(allocator, name, m.header.name);
        if (lookupFunc(ctx, lowered) != null) return error.StructMethodNameCollision;
        for (ctx.method_defs.items) |old| {
            if (std.mem.eql(u8, old.lowered_name, lowered))
                return error.StructMethodNameCollision;
        }
        try ctx.method_defs.append(allocator, .{
            .struct_name = name,
            .method_name = m.header.name,
            .lowered_name = lowered,
            .params_tail = m.header.params_tail,
            .ret = m.header.ret,
            .body = m.body,
            .arity = m.header.arity,
            .line_no = m.line_no,
        });
    }
    try scope.decls.append(allocator, decl);
    // Segment 42: file-wide type registry for `impl` targets. Lexical scopes
    // are popped after parsing, so this list survives for the final check.
    var type_known = false;
    for (ctx.all_type_names.items) |n| if (std.mem.eql(u8, n, decl.name)) {
        type_known = true;
        break;
    };
    if (!type_known) try ctx.all_type_names.append(allocator, decl.name);
}

/// Emit one registered method as an ordinary top-level function at the point
/// where its struct was declared. `self` is bound as a struct value in the
/// current scope, so `self.field` in the body reuses the segment-28 dot-access
/// lowering verbatim; all other body lines reuse the normal parseBlock paths.
fn emitStructMethod(
    allocator: std.mem.Allocator,
    nodes: *std.array_list.Managed(Node),
    def: *const StructMethodDef,
    ctx: *Ctx,
) anyerror!void {
    // Copy everything needed before the recursive parseBlock, which may grow
    // ctx.method_defs and ctx.struct_scopes and invalidate pointers into them.
    const lowered_name = def.lowered_name;
    const params_tail = def.params_tail;
    const ret = def.ret;
    const struct_name = def.struct_name;
    const body = def.body;

    try nodes.append(.{ .raw = try std.fmt.allocPrint(allocator,
        "@{s}(self: ptr{s}) -> {s}:", .{ lowered_name, params_tail, ret }) });
    // The hand-written oracle spells an explicit `L_ENTRY:`; emit the same.
    if (body.len == 0 or !isEntryLabelLine(trim(body[0])))
        try nodes.append(.{ .raw = "L_ENTRY:" });

    // Bind `self` in the current (outer) struct scope; the recursive
    // parseBlock pushes its own inner scope and sees this binding by walking
    // outward. Save the length so the binding can be removed afterwards even
    // if the body parse fails.
    const outer = ctx.struct_scopes.items.len - 1;
    const saved = ctx.struct_scopes.items[outer].values.items.len;
    try ctx.struct_scopes.items[outer].values.append(allocator, .{
        .name = "self", .type_name = struct_name,
    });
    defer {
        const cur = ctx.struct_scopes.items.len - 1;
        ctx.struct_scopes.items[cur].values.shrinkRetainingCapacity(saved);
    }

    var bi: usize = 0;
    const body_nodes = try parseBlock(allocator, body, &bi, ctx, false);
    if (bi != body.len) return error.StructMethodMalformed; // stray `}` in body
    try nodes.appendSlice(body_nodes);
}

fn lookupStructMethod(ctx: *const Ctx, type_name: []const u8, method: []const u8) ?*const StructMethodDef {
    for (ctx.method_defs.items) |*d| {
        if (std.mem.eql(u8, d.struct_name, type_name) and
            std.mem.eql(u8, d.method_name, method)) return d;
    }
    return null;
}

fn structMethodNameExists(ctx: *const Ctx, method: []const u8) bool {
    for (ctx.method_defs.items) |*d| {
        if (std.mem.eql(u8, d.method_name, method)) return true;
    }
    return false;
}

/// Lower `x.m(args)` to `call @sa_<Struct>_<m>(x, args)` (receiver first,
/// C-style). The receiver must be a provable struct binding; arity and plain
/// arguments are checked, never inferred.
fn lowerStructMethodCall(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    call: VecCall,
    lhs: ?[]const u8,
    indent: []const u8,
    ctx: *const Ctx,
) !void {
    const value = lookupStructValue(ctx, call.recv) orelse return error.StructMethodReceiverNotDeclared;
    const def = lookupStructMethod(ctx, value.type_name, call.method) orelse return error.StructMethodUnknown;
    if (call.args.len != def.arity) return error.StructMethodArity;
    for (call.args) |arg| {
        if (!isIdentifier(arg) and !isVecIntLiteral(arg)) return error.StructMethodMalformed;
    }
    const args_joined = try std.mem.join(allocator, ", ", call.args);
    const all_args = if (args_joined.len == 0)
        try allocator.dupe(u8, call.recv)
    else
        try std.fmt.allocPrint(allocator, "{s}, {s}", .{ call.recv, args_joined });
    if (lhs) |l| {
        try appendLine(out, allocator, "{s}{s} = call @{s}({s})", .{ indent, l, def.lowered_name, all_args });
    } else {
        try appendLine(out, allocator, "{s}call @{s}({s})", .{ indent, def.lowered_name, all_args });
    }
}

/// A `.name(` on a provable struct receiver that the whole-RHS/bare path did
/// not consume is a loud bad-context boundary (never raw pass-through). Vec
/// and string receivers are left to their own paths.
fn hasBadStructMethodSurface(line: []const u8, ctx: *const Ctx) bool {
    const t = trim(line);
    if (std.mem.startsWith(u8, t, "@import") or std.mem.startsWith(u8, t, "//")) return false;
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) : (i += 1) {
        const c = line[i];
        if (c == '"' and (i == 0 or line[i - 1] != '\\')) {
            in_string = !in_string;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < line.len and line[i + 1] == '/') return false;
        if (!in_string and c == '.' and i > 0) {
            var start = i - 1;
            while (start > 0 and (std.ascii.isAlphanumeric(line[start - 1]) or line[start - 1] == '_')) start -= 1;
            const recv = line[start..i];
            if (!std.ascii.isAlphabetic(recv[0]) and recv[0] != '_') continue;
            if (lookupStructValue(ctx, recv) == null) continue;
            var p = i + 1;
            const name_start = p;
            while (p < line.len and (std.ascii.isAlphanumeric(line[p]) or line[p] == '_')) p += 1;
            if (p == name_start) continue;
            var q = p;
            while (q < line.len and (line[q] == ' ' or line[q] == '\t')) q += 1;
            if (q < line.len and line[q] == '(' and structMethodNameExists(ctx, line[name_start..p])) return true;
        }
    }
    return false;
}

/// The head of a struct literal: `NAME {`, with the body's end index.
const StructLiteralHead = struct {
    type_name: []const u8,
    body_start: usize,
    close: usize,
};

fn parseStructLiteralHead(s: []const u8) ?StructLiteralHead {
    const t = trim(s);
    if (t.len == 0 or !(std.ascii.isAlphabetic(t[0]) or t[0] == '_')) return null;
    const name_end = structWordEnd(t, 0);
    const p = skipStructSpace(t, name_end);
    if (p >= t.len or t[p] != '{') return null;
    const close = findStructClose(t, p) orelse return null;
    return .{ .type_name = t[0..name_end], .body_start = p + 1, .close = close };
}

const SuppliedField = struct { name: []const u8, value: []const u8 };

fn parseSuppliedFields(allocator: std.mem.Allocator, body: []const u8) ![]SuppliedField {
    var fields = std.array_list.Managed(SuppliedField).init(allocator);
    var from: usize = 0;
    while (true) {
        const comma = nextStructComma(body, from);
        const end = comma orelse body.len;
        const seg = trim(body[from..end]);
        if (seg.len != 0) {
            const colon = structFieldColon(seg) orelse return error.StructLiteralMalformed;
            const name = trim(seg[0..colon]);
            const value = trim(seg[colon + 1 ..]);
            if (!isIdentifier(name) or value.len == 0) return error.StructLiteralMalformed;
            for (fields.items) |f| if (std.mem.eql(u8, f.name, name)) return error.StructLiteralDuplicateField;
            try fields.append(.{ .name = name, .value = value });
        }
        if (comma == null) break;
        from = comma.? + 1;
    }
    return try fields.toOwnedSlice();
}

fn newStructRecordName(allocator: std.mem.Allocator, ctx: *Ctx) ![]const u8 {
    return freshName(allocator, ctx, "__sa2_sr_");
}

/// Lower a scalar field value to an operand, reusing the phase-3/4/5/6
/// expression machinery. `as i64` is accepted and erased (the store already
/// carries the slot type); any other `as T`, a string, or a struct literal in
/// a scalar slot is a loud type mismatch. No type inference is performed.
fn lowerStructScalarValue(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    value: []const u8,
    indent: []const u8,
    ctx: *Ctx,
) ![]const u8 {
    var v = trim(value);
    if (std.mem.indexOf(u8, v, " as ")) |as_pos| {
        const ty = trim(v[as_pos + 4 ..]);
        if (!isIdentifier(ty) or !std.mem.eql(u8, ty, "i64")) return error.StructFieldTypeMismatch;
        v = trim(v[0..as_pos]);
    }
    if (v.len == 0 or std.mem.indexOfScalar(u8, v, '"') != null) return error.StructFieldTypeMismatch;
    if (parseStructLiteralHead(v) != null) return error.StructFieldTypeMismatch;

    var expr: ?*Expr = try parseExpression(allocator, v);
    if (expr == null) {
        var p = ExprParser{ .allocator = allocator, .src = v };
        const e = p.parseExpr() catch return error.StructFieldTypeMismatch;
        if (p.next() != .eof) return error.StructFieldTypeMismatch;
        expr = e;
    }
    var buf = std.array_list.Managed(u8).init(allocator);
    const operand = try evalExpr(&buf, allocator, expr.?, indent, ctx);
    try out.appendSlice(buf.items);
    return operand;
}

/// Lower `NAME { f: v, ... }` into `base = stack_alloc <size>` plus one store
/// per declared field, in DECLARATION order. Absent fields get an explicit
/// deterministic zero store; nested literals are lowered at their field's
/// turn, before the store that uses them.
fn lowerStructLiteral(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    rhs: []const u8,
    indent: []const u8,
    base_name: []const u8,
    ctx: *Ctx,
) !void {
    const head = parseStructLiteralHead(rhs) orelse return error.StructLiteralMalformed;
    const decl = lookupStruct(ctx, head.type_name) orelse return error.StructUndeclaredType;
    const tail = trim(rhs[head.close + 1 ..]);
    if (tail.len != 0 and !std.mem.startsWith(u8, tail, "//")) return error.StructLiteralMalformed;

    const supplied = try parseSuppliedFields(allocator, rhs[head.body_start..head.close]);
    // An extra field is never silently dropped: field names are matched
    // against the declaration, not assigned by position (§63).
    for (supplied) |sf| {
        var known = false;
        for (decl.fields) |field| {
            if (std.mem.eql(u8, field.name, sf.name)) {
                known = true;
                break;
            }
        }
        if (!known) return error.StructUnknownField;
    }
    try appendLine(out, allocator, "{s}{s} = stack_alloc {d}", .{ indent, base_name, decl.size });
    for (decl.fields) |field| {
        var operand: []const u8 = "0";
        var store_ty: []const u8 = "i64";
        for (supplied) |sf| {
            if (std.mem.eql(u8, sf.name, field.name)) {
                if (std.mem.eql(u8, field.type_name, "i64")) {
                    operand = try lowerStructScalarValue(allocator, out, sf.value, indent, ctx);
                } else {
                    const nested = parseStructLiteralHead(sf.value) orelse return error.StructFieldTypeMismatch;
                    if (!std.mem.eql(u8, nested.type_name, field.type_name)) return error.StructFieldTypeMismatch;
                    const nested_tail = trim(sf.value[nested.close + 1 ..]);
                    if (nested_tail.len != 0 and !std.mem.startsWith(u8, nested_tail, "//"))
                        return error.StructLiteralMalformed;
                    const inner = try newStructRecordName(allocator, ctx);
                    try lowerStructLiteral(allocator, out, sf.value, indent, inner, ctx);
                    operand = inner;
                    store_ty = "ptr";
                }
                break;
            }
        }
        try appendLine(out, allocator, "{s}store {s}+{d}, {s} as {s}", .{
            indent, base_name, field.offset, operand, store_ty,
        });
    }
}

/// Plain assignment with an identifier LHS; used to spot literal RHS.
fn assignmentLiteralRhs(t: []const u8) ?struct { name: []const u8, rhs: []const u8 } {
    const eq = std.mem.indexOfScalar(u8, t, '=') orelse return null;
    if (eq == 0 or t[eq - 1] == '=' or t[eq - 1] == '!' or
        t[eq - 1] == '<' or t[eq - 1] == '>') return null;
    const name = trim(t[0..eq]);
    if (!isIdentifier(name)) return null;
    return .{ .name = name, .rhs = trim(t[eq + 1 ..]) };
}

/// Scan for a declared struct type followed by `{` outside strings/comments.
/// `allowed_at` is the byte offset of the one literal that is a recognised
/// assignment RHS; every other occurrence is a bad context.
fn hasBadStructLiteral(line: []const u8, ctx: *const Ctx) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) {
        const c = line[i];
        if (c == '"' and (i == 0 or line[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < line.len and line[i + 1] == '/') return false;
        if (!in_string and (std.ascii.isAlphabetic(c) or c == '_')) {
            const start = i;
            const end = structWordEnd(line, i);
            if (lookupStruct(ctx, line[start..end]) != null) {
                const p = skipStructSpace(line, end);
                if (p < line.len and line[p] == '{') return true;
            }
            i = end;
            continue;
        }
        i += 1;
    }
    return false;
}

// ---- Segment 28: struct field dot access --------------------------------
//
// `p.x` / `p.x = expr` are pure structural descents onto the record laid out
// by segment 24. Receiver, field name, slot offset and scalar type all come
// from the source-visible declaration; nothing is inferred, and no new SA
// instruction is emitted. See SA2-DESIGN.md §77-81.

const StructFieldAccess = struct {
    recv: []const u8,
    field: []const u8,
    chain: bool,
};

/// Cover `<recv>.<field>` as a whole RHS (a trailing `//` comment is allowed).
/// A method call `<recv>.<method>(...)` is not a field access: it is left to
/// the Vec path. A second dot is flagged as a chain so it can be rejected
/// loudly instead of being silently cut short.
fn structFieldAccessParts(rhs_in: []const u8) ?StructFieldAccess {
    const s = stripVecTrailingComment(rhs_in);
    const dot = std.mem.indexOfScalar(u8, s, '.') orelse return null;
    const recv = trim(s[0..dot]);
    if (!isIdentifier(recv)) return null;
    const rest = std.mem.trimStart(u8, s[dot + 1 ..], " \t");
    const second = std.mem.indexOfScalar(u8, rest, '.');
    const field = trim(rest[0 .. second orelse rest.len]);
    if (!isIdentifier(field)) return null;
    if (second == null and trim(rest[field.len..]).len != 0) return null;
    return .{ .recv = recv, .field = field, .chain = second != null };
}

/// Plain `LHS = RHS` only; `+=` / `==` / `!=` / comparisons are not writes.
fn plainAssignEq(t: []const u8) ?usize {
    for (t, 0..) |c, i| {
        if (c != '=') continue;
        if (i == 0) return i;
        const prev = t[i - 1];
        if (prev == '=' or prev == '!' or prev == '<' or prev == '>' or
            prev == '+' or prev == '-' or prev == '*' or prev == '/' or
            prev == '%') continue;
        return i;
    }
    return null;
}

fn structFieldDecl(ctx: *const Ctx, value: *const StructValue, field: []const u8) ?StructField {
    const decl = lookupStruct(ctx, value.type_name) orelse return null;
    for (decl.fields) |f| {
        if (std.mem.eql(u8, f.name, field)) return f;
    }
    return null;
}

/// Emit `lhs = load recv+OFF as i64`, byte-identical to the hand-written form.
/// Segment 38: a `ptr` slot is released only on synthetic enum records, and
/// emits the byte-identical `load recv+OFF as ptr`; ordinary struct records
/// keep the exact i64-only rule they had before.
fn lowerStructFieldRead(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    recv: []const u8,
    field: []const u8,
    lhs: []const u8,
    indent: []const u8,
    ctx: *const Ctx,
) !void {
    const value = lookupStructValue(ctx, recv) orelse return error.StructFieldReceiverNotDeclared;
    const f = structFieldDecl(ctx, value, field) orelse return error.StructFieldUnknown;
    var slot_ty: []const u8 = "i64";
    if (std.mem.eql(u8, f.type_name, "ptr")) {
        const decl = lookupStruct(ctx, value.type_name) orelse return error.StructFieldUnknown;
        if (!decl.is_enum_record) return error.StructFieldTypeNotReleased;
        slot_ty = "ptr";
    } else if (!std.mem.eql(u8, f.type_name, "i64")) {
        return error.StructFieldTypeNotReleased;
    }
    try appendLine(out, allocator, "{s}{s} = load {s}+{d} as {s}", .{
        indent, lhs, recv, f.offset, slot_ty,
    });
}

/// Emit `store recv+OFF, operand as i64`; the RHS reuses the existing
/// expression layer (including the optional `as i64` erasure) verbatim.
fn lowerStructFieldWrite(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    recv: []const u8,
    field: []const u8,
    rhs: []const u8,
    indent: []const u8,
    ctx: *Ctx,
) !void {
    const value = lookupStructValue(ctx, recv) orelse return error.StructFieldReceiverNotDeclared;
    const f = structFieldDecl(ctx, value, field) orelse return error.StructFieldUnknown;
    if (!std.mem.eql(u8, f.type_name, "i64")) return error.StructFieldTypeNotReleased;
    const operand = try lowerStructScalarValue(allocator, out, rhs, indent, ctx);
    try appendLine(out, allocator, "{s}store {s}+{d}, {s} as i64", .{
        indent, recv, f.offset, operand,
    });
}

/// Any `<ident>.<ident>` left on a line no sugar consumed is a loud boundary.
/// Method calls (`.push(`, `.len()`) and decimal literals (`3.14`) are not
/// field accesses; strings and `//` comments are skipped verbatim.
fn hasBadStructFieldSurface(line: []const u8) bool {
    const t = trim(line);
    if (std.mem.startsWith(u8, t, "@import") or std.mem.startsWith(u8, t, "//")) return false;
    var in_string = false;
    var i: usize = 0;
    while (i < line.len) : (i += 1) {
        const c = line[i];
        if (c == '"' and (i == 0 or line[i - 1] != '\\')) {
            in_string = !in_string;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < line.len and line[i + 1] == '/') return false;
        if (in_string or c != '.' or i == 0) continue;
        var start = i - 1;
        while (start > 0 and (std.ascii.isAlphanumeric(line[start - 1]) or line[start - 1] == '_')) start -= 1;
        if (!std.ascii.isAlphabetic(line[start]) and line[start] != '_') continue; // e.g. 3.14
        if (i + 1 >= line.len or !(std.ascii.isAlphabetic(line[i + 1]) or line[i + 1] == '_')) continue;
        var j = i + 1;
        while (j < line.len and (std.ascii.isAlphanumeric(line[j]) or line[j] == '_')) j += 1;
        var k = j;
        while (k < line.len and (line[k] == ' ' or line[k] == '\t')) k += 1;
        if (k < line.len and line[k] == '(') continue; // a method call, not a field
        return true;
    }
    return false;
}

// ---- Segment 38: enumerated types and variant construction --------------
//
// `enum NAME { Variant(field: i64|ptr, ...), ... }` is a declaration-position
// table entry that emits no bytes. A variant carries an ordered list of named
// payload fields, each one 8-byte slot. The record is `1 + widest payload`
// slots: slot 0 holds the variant's declaration index as an i64 tag, and
// payload slots follow immediately at +8, +16, ... . `x = NAME.Variant(...)`
// lowers to `stack_alloc` plus deterministic stores, byte-identical to the
// hand-written form. Reads go through the existing segment-28 struct
// dot-access lowering against a synthetic record declaration. No inference,
// no ownership tracking, no new SA instruction.

const EnumPayloadField = struct {
    name: []const u8,
    type_name: []const u8,
    slot: usize,
};

const EnumVariant = struct {
    name: []const u8,
    index: usize,
    payload: []EnumPayloadField,
};

const EnumDecl = struct {
    name: []const u8,
    variants: []EnumVariant,
    width: usize, // slots: 1 + widest payload width
};

const EnumScope = struct {
    decls: std.ArrayListUnmanaged(EnumDecl) = .empty,
};

const EnumCtor = struct {
    enum_name: []const u8,
    variant_name: []const u8,
    args: []const u8,
};

fn isEnumKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "enum")) return false;
    return t.len == 4 or t[4] == ' ' or t[4] == '\t';
}

/// Whole-word `enum` outside declaration position (quote/comment aware).
fn containsEnumToken(s: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and i + 4 <= s.len and std.mem.eql(u8, s[i .. i + 4], "enum")) {
            const before_ok = i == 0 or
                !(std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_' or s[i - 1] == '@');
            const after_ok = i + 4 == s.len or
                !(std.ascii.isAlphanumeric(s[i + 4]) or s[i + 4] == '_');
            if (before_ok and after_ok) return true;
        }
        i += 1;
    }
    return false;
}

fn enumWordEnd(s: []const u8, start: usize) usize {
    var i = start;
    while (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '_')) i += 1;
    return i;
}

fn skipEnumSpace(s: []const u8, start: usize) usize {
    var i = start;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t')) i += 1;
    return i;
}

fn isEnumFieldType(t: []const u8) bool {
    return std.mem.eql(u8, t, "i64") or std.mem.eql(u8, t, "ptr");
}

fn isOwnEnumError(err: anyerror) bool {
    return switch (err) {
        error.EnumMissingName, error.EnumMalformed, error.EnumNoVariants,
        error.EnumRedefinition, error.EnumDuplicateVariant, error.EnumDuplicateField,
        error.EnumPayloadTypeUnsupported, error.EnumNotDecl,
        error.EnumConstructionMalformed, error.EnumUndeclared, error.EnumNotProvable,
        error.EnumVariantUnknown, error.EnumPayloadArity, error.EnumPayloadTypeMismatch,
        error.EnumConstructionBadContext, error.ResultReserved => true,
        else => false,
    };
}

fn enumErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.EnumMissingName => "enum declaration missing name (expected `enum NAME { ... }`)",
        error.EnumMalformed => "malformed enum declaration (expected `enum NAME { Variant(field: i64|ptr, ...) }`)",
        error.EnumNoVariants => "enum declaration has no variants",
        error.EnumRedefinition => "enum redefined in the same scope, or name already used by a struct",
        error.EnumDuplicateVariant => "duplicate variant in enum declaration",
        error.EnumDuplicateField => "duplicate payload field name in enum declaration",
        error.EnumPayloadTypeUnsupported => "enum payload type not released: only `i64` and `ptr` form an 8-byte slot",
        error.EnumNotDecl => "enum is only allowed as a declaration at line start (SA2-DESIGN.md §117)",
        error.EnumConstructionMalformed => "malformed variant construction (expected `x = NAME.Variant(v, ...)`)",
        error.EnumUndeclared => "variant construction names an enum that was never declared",
        error.EnumNotProvable => "variant construction names an enum declared but not provable at this site",
        error.EnumVariantUnknown => "variant is not in the enum declaration",
        error.EnumPayloadArity => "variant construction supplied the wrong number of payload values",
        error.EnumPayloadTypeMismatch => "variant payload value does not match its declared slot type",
        error.EnumConstructionBadContext => "variant construction is only allowed as a whole assignment RHS",
        error.ResultReserved => "Result is a built-in enum; do not declare it (SA2-DESIGN.md §127)",
        else => "enum boundary (SA2-DESIGN.md §117-121)",
    };
}

/// Innermost-scope-first lookup; nested blocks see outer declarations and
/// same-name inner declarations shadow them (SA2's usual name rule).
fn lookupEnum(ctx: *const Ctx, name: []const u8) ?*const EnumDecl {
    // Segment 40: built-in Result (see lookupStruct).
    if (std.mem.eql(u8, name, "Result") and ctx.result_payload_ty.len != 0)
        return &ctx.result_enum;
    var si = ctx.enum_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const ds = ctx.enum_scopes.items[si].decls.items;
        var di = ds.len;
        while (di > 0) {
            di -= 1;
            if (std.mem.eql(u8, ds[di].name, name)) return &ds[di];
        }
    }
    return null;
}

fn isEnumDeclaredAnywhere(ctx: *const Ctx, name: []const u8) bool {
    if (std.mem.eql(u8, name, "Result") and ctx.result_payload_ty.len != 0) return true;
    for (ctx.enum_names.items) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

/// A `base.variant(...)` shape is an enum construction only when it is not
/// already owned by another sugar (Vec method, struct/string receiver). This
/// keeps the existing Vec/struct surfaces byte-identical while still refusing
/// a never-declared enum name loudly.
fn isEnumCtorSurface(ctx: *const Ctx, ctor: EnumCtor) bool {
    if (lookupEnum(ctx, ctor.enum_name) != null or
        isEnumDeclaredAnywhere(ctx, ctor.enum_name)) return true;
    if (lookupVec(ctx, ctor.enum_name) != null or lookupVecValue(ctx, ctor.enum_name) != null)
        return false;
    if (lookupStructValue(ctx, ctor.enum_name) != null or lookupString(ctx, ctor.enum_name) != null)
        return false;
    const vec_methods = [_][]const u8{ "new", "push", "len", "ptr", "get", "set" };
    for (vec_methods) |m| if (std.mem.eql(u8, ctor.variant_name, m)) return false;
    // Segment 41: a known struct method name is a method call, never an enum
    // variant construction — even when the receiver is not provable (the
    // method path then emits its own loud receiver diagnostic).
    if (structMethodNameExists(ctx, ctor.variant_name)) return false;
    return true;
}

fn addEnumName(allocator: std.mem.Allocator, ctx: *Ctx, name: []const u8) !void {
    if (!isEnumDeclaredAnywhere(ctx, name)) try ctx.enum_names.append(allocator, name);
}

/// File-wide name pre-scan: a construction may only name an enum whose
/// declaration is statically visible at that site. A name that exists in the
/// file but is out of scope / declared later is a `EnumNotProvable` boundary,
/// never a guessed record layout.
fn prescanEnumNames(allocator: std.mem.Allocator, ctx: *Ctx, lines: []const []const u8) !void {
    for (lines) |line| {
        const t = trim(line);
        if (!isEnumKeywordAt(t)) continue;
        const p = skipEnumSpace(t, 4);
        const end = enumWordEnd(t, p);
        if (end > p and isIdentifier(t[p..end])) try addEnumName(allocator, ctx, t[p..end]);
    }
}

/// Consume `enum NAME { Variant(...), ... }` (single-line or one-per-line) at
/// declaration position. `idx` finishes on the closing line. The declaration
/// emits no bytes; it registers the variant table and a synthetic struct
/// record so existing dot-access lowering can read tag/payload slots.
fn parseEnumDecl(
    allocator: std.mem.Allocator,
    lines: []const []const u8,
    idx: *usize,
    ctx: *Ctx,
) !void {
    const t = trim(lines[idx.*]);
    var p = skipEnumSpace(t, 4);
    const name_end = enumWordEnd(t, p);
    if (name_end == p) return error.EnumMissingName;
    const name = t[p..name_end];
    if (!isIdentifier(name)) return error.EnumMissingName;
    if (std.mem.eql(u8, name, "Result")) return error.ResultReserved;
    p = skipEnumSpace(t, name_end);
    if (p >= t.len or t[p] != '{') return error.EnumMalformed;
    p += 1;

    var body = std.array_list.Managed(u8).init(allocator);
    try body.appendSlice(t[p..]);
    while (true) {
        if (std.mem.indexOfScalar(u8, body.items, '}')) |close| {
            body.shrinkRetainingCapacity(close);
            break;
        }
        idx.* += 1;
        if (idx.* >= lines.len) return error.EnumMalformed;
        try body.append(' ');
        try body.appendSlice(trim(lines[idx.*]));
    }

    if (ctx.enum_scopes.items.len == 0) return error.EnumMalformed;
    const enum_scope = &ctx.enum_scopes.items[ctx.enum_scopes.items.len - 1];
    for (enum_scope.decls.items) |old| if (std.mem.eql(u8, old.name, name)) return error.EnumRedefinition;
    if (ctx.struct_scopes.items.len > 0) {
        for (ctx.struct_scopes.items[ctx.struct_scopes.items.len - 1].decls.items) |old| {
            if (std.mem.eql(u8, old.name, name)) return error.EnumRedefinition;
        }
    }

    var variants = std.array_list.Managed(EnumVariant).init(allocator);
    var record_fields = std.array_list.Managed(StructField).init(allocator);
    try record_fields.append(.{ .name = "tag", .type_name = "i64", .offset = 0 });

    var from: usize = 0;
    while (true) {
        const comma = nextStructComma(body.items, from);
        const end = comma orelse body.items.len;
        const seg = trim(body.items[from..end]);
        if (seg.len != 0) {
            const open = std.mem.indexOfScalar(u8, seg, '(');
            const vname = if (open) |o| trim(seg[0..o]) else seg;
            if (!isIdentifier(vname)) return error.EnumMalformed;
            for (variants.items) |old| if (std.mem.eql(u8, old.name, vname)) return error.EnumDuplicateVariant;

            var payload = std.array_list.Managed(EnumPayloadField).init(allocator);
            if (open) |o| {
                const close = std.mem.lastIndexOfScalar(u8, seg, ')') orelse return error.EnumMalformed;
                if (close != seg.len - 1) return error.EnumMalformed;
                const args_text = seg[o + 1 .. close];
                var afrom: usize = 0;
                while (true) {
                    const ac = nextStructComma(args_text, afrom);
                    const aend = ac orelse args_text.len;
                    const part = trim(args_text[afrom..aend]);
                    if (part.len != 0) {
                        const colon = structFieldColon(part) orelse return error.EnumMalformed;
                        const fname = trim(part[0..colon]);
                        const fty = trim(part[colon + 1 ..]);
                        if (!isIdentifier(fname) or !isIdentifier(fty)) return error.EnumMalformed;
                        if (!isEnumFieldType(fty)) return error.EnumPayloadTypeUnsupported;
                        const slot = payload.items.len + 1;
                        for (payload.items) |old| if (std.mem.eql(u8, old.name, fname)) return error.EnumDuplicateField;
                        // The same field name in two variants is harmless only
                        // when it denotes the exact same slot and type: a dot
                        // read then has one unambiguous offset. A conflicting
                        // reuse is refused instead of silently picking one.
                        var record_field_seen = false;
                        for (record_fields.items) |old| {
                            if (!std.mem.eql(u8, old.name, fname)) continue;
                            if (old.offset != slot * struct_slot_size or !std.mem.eql(u8, old.type_name, fty))
                                return error.EnumDuplicateField;
                            record_field_seen = true;
                        }
                        try payload.append(.{ .name = fname, .type_name = fty, .slot = slot });
                        if (!record_field_seen) {
                            try record_fields.append(.{
                                .name = fname, .type_name = fty, .offset = slot * struct_slot_size,
                            });
                        }
                    }
                    if (ac == null) break;
                    afrom = ac.? + 1;
                }
            }
            try variants.append(.{
                .name = vname,
                .index = variants.items.len,
                .payload = try payload.toOwnedSlice(),
            });
        }
        if (comma == null) break;
        from = comma.? + 1;
    }
    if (variants.items.len == 0) return error.EnumNoVariants;

    var width: usize = 1;
    for (variants.items) |v| width = @max(width, v.payload.len + 1);
    try enum_scope.decls.append(allocator, .{
        .name = name,
        .variants = try variants.toOwnedSlice(),
        .width = width,
    });
    // Segment 42: enums are legal `impl` targets too; register the name in
    // the file-wide type table alongside struct declarations.
    var enum_type_known = false;
    for (ctx.all_type_names.items) |n| if (std.mem.eql(u8, n, name)) {
        enum_type_known = true;
        break;
    };
    if (!enum_type_known) try ctx.all_type_names.append(allocator, name);
    if (ctx.struct_scopes.items.len > 0) {
        try ctx.struct_scopes.items[ctx.struct_scopes.items.len - 1].decls.append(allocator, .{
            .name = name,
            .fields = try record_fields.toOwnedSlice(),
            .size = width * struct_slot_size,
            .is_enum_record = true,
        });
    }
}

/// Cover `NAME.Variant(v, ...)` as a whole RHS. A trailing `//` comment is
/// allowed; a second dot is malformed (no chains on construction).
fn parseEnumConstruction(s_in: []const u8) ?EnumCtor {
    const s = stripVecTrailingComment(s_in);
    const dot = std.mem.indexOfScalar(u8, s, '.') orelse return null;
    const enum_name = trim(s[0..dot]);
    if (!isIdentifier(enum_name)) return null;
    const rest = std.mem.trimStart(u8, s[dot + 1 ..], " \t");
    const open = std.mem.indexOfScalar(u8, rest, '(') orelse return null;
    const variant_name = trim(rest[0..open]);
    if (!isIdentifier(variant_name) or std.mem.indexOfScalar(u8, variant_name, '.') != null) return null;
    var depth: usize = 0;
    var close: ?usize = null;
    for (rest[open..], open..) |c, i| {
        if (c == '(') depth += 1;
        if (c == ')') {
            if (depth == 0) return null;
            depth -= 1;
            if (depth == 0) {
                close = i;
                break;
            }
        }
    }
    const cl = close orelse return null;
    if (cl != rest.len - 1) return null;
    return .{ .enum_name = enum_name, .variant_name = variant_name, .args = rest[open + 1 .. cl] };
}

fn parseEnumArgs(allocator: std.mem.Allocator, args: []const u8) ![][]const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    var from: usize = 0;
    while (true) {
        const comma = nextStructComma(args, from);
        const end = comma orelse args.len;
        const part = trim(args[from..end]);
        if (part.len == 0) {
            if (comma != null) return error.EnumConstructionMalformed;
        } else {
            try out.append(part);
        }
        if (comma == null) break;
        from = comma.? + 1;
    }
    return try out.toOwnedSlice();
}

/// A payload slot's operand reuses the phase-3/4/5/6 expression layer. Only
/// `as i64` / `as ptr` matching the declared slot type is erased; any other
/// type, a string or a nested literal is a loud mismatch. No inference.
fn lowerEnumPayloadValue(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    value: []const u8,
    want_ty: []const u8,
    indent: []const u8,
    ctx: *Ctx,
) ![]const u8 {
    var v = trim(value);
    if (std.mem.indexOf(u8, v, " as ")) |as_pos| {
        const ty = trim(v[as_pos + 4 ..]);
        if (!isIdentifier(ty) or !std.mem.eql(u8, ty, want_ty)) return error.EnumPayloadTypeMismatch;
        v = trim(v[0..as_pos]);
    }
    if (v.len == 0 or std.mem.indexOfScalar(u8, v, '"') != null or
        parseStructLiteralHead(v) != null) return error.EnumPayloadTypeMismatch;

    var expr: ?*Expr = try parseExpression(allocator, v);
    if (expr == null) {
        var p = ExprParser{ .allocator = allocator, .src = v };
        const e = p.parseExpr() catch return error.EnumPayloadTypeMismatch;
        if (p.next() != .eof) return error.EnumPayloadTypeMismatch;
        expr = e;
    }
    var buf = std.array_list.Managed(u8).init(allocator);
    const operand = try evalExpr(&buf, allocator, expr.?, indent, ctx);
    try out.appendSlice(buf.items);
    return operand;
}

/// Lower `x = NAME.Variant(v, ...)` to the byte-identical hand-written chain:
/// allocate `width` slots, store the index tag at +0, then store each slot in
/// order (unused slots get an explicit deterministic zero).
fn lowerEnumConstruction(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    rhs: []const u8,
    indent: []const u8,
    base_name: []const u8,
    ctx: *Ctx,
) !void {
    const ctor = parseEnumConstruction(rhs) orelse return error.EnumConstructionMalformed;
    const decl = lookupEnum(ctx, ctor.enum_name) orelse {
        if (isEnumDeclaredAnywhere(ctx, ctor.enum_name)) return error.EnumNotProvable;
        return error.EnumUndeclared;
    };
    var found: ?*const EnumVariant = null;
    for (decl.variants) |*v| {
        if (std.mem.eql(u8, v.name, ctor.variant_name)) {
            found = v;
            break;
        }
    }
    const variant = found orelse return error.EnumVariantUnknown;
    const args = try parseEnumArgs(allocator, ctor.args);
    if (args.len != variant.payload.len) return error.EnumPayloadArity;

    try appendLine(out, allocator, "{s}{s} = stack_alloc {d}", .{
        indent, base_name, decl.width * struct_slot_size,
    });
    try appendLine(out, allocator, "{s}store {s}+0, {d} as i64", .{
        indent, base_name, variant.index,
    });
    for (1..decl.width) |slot| {
        var operand: []const u8 = "0";
        var ty: []const u8 = "i64";
        for (variant.payload) |f| {
            if (f.slot == slot) {
                operand = try lowerEnumPayloadValue(allocator, out, args[f.slot - 1], f.type_name, indent, ctx);
                ty = f.type_name;
                break;
            }
        }
        try appendLine(out, allocator, "{s}store {s}+{d}, {s} as {s}", .{
            indent, base_name, slot * struct_slot_size, operand, ty,
        });
    }
}

/// Any `NAME.Variant(...)` left in a non-assignment-RHS context is a loud
/// boundary; `@import` and comments are skipped. Method calls on ordinary
/// receivers are left to the Vec path.
fn hasBadEnumConstructionSurface(line: []const u8, ctx: *const Ctx) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) {
        const c = line[i];
        if (c == '"' and (i == 0 or line[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < line.len and line[i + 1] == '/') return false;
        if (!in_string and (std.ascii.isAlphabetic(c) or c == '_')) {
            const start = i;
            const end = enumWordEnd(line, i);
            if (isEnumDeclaredAnywhere(ctx, line[start..end])) {
                const p = skipEnumSpace(line, end);
                if (p < line.len and line[p] == '.') return true;
            }
            i = end;
            continue;
        }
        i += 1;
    }
    return false;
}

// ---- Segment 39: match dispatch over declared enums ----------------------
//
// `match v { Variant(bind, ...) { ... } ... _ { ... } }` is a statement that
// lowers to a tag-comparison if/else chain plus one load per payload binding.
// The subject must be a segment-38 enum binding; everything else is a loud,
// named boundary. Each arm body is an independent parseBlock (so phase 2
// auto-! follows the usual block rule). Exhaustiveness is checked statically:
// every declared variant must have an arm, or a wildcard arm must exist. There
// is no silent fall-through — the final else is either the wildcard or panic.

const MatchArm = struct {
    variant: []const u8, // "_" marks the wildcard fallback
    bindings: [][]const u8,
    nodes: []Node,
    indent: []const u8, // the arm header's indentation
};

/// A `.generated` node must not carry a trailing newline: emitNodes appends
/// one itself, so a raw `appendLine` buffer would produce a blank line.
fn matchGenerated(buf: []const u8) Node {
    return .{ .generated = std.mem.trimEnd(u8, buf, "\n") };
}

fn isOwnMatchError(err: anyerror) bool {
    return switch (err) {
        error.MatchMalformed, error.MatchSubjectNotEnum,
        error.MatchVariantUnknown, error.MatchDuplicateVariant,
        error.MatchBindingArity, error.MatchIncomplete,
        error.MatchWildcardNotLast, error.MatchDuplicateWildcard => true,
        else => false,
    };
}

fn matchErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.MatchMalformed => "malformed match (expected `match <enum-binding> { Variant(bind, ...) { ... } ... _ { ... } }`)",
        error.MatchSubjectNotEnum => "match subject is not provably a binding from a declared enum",
        error.MatchVariantUnknown => "match arm names a variant the enum does not have",
        error.MatchDuplicateVariant => "match has two arms for the same variant",
        error.MatchBindingArity => "match arm binding count does not match the variant payload",
        error.MatchIncomplete => "match is not exhaustive and has no wildcard arm (missing variants named)",
        error.MatchWildcardNotLast => "the wildcard match arm must be the last arm",
        error.MatchDuplicateWildcard => "match has more than one wildcard arm",
        else => "match boundary (SA2-DESIGN.md §122-126)",
    };
}

/// `match <ident> {` at statement position.
fn parseMatchHead(t: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, t, "match ")) return null;
    if (!std.mem.endsWith(u8, t, "{")) return null;
    const subject = trim(t[6 .. t.len - 1]);
    if (!isIdentifier(subject)) return null;
    return subject;
}

const MatchArmHead = struct {
    variant: []const u8,
    bindings: [][]const u8,
};

/// `Variant(bind, ...): {` / `Variant: {` / `_: {` arm header.
fn parseMatchArmHead(allocator: std.mem.Allocator, t_in: []const u8) !?MatchArmHead {
    const t = trim(t_in);
    if (!std.mem.endsWith(u8, t, "{")) return null;
    const inner = trim(t[0 .. t.len - 1]);
    if (std.mem.eql(u8, inner, "_")) return .{ .variant = "_", .bindings = &.{} };
    if (inner.len == 0) return null;
    var variant = inner;
    var args: []const u8 = "";
    if (std.mem.indexOfScalar(u8, inner, '(')) |open| {
        const close = std.mem.lastIndexOfScalar(u8, inner, ')') orelse return null;
        if (close != inner.len - 1) return null;
        variant = trim(inner[0..open]);
        args = inner[open + 1 .. close];
    }
    if (!isIdentifier(variant)) return null;
    var binds = std.array_list.Managed([]const u8).init(allocator);
    var from: usize = 0;
    while (true) {
        const comma = nextStructComma(args, from);
        const end = comma orelse args.len;
        const part = trim(args[from..end]);
        if (part.len != 0) {
            if (!isIdentifier(part)) return null;
            try binds.append(part);
        } else if (comma != null) {
            return null; // dangling / doubled comma
        }
        if (comma == null) break;
        from = comma.? + 1;
    }
    return .{ .variant = variant, .bindings = try binds.toOwnedSlice() };
}

/// A subject is provably an enum only when it is bound by a segment-38 enum
/// construction in this or an enclosing block: a StructValue whose type is a
/// synthetic enum record with a matching EnumDecl. Anything else (an ordinary
/// integer binding, a `: string` parameter, an undeclared name, ...) is loud.
fn matchSubjectEnum(ctx: *const Ctx, subject: []const u8) ?*const EnumDecl {
    const value = lookupStructValue(ctx, subject) orelse return null;
    const record = lookupStruct(ctx, value.type_name) orelse return null;
    if (!record.is_enum_record) return null;
    return lookupEnum(ctx, value.type_name);
}

/// Consume a whole `match ... { ... }` statement and return the nodes that
/// implement it: a tag load followed by a nested if/else chain. `idx` finishes
/// on the line after the match's closing `}`.
fn parseMatch(
    allocator: std.mem.Allocator,
    lines: []const []const u8,
    idx: *usize,
    ctx: *Ctx,
) anyerror![]Node {
    const line_no = idx.* + 1;
    const mline = lines[idx.*];
    const subject = parseMatchHead(trim(mline)) orelse
        return fail(ctx, line_no, matchErrorMessage(error.MatchMalformed), error.MatchMalformed);
    const indent = leadingWhitespace(mline);
    const decl = matchSubjectEnum(ctx, subject) orelse
        return failNamed(ctx, line_no, matchErrorMessage(error.MatchSubjectNotEnum), subject, error.MatchSubjectNotEnum);

    idx.* += 1; // consume `match <subject> {`
    var arms = std.array_list.Managed(MatchArm).init(allocator);
    var saw_wildcard = false;

    while (idx.* < lines.len) {
        const at = trim(lines[idx.*]);
        if (std.mem.eql(u8, at, "}")) break; // match close
        const arm_line_no = idx.* + 1;
        const arm_indent = leadingWhitespace(lines[idx.*]);
        const head = (try parseMatchArmHead(allocator, at)) orelse
            return fail(ctx, arm_line_no, matchErrorMessage(error.MatchMalformed), error.MatchMalformed);
        if (std.mem.eql(u8, head.variant, "_")) {
            if (saw_wildcard)
                return failNamed(ctx, arm_line_no, matchErrorMessage(error.MatchDuplicateWildcard), "_", error.MatchDuplicateWildcard);
            saw_wildcard = true;
        } else if (saw_wildcard) {
            return failNamed(ctx, arm_line_no, matchErrorMessage(error.MatchWildcardNotLast), head.variant, error.MatchWildcardNotLast);
        } else {
            var variant: ?*const EnumVariant = null;
            for (decl.variants) |*v| {
                if (std.mem.eql(u8, v.name, head.variant)) {
                    variant = v;
                    break;
                }
            }
            if (variant == null)
                return failNamed(ctx, arm_line_no, matchErrorMessage(error.MatchVariantUnknown), head.variant, error.MatchVariantUnknown);
            for (arms.items) |old| {
                if (std.mem.eql(u8, old.variant, head.variant))
                    return failNamed(ctx, arm_line_no, matchErrorMessage(error.MatchDuplicateVariant), head.variant, error.MatchDuplicateVariant);
            }
            if (head.bindings.len != variant.?.payload.len)
                return failNamed(ctx, arm_line_no, matchErrorMessage(error.MatchBindingArity), head.variant, error.MatchBindingArity);
        }

        idx.* += 1; // consume the arm header
        const body = try parseBlock(allocator, lines, idx, ctx, true);
        if (idx.* >= lines.len)
            return fail(ctx, lines.len, "unclosed match arm (missing '}')", error.UnclosedBlock);
        if (!std.mem.eql(u8, trim(lines[idx.*]), "}"))
            return fail(ctx, idx.* + 1, "expected '}' to close match arm", error.MatchMalformed);
        idx.* += 1; // consume the arm's closing '}'
        try arms.append(.{
            .variant = head.variant, .bindings = head.bindings, .nodes = body,
            .indent = arm_indent,
        });
    }
    if (idx.* >= lines.len)
        return fail(ctx, lines.len, "unclosed match (missing '}')", error.UnclosedBlock);
    idx.* += 1; // consume the match's closing '}'

    // Exhaustiveness: all declared variants present, or a wildcard fallback.
    if (!saw_wildcard) {
        var missing = std.array_list.Managed(u8).init(allocator);
        for (decl.variants) |v| {
            var covered = false;
            for (arms.items) |arm| {
                if (std.mem.eql(u8, arm.variant, v.name)) {
                    covered = true;
                    break;
                }
            }
            if (!covered) {
                if (missing.items.len != 0) try missing.append(',');
                try missing.appendSlice(v.name);
            }
        }
        if (missing.items.len != 0)
            return failNamed(ctx, line_no, matchErrorMessage(error.MatchIncomplete), missing.items, error.MatchIncomplete);
    }

    // ---- lower to tag-comparison if/else chain ----
    const mn = ctx.match_counter;
    ctx.match_counter += 1;
    const tag = try std.fmt.allocPrint(allocator, "__sa2_m_{d}_tag", .{mn});
    const body_indent = if (arms.items.len != 0)
        try std.fmt.allocPrint(allocator, "{s}    ", .{arms.items[0].indent})
    else
        try std.fmt.allocPrint(allocator, "{s}    ", .{indent});

    var final_else: ?[]Node = null;
    if (saw_wildcard) {
        for (arms.items) |arm| {
            if (std.mem.eql(u8, arm.variant, "_")) {
                final_else = arm.nodes;
                break;
            }
        }
    } else {
        var panic_buf = std.array_list.Managed(u8).init(allocator);
        try appendLine(&panic_buf, allocator, "{s}panic(32)", .{body_indent});
        final_else = try allocator.dupe(Node, &.{matchGenerated(panic_buf.items)});
    }

    // Collect non-wildcard arms in source order; build the chain back-to-front
    // so the last variant's else is the wildcard (or the unreachable panic).
    var order = std.array_list.Managed(usize).init(allocator);
    for (arms.items, 0..) |arm, i| {
        if (!std.mem.eql(u8, arm.variant, "_")) try order.append(i);
    }
    var else_nodes = final_else;
    var oi = order.items.len;
    while (oi > 0) {
        oi -= 1;
        const arm = arms.items[order.items[oi]];
        var variant: ?*const EnumVariant = null;
        for (decl.variants) |*v| {
            if (std.mem.eql(u8, v.name, arm.variant)) {
                variant = v;
                break;
            }
        }
        const this_indent = try std.fmt.allocPrint(allocator, "{s}    ", .{arm.indent});
        var then_nodes = std.array_list.Managed(Node).init(allocator);
        for (arm.bindings, 0..) |bind, bi| {
            const f = variant.?.payload[bi];
            var buf = std.array_list.Managed(u8).init(allocator);
            try appendLine(&buf, allocator, "{s}{s} = load {s}+{d} as {s}", .{
                this_indent, bind, subject, f.slot * struct_slot_size, f.type_name,
            });
            try then_nodes.append(matchGenerated(buf.items));
        }
        try then_nodes.appendSlice(arm.nodes);
        const eq_name = try std.fmt.allocPrint(allocator, "__sa2_m_{d}_c{d}", .{ mn, oi });
        var pre = std.array_list.Managed(u8).init(allocator);
        try appendLine(&pre, allocator, "{s}{s} = eq {s}, {d}", .{
            indent, eq_name, tag, variant.?.index,
        });
        else_nodes = try allocator.dupe(Node, &.{.{ .if_node = .{
            .cond = eq_name,
            .cond_prelude = pre.items,
            .indent = indent,
            .then_nodes = try then_nodes.toOwnedSlice(),
            .else_nodes = else_nodes,
        } }});
    }

    var result = std.array_list.Managed(Node).init(allocator);
    if (order.items.len != 0) {
        var tag_buf = std.array_list.Managed(u8).init(allocator);
        try appendLine(&tag_buf, allocator, "{s}{s} = load {s}+0 as i64", .{ indent, tag, subject });
        try result.append(matchGenerated(tag_buf.items));
        try result.appendSlice(else_nodes.?);
    } else {
        // A wildcard-only match needs no tag comparison.
        try result.appendSlice(final_else.?);
    }
    return result.toOwnedSlice();
}

// ---- Segment 40: built-in Result and postfix `?` ------------------------
//
// Result is a two-variant enum built from the exact segment-38 layout: slot 0
// is an i64 tag (Ok=0, Err=1), slot 1 is the payload, width is two 8-byte
// slots. Its payload type is fixed by the enclosing function's return
// annotation `-> Result(<ty>):`; the expander never infers it. Ok(x) / Err(e)
// are variant constructions on that built-in enum and go through the same
// `lowerEnumConstruction` path as `Shape.Circle(...)`. Postfix `x?` is lowered
// by synthesising the hand-written `match x { Ok(v) {} Err(e) { return
// e } }` and feeding it to the segment-39 `parseMatch`, so the bytes are
// by construction identical to the hand-written match form.

fn isOwnResultError(err: anyerror) bool {
    return switch (err) {
        error.ResultAnnotationMalformed, error.ResultPayloadTypeUnsupported,
        error.ResultTempCollision, error.QuestionMalformed,
        error.QuestionOutsideResultFn, error.QuestionSubjectNotResult,
        error.ResultPayloadTypeMismatch, error.ResultReserved,
        error.ResultReturnNotPayload => true,
        else => false,
    };
}

fn resultErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.ResultAnnotationMalformed => "ResultAnnotationMalformed: return annotation must be spelled `-> Result(i64):` or `-> Result(ptr):`",
        error.ResultPayloadTypeUnsupported => "ResultPayloadTypeUnsupported: Result payload type must be i64 or ptr (no inference)",
        error.ResultTempCollision => "ResultTempCollision: `?` payload temp name is already declared in this source",
        error.QuestionMalformed => "QuestionMalformed: `?` must follow a single binding identifier (assignment RHS only)",
        error.QuestionOutsideResultFn => "QuestionOutsideResultFn: `?` is only allowed in a function declared `-> Result(<ty>):`",
        error.QuestionSubjectNotResult => "QuestionSubjectNotResult: `?` subject is not provably a Result binding",
        error.ResultPayloadTypeMismatch => "ResultPayloadTypeMismatch: Ok/Err payload does not match the declared Result type",
        error.ResultReserved => "ResultReserved: Result is built in, do not declare `enum Result`",
        error.ResultReturnNotPayload => "ResultReturnNotPayload: inside `-> Result(<ty>):` a `return` must carry a bare payload of type <ty>; `return Ok(...)`, `return Err(...)`, `return Result.Ok(...)`/`return Result.Err(...)`, and returning a Result record are not supported (payload-return semantic, SA2-DESIGN.md §127; no `?` on call; no Result propagation redesign)",
        else => "Result boundary (SA2-DESIGN.md §127-131)",
    };
}

const ResultAnnotation = struct {
    ret_start: usize,
    ret_end: usize,
    text: []const u8,
};

/// Locate the return type token of a function header, if it is a Result
/// annotation. `Result(i64)` is a single token (no whitespace/comma), so the
/// segment-31 `parseFuncHeader` recognises the header unchanged.
fn resultAnnotation(line: []const u8) ?ResultAnnotation {
    const arrow = std.mem.indexOf(u8, line, "->") orelse return null;
    const after = arrow + 2;
    const colon = std.mem.indexOfScalarPos(u8, line, after, ':') orelse return null;
    var rs = after;
    while (rs < colon and (line[rs] == ' ' or line[rs] == '\t')) rs += 1;
    var re = colon;
    while (re > rs and (line[re - 1] == ' ' or line[re - 1] == '\t')) re -= 1;
    if (rs == re) return null;
    const text = line[rs..re];
    if (!std.mem.startsWith(u8, text, "Result")) return null;
    return .{ .ret_start = rs, .ret_end = re, .text = text };
}

/// Install the built-in Result enum and its synthetic struct record from the
/// annotation's single declared payload type. Both variants share that type.
fn setupBuiltinResult(allocator: std.mem.Allocator, ctx: *Ctx, ty: []const u8) !void {
    const payload = try allocator.alloc(EnumPayloadField, 1);
    payload[0] = .{ .name = "payload", .type_name = ty, .slot = 1 };
    const variants = try allocator.alloc(EnumVariant, 2);
    variants[0] = .{ .name = "Ok", .index = 0, .payload = payload };
    variants[1] = .{ .name = "Err", .index = 1, .payload = payload };
    ctx.result_enum = .{ .name = "Result", .variants = variants, .width = 2 };
    const fields = try allocator.alloc(StructField, 2);
    fields[0] = .{ .name = "tag", .type_name = "i64", .offset = 0 };
    fields[1] = .{ .name = "payload", .type_name = ty, .offset = struct_slot_size };
    ctx.result_record = .{
        .name = "Result", .fields = fields, .size = 2 * struct_slot_size,
        .is_enum_record = true,
    };
    ctx.result_payload_ty = ty;
}

/// Process a function header: a Result annotation sets up the built-in enum,
/// clears bindings that leaked from a previous function, and is erased to the
/// declared payload type. The built-in record exists only for the `?` tag
/// dispatch; at SA level the function returns the payload register, so a
/// hand-written `return` stays byte-identical and `sa check` never sees a
/// returned stack allocation. A non-Result header clears the per-function state.
fn applyResultAnnotation(
    allocator: std.mem.Allocator,
    ctx: *Ctx,
    line: []const u8,
) !?[]const u8 {
    const ann = resultAnnotation(line) orelse {
        ctx.result_payload_ty = "";
        return null;
    };
    var malformed = false;
    var ty: []const u8 = "";
    if (std.mem.startsWith(u8, ann.text, "Result(") and
        std.mem.endsWith(u8, ann.text, ")") and ann.text.len > "Result()".len)
    {
        ty = ann.text["Result(".len .. ann.text.len - 1];
    } else malformed = true;
    if (!malformed and !isEnumFieldType(ty)) {
        // Keep the specific name for an unsupported but well-spelled type.
        return error.ResultPayloadTypeUnsupported;
    }
    if (malformed) return error.ResultAnnotationMalformed;

    // A Result binding from an earlier function must not be provable here:
    // the whole file is one top-level parseBlock, so struct values leak
    // otherwise. Drop them at each Result-returning header.
    if (ctx.struct_scopes.items.len != 0) {
        const values = &ctx.struct_scopes.items[0].values;
        var kept: usize = 0;
        for (values.items) |v| {
            if (std.mem.eql(u8, v.type_name, "Result")) continue;
            values.items[kept] = v;
            kept += 1;
        }
        values.shrinkRetainingCapacity(kept);
    }
    try setupBuiltinResult(allocator, ctx, ty);
    return try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{
        line[0..ann.ret_start], ty, line[ann.ret_end..],
    });
}

/// Bare `Ok(v)` / `Err(e)` rewrites to `Result.Ok(v)` / `Result.Err(e)` and
/// then takes the ordinary enum-construction path. Outside a Result function
/// there is no built-in Result, so the bare form is not rewritten at all.
fn rewriteBareResultCtor(allocator: std.mem.Allocator, line: []const u8, ctx: *const Ctx) !?[]const u8 {
    if (ctx.result_payload_ty.len == 0) return null;
    const t = trim(line);
    const asn = assignmentLiteralRhs(t) orelse return null;
    const prefix = if (std.mem.startsWith(u8, asn.rhs, "Ok("))
        "Ok("
    else if (std.mem.startsWith(u8, asn.rhs, "Err("))
        "Err("
    else
        return null;
    const candidate = try std.fmt.allocPrint(allocator, "Result.{s}", .{asn.rhs});
    if (parseEnumConstruction(candidate) == null) return null;
    _ = prefix;
    return try std.fmt.allocPrint(allocator, "{s}{s} = Result.{s}", .{
        leadingWhitespace(line), asn.name, asn.rhs,
    });
}

/// Reject an explicit payload annotation that disagrees with the declared
/// Result type, and a string-literal payload. No inference: a bare operand is
/// stored with the declared slot type by lowerEnumConstruction.
fn checkResultPayload(allocator: std.mem.Allocator, rhs: []const u8, ctx: *const Ctx) !void {
    const ctor = parseEnumConstruction(rhs) orelse return;
    if (!std.mem.eql(u8, ctor.enum_name, "Result")) return;
    const decl = lookupEnum(ctx, "Result") orelse return;
    var variant: ?*const EnumVariant = null;
    for (decl.variants) |*v| {
        if (std.mem.eql(u8, v.name, ctor.variant_name)) {
            variant = v;
            break;
        }
    }
    const v = variant orelse return; // unknown variant: enum path names it
    if (v.payload.len == 0) return;
    const args = parseEnumArgs(allocator, ctor.args) catch return;
    if (args.len == 0) return;
    const want = v.payload[0].type_name;
    const arg = trim(args[0]);
    if (std.mem.indexOf(u8, arg, " as ")) |pos| {
        const got = trim(arg[pos + 4 ..]);
        if (!std.mem.eql(u8, got, want)) return error.ResultPayloadTypeMismatch;
    }
    if (std.mem.indexOfScalar(u8, arg, '"') != null) return error.ResultPayloadTypeMismatch;
}

/// N2(a): inside `-> Result(<ty>):` a `return` carries a bare payload, never
/// a Result variant construction or a Result record. `return Ok(...)`,
/// `return Err(...)`, `return Result.Ok(...)` / `return Result.Err(...)`,
/// and `return <name>` where `<name>` is a provably-Result binding are
/// rejected loudly by name instead of falling through to a confusing
/// `sa check`. Returns the offending name for `failNamed`. No semantic
/// change to the payload-return lowering; `?`-synthesized `return <err>`
/// (a payload binding, not a Result record) is unaffected.
fn returnRejectsResultShape(ctx: *const Ctx, line: []const u8) ?[]const u8 {
    const t = trim(line);
    const rest = if (std.mem.startsWith(u8, t, "return "))
        trim(t["return ".len..])
    else if (std.mem.startsWith(u8, t, "ret "))
        trim(t["ret ".len..])
    else
        return null;
    if (rest.len == 0) return null;
    // Qualified `Result.Ok(...)` / `Result.Err(...)`.
    if (parseEnumConstruction(rest)) |ctor| {
        if (std.mem.eql(u8, ctor.enum_name, "Result") and
            (std.mem.eql(u8, ctor.variant_name, "Ok") or std.mem.eql(u8, ctor.variant_name, "Err")))
            return ctor.variant_name;
    }
    // Bare `Ok(...)` / `Err(...)` (inside a Result fn these are the built-in variants).
    if (std.mem.startsWith(u8, rest, "Ok(")) return "Ok";
    if (std.mem.startsWith(u8, rest, "Err(")) return "Err";
    // `return <name>` where <name> is a provably-Result record binding.
    if (isIdentifier(rest) and isResultBinding(ctx, rest)) return rest;
    return null;
}

/// A subject is provably Result only when it was constructed on the built-in
/// Result enum in this function. Ordinary integers, struct values and names
/// from a previous function are rejected.
fn isResultBinding(ctx: *const Ctx, subject: []const u8) bool {
    if (ctx.result_payload_ty.len == 0) return false;
    const value = lookupStructValue(ctx, subject) orelse return false;
    if (!std.mem.eql(u8, value.type_name, "Result")) return false;
    const record = lookupStruct(ctx, "Result") orelse return false;
    return record.is_enum_record and lookupEnum(ctx, "Result") != null;
}

/// Lower `x = r?` by synthesising the hand-written match and reusing
/// `parseMatch`. The generated names are ordinary identifiers (not the
/// reserved `__sa2_` prefix) so the hand-written `.sa2` match form expands to
/// byte-identical SA.
fn lowerQuestion(
    allocator: std.mem.Allocator,
    lines_out: *std.array_list.Managed(Node),
    name: []const u8,
    subject: []const u8,
    indent: []const u8,
    ctx: *Ctx,
) !void {
    const qn = ctx.result_counter;
    ctx.result_counter += 1;
    const err_bind = try std.fmt.allocPrint(allocator, "sa2_rq_{d}_err", .{qn});
    if (inNames(ctx.var_names.items, err_bind)) return error.ResultTempCollision;

    var synth = std.array_list.Managed([]const u8).init(allocator);
    try synth.append(try std.fmt.allocPrint(allocator, "{s}match {s} {{", .{ indent, subject }));
    try synth.append(try std.fmt.allocPrint(allocator, "{s}    Ok({s}) {{", .{ indent, name }));
    try synth.append(try std.fmt.allocPrint(allocator, "{s}    }}", .{indent}));
    try synth.append(try std.fmt.allocPrint(allocator, "{s}    Err({s}) {{", .{ indent, err_bind }));
    try synth.append(try std.fmt.allocPrint(allocator, "{s}        return {s}", .{ indent, err_bind }));
    try synth.append(try std.fmt.allocPrint(allocator, "{s}    }}", .{indent}));
    try synth.append(try std.fmt.allocPrint(allocator, "{s}}}", .{indent}));
    var si: usize = 0;
    const nodes = try parseMatch(allocator, synth.items, &si, ctx);
    try lines_out.appendSlice(nodes);
}

// ---- Segment 25: string literal sugar -----------------------------------
//
// `let s = "text"` (or bare `s = "text"`) lowers to the exact hand-written
// c07 shape: a native `@const ... = utf8:"..."`, a `stack_alloc Slice_SIZE`
// record and the two stores through Slice_ptr / Slice_len. `s.len` / `s.ptr`
// lower to the field loads. No new instruction, no type inference: the
// receiver must be a name bound by an earlier literal construction. The
// format chain (FORMAT_BEGIN / FORMAT_PUSH_BYTES) is a library protocol and
// is deliberately outside this sugar. See SA2-DESIGN.md §66-70.

const StringBinding = struct {
    name: []const u8,
    const_name: []const u8,
};

const StringScope = struct {
    bindings: std.ArrayListUnmanaged(StringBinding) = .empty,
};

fn lookupString(ctx: *const Ctx, name: []const u8) ?*const StringBinding {
    var si = ctx.string_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const bs = ctx.string_scopes.items[si].bindings.items;
        var bi = bs.len;
        while (bi > 0) {
            bi -= 1;
            if (std.mem.eql(u8, bs[bi].name, name)) return &bs[bi];
        }
    }
    return null;
}

/// A bare `"..."` assignment RHS. `utf8:"..."` is SA's native constant and
/// is deliberately not ours: it passes through untouched. A trailing `//`
/// comment is allowed; any other trailing token makes this not a literal.
const StringLiteral = struct { inner: []const u8 };

fn parseStringLiteral(rhs_in: []const u8) ?StringLiteral {
    var rhs = trim(rhs_in);
    if (std.mem.startsWith(u8, rhs, "utf8:")) return null;
    // Strip a trailing comment without looking inside the quoted text.
    var in_string = false;
    var i: usize = 0;
    while (i < rhs.len) : (i += 1) {
        const c = rhs[i];
        if (c == '\\' and in_string) {
            i += 1;
            continue;
        }
        if (c == '"') {
            in_string = !in_string;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < rhs.len and rhs[i + 1] == '/') {
            rhs = trim(rhs[0..i]);
            break;
        }
    }
    if (rhs.len < 2 or rhs[0] != '"' or rhs[rhs.len - 1] != '"') return null;
    i = 1;
    while (i < rhs.len - 1) {
        if (rhs[i] == '\\') {
            i += 2;
            continue;
        }
        if (rhs[i] == '"') return null; // interior unescaped quote
        i += 1;
    }
    if (i != rhs.len - 1) return null; // dangling escape
    return .{ .inner = rhs[1 .. rhs.len - 1] };
}

fn hexDigit(c: u8) ?u8 {
    return std.fmt.charToDigit(c, 16) catch null;
}

/// Decode exactly as `src/common/const_decl.zig:decodeQuotedBytes` does, so
/// the stored length is the byte length of the `utf8:` constant, not the
/// source spelling. Unsupported escapes and invalid UTF-8 are loud errors.
fn decodeUtf8ByteLen(allocator: std.mem.Allocator, inner: []const u8) !usize {
    var bytes = std.array_list.Managed(u8).init(allocator);
    var i: usize = 0;
    while (i < inner.len) {
        const c = inner[i];
        if (c != '\\') {
            try bytes.append(c);
            i += 1;
            continue;
        }
        if (i + 1 >= inner.len) return error.StringEscapeUnsupported;
        switch (inner[i + 1]) {
            '\\' => {
                try bytes.append('\\');
                i += 2;
            },
            '"' => {
                try bytes.append('"');
                i += 2;
            },
            'n' => {
                try bytes.append('\n');
                i += 2;
            },
            'r' => {
                try bytes.append('\r');
                i += 2;
            },
            't' => {
                try bytes.append('\t');
                i += 2;
            },
            '0' => {
                try bytes.append(0);
                i += 2;
            },
            'x' => {
                if (i + 3 >= inner.len) return error.StringEscapeUnsupported;
                const hi = hexDigit(inner[i + 2]) orelse return error.StringEscapeUnsupported;
                const lo = hexDigit(inner[i + 3]) orelse return error.StringEscapeUnsupported;
                try bytes.append(hi * 16 + lo);
                i += 4;
            },
            else => return error.StringEscapeUnsupported,
        }
    }
    if (!std.unicode.utf8ValidateSlice(bytes.items)) return error.StringLiteralInvalidUtf8;
    return bytes.items.len;
}

/// Whole-RHS `<name>.len` / `<name>.ptr` access.
const StringAccess = struct { base: []const u8, field: []const u8 };

fn stringAccessParts(rhs: []const u8) ?StringAccess {
    const dot = std.mem.indexOfScalar(u8, rhs, '.') orelse return null;
    const base = trim(rhs[0..dot]);
    const field = trim(rhs[dot + 1 ..]);
    if (!isIdentifier(base)) return null;
    if (!std.mem.eql(u8, field, "len") and !std.mem.eql(u8, field, "ptr")) return null;
    return .{ .base = base, .field = field };
}

/// Emit the c07 hand-written construction shape and register the binding.
fn lowerStringConstruction(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    rhs: []const u8,
    indent: []const u8,
    name: []const u8,
    ctx: *Ctx,
) !void {
    const lit = parseStringLiteral(rhs) orelse return error.StringLiteralMalformed;
    const byte_len = try decodeUtf8ByteLen(allocator, lit.inner);
    const idx = ctx.string_counter;
    ctx.string_counter += 1;
    const const_name = try std.fmt.allocPrint(allocator, "__sa2_str_{d}", .{idx});
    const ptr_name = try std.fmt.allocPrint(allocator, "__sa2_str_{d}_p", .{idx});
    try appendLine(out, allocator, "{s}@const {s} = utf8:\"{s}\"", .{ indent, const_name, lit.inner });
    try appendLine(out, allocator, "{s}{s} = stack_alloc Slice_SIZE", .{ indent, name });
    try appendLine(out, allocator, "{s}{s} = &{s}", .{ indent, ptr_name, const_name });
    try appendLine(out, allocator, "{s}store {s}+Slice_ptr, {s} as ptr", .{ indent, name, ptr_name });
    try appendLine(out, allocator, "{s}store {s}+Slice_len, {d} as u64", .{ indent, name, byte_len });
    if (ctx.string_scopes.items.len == 0) return error.StringLiteralMalformed;
    const scope = &ctx.string_scopes.items[ctx.string_scopes.items.len - 1];
    try scope.bindings.append(allocator, .{ .name = name, .const_name = const_name });
}

/// Lower a whole-RHS field access on a literal-bound name.
fn lowerStringAccess(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    access: StringAccess,
    indent: []const u8,
    name: []const u8,
    ctx: *const Ctx,
) !void {
    if (lookupString(ctx, access.base) == null) return error.StringNotLiteralBound;
    const off = if (std.mem.eql(u8, access.field, "len")) "Slice_len" else "Slice_ptr";
    const ty = if (std.mem.eql(u8, access.field, "len")) "u64" else "ptr";
    try appendLine(out, allocator, "{s}{s} = load {s}+{s} as {s}", .{
        indent, name, access.base, off, ty,
    });
}

/// Any bare `"` or `.len`/`.ptr` token on a line the sugar did not consume
/// is a loud boundary. `@import "..."`, native `utf8:"..."` and `//` comments
/// are skipped; the existing `.sa2` corpus contains no other bare quotes or
/// such suffixes, so this cannot regress a file that does not use the sugar.
fn hasBadStringSurface(line: []const u8) bool {
    const t = trim(line);
    if (std.mem.startsWith(u8, t, "@import")) return false;
    var i: usize = 0;
    while (i < line.len) {
        const c = line[i];
        if (c == '/' and i + 1 < line.len and line[i + 1] == '/') return false;
        if (std.mem.startsWith(u8, line[i..], "utf8:\"") and
            (i == 0 or !(std.ascii.isAlphanumeric(line[i - 1]) or line[i - 1] == '_')))
        {
            // Native SA constant: skip the whole `utf8:"..."` span verbatim.
            var j = i + 6;
            while (j < line.len) {
                if (line[j] == '\\') {
                    j += 2;
                    continue;
                }
                if (line[j] == '"') {
                    j += 1;
                    break;
                }
                j += 1;
            }
            i = j;
            continue;
        }
        if (c == '"') return true; // bare quote on a line the sugar did not consume
        if (c == '.') {
            const rest = line[i + 1 ..];
            if (std.mem.startsWith(u8, rest, "len") or std.mem.startsWith(u8, rest, "ptr")) {
                const end = i + 1 + 3;
                if (end == line.len or !(std.ascii.isAlphanumeric(line[end]) or line[end] == '_')) return true;
            }
        }
        i += 1;
    }
    return false;
}

fn isOwnStringError(err: anyerror) bool {
    return switch (err) {
        error.StringLiteralMalformed, error.StringEscapeUnsupported,
        error.StringLiteralInvalidUtf8, error.StringNotLiteralBound,
        error.StringLiteralBadContext, error.StringFieldUnknown => true,
        else => false,
    };
}

fn stringErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.StringLiteralMalformed => "string literal must be a bare `\"...\"` assignment RHS (SA2-DESIGN.md §66)",
        error.StringEscapeUnsupported => "string escape not covered by the utf8: literal set (\\\\ \\\" \\n \\r \\t \\0 \\xHH) (SA2-DESIGN.md §68)",
        error.StringLiteralInvalidUtf8 => "decoded string bytes are not valid UTF-8 (SA2-DESIGN.md §68)",
        error.StringNotLiteralBound => "`.len` / `.ptr` receiver is not provably a string in this function (SA2-DESIGN.md §67/§83)",
        error.StringLiteralBadContext => "string literal or `.len` / `.ptr` outside a whole assignment RHS is not a released form (SA2-DESIGN.md §69)",
        error.StringFieldUnknown => "a provable string receiver only supports `.len` / `.ptr` (SA2-DESIGN.md §85)",
        else => "string sugar boundary (SA2-DESIGN.md §66-70/§82-86)",
    };
}

// ---- Segment 29: provable string receivers -------------------------------
//
// A receiver is provable when it was bound by a literal (§25), annotated
// `: string` in the current function's signature, or assigned whole-RHS from
// another provable binding. This is purely structural dataflow inside one
// function: no type inference, no cross-function propagation, no revocation
// of an existing literal binding. See SA2-DESIGN.md §82-86.

fn registerStringBinding(ctx: *Ctx, allocator: std.mem.Allocator, name: []const u8) !void {
    if (ctx.string_scopes.items.len == 0) return;
    const scope = &ctx.string_scopes.items[ctx.string_scopes.items.len - 1];
    for (scope.bindings.items) |b| {
        if (std.mem.eql(u8, b.name, name)) return;
    }
    try scope.bindings.append(allocator, .{ .name = name, .const_name = "" });
}

/// A function header line, in the original `@name(...) -> ret:` form or the
/// segment-31 bare `name(...) -> ret:` form. `@export name(...)` is a header
/// too (the symbol name is the identifier after `@export`). `body` is the
/// `name(params) -> ret:` slice with any leading `@` / `@export ` removed, so
/// callers can read the parameter list without re-deriving the offset.
const FuncHeader = struct {
    name: []const u8,
    returns_unit: bool,
    scalar_result: bool,
    body: []const u8,
};

fn parseFuncHeader(line: []const u8) ?FuncHeader {
    const t = trim(line);
    if (t.len == 0 or std.mem.startsWith(u8, t, "//")) return null;
    if (std.mem.startsWith(u8, t, "@const") or std.mem.startsWith(u8, t, "@import") or
        std.mem.startsWith(u8, t, "@test")) return null;
    var body = t;
    if (body[0] == '@') {
        body = body[1..];
        if (std.mem.startsWith(u8, body, "export ")) body = body[7..];
    }
    if (body.len == 0 or body[body.len - 1] != ':') return null;
    const open = std.mem.indexOfScalar(u8, body, '(') orelse return null;
    const name = trim(body[0..open]);
    if (!isIdentifier(name)) return null;
    const close = std.mem.indexOfScalarPos(u8, body, open + 1, ')') orelse return null;
    var p = close + 1;
    while (p < body.len and (body[p] == ' ' or body[p] == '\t')) p += 1;
    if (p + 2 > body.len or body[p] != '-' or body[p + 1] != '>') return null;
    p += 2;
    while (p < body.len and (body[p] == ' ' or body[p] == '\t')) p += 1;
    const ret_start = p;
    while (p < body.len and body[p] != ':') p += 1;
    const ret = trim(body[ret_start..p]);
    if (ret.len == 0) return null;
    for (ret) |c| if (std.ascii.isWhitespace(c) or c == ',') return null;
    return .{
        .name = name,
        .returns_unit = std.mem.eql(u8, ret, "void") or std.mem.eql(u8, ret, "unit"),
        .scalar_result = isScalarResultType(ret),
        .body = body,
    };
}

/// Only an explicit primitive return annotation in this source is evidence
/// of a non-resource. Do not infer ownership from the body or the call site.
fn isScalarResultType(ret: []const u8) bool {
    for ([_][]const u8{ "bool", "i1", "i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "f32", "f64" }) |ty| {
        if (std.mem.eql(u8, ret, ty)) return true;
    }
    return false;
}

fn scopeExitEligible(ctx: *const Ctx, rhs: []const u8) bool {
    if (std.mem.startsWith(u8, rhs, "alloc ")) return true;
    if (!std.mem.startsWith(u8, rhs, "call ")) return false;
    const target = trim(rhs["call ".len..]);
    if (target.len > 2 and target[0] == '@') {
        if (std.mem.indexOfScalar(u8, target, '(')) |open| {
            if (lookupFunc(ctx, trim(target[1..open]))) |sig| return !sig.scalar_result;
        }
    }
    // Preserve the existing behavior for unannotated/unknown callees.
    return true;
}

/// A top-level `[@]name(...) -> type:` line starts a function body. Other
/// top-level `@` lines (`@import`, `@const`, `@test`) are not function headers.
fn isFunctionHeader(t: []const u8) bool {
    return parseFuncHeader(t) != null;
}

/// `IDENT(args)` with balanced parentheses and nothing trailing. Arguments
/// are copied verbatim into `call @IDENT(args)`; they are not parsed here.
const CallSite = struct { name: []const u8, args: []const u8 };

fn parseCallShape(s_in: []const u8) ?CallSite {
    const s = trim(s_in);
    const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
    const name = s[0..open];
    if (!isIdentifier(name)) return null;
    var depth: usize = 0;
    var close: ?usize = null;
    for (s[open..], open..) |c, i| {
        if (c == '(') depth += 1;
        if (c == ')') {
            if (depth == 0) return null;
            depth -= 1;
            if (depth == 0) {
                close = i;
                break;
            }
        }
    }
    const cl = close orelse return null;
    if (cl != s.len - 1) return null;
    return .{ .name = name, .args = s[open + 1 .. cl] };
}

/// SA instruction forms that are written with parentheses and are not calls.
/// `panic(1301)` / `panic_msg(7, *m, n)` already appear in the corpus and must
/// pass through byte-for-byte; `take` is deliberately NOT exempt because the
/// user's own example declares and calls a function named `take`.
fn isCallBuiltin(name: []const u8) bool {
    return std.mem.eql(u8, name, "panic") or std.mem.eql(u8, name, "panic_msg");
}

fn lookupFunc(ctx: *const Ctx, name: []const u8) ?*const FuncSig {
    for (ctx.funcs.items) |*f| {
        if (std.mem.eql(u8, f.name, name)) return f;
    }
    return null;
}

fn isVarName(ctx: *const Ctx, name: []const u8) bool {
    for (ctx.var_names.items) |n| {
        if (std.mem.eql(u8, n, name)) return true;
    }
    return false;
}

fn addVarName(allocator: std.mem.Allocator, ctx: *Ctx, name: []const u8) !void {
    if (!isIdentifier(name) or isVarName(ctx, name)) return;
    try ctx.var_names.append(allocator, name);
}

/// Collect parameter names of a header into the variable-name set, so a call
/// target that collides with a local name is rejected as ambiguous.
fn collectParamNames(allocator: std.mem.Allocator, ctx: *Ctx, h: FuncHeader) !void {
    const open = std.mem.indexOfScalar(u8, h.body, '(') orelse return;
    const close = std.mem.indexOfScalarPos(u8, h.body, open + 1, ')') orelse return;
    var it = std.mem.splitScalar(u8, h.body[open + 1 .. close], ',');
    while (it.next()) |part| {
        const colon = std.mem.indexOfScalar(u8, part, ':') orelse continue;
        var name = trim(part[0..colon]);
        while (name.len > 0 and (name[0] == '&' or name[0] == '^')) name = name[1..];
        try addVarName(allocator, ctx, name);
    }
}

/// File-wide prescan. Functions may be declared after their call sites, and
/// the ambiguity check must see variables from every function, so this runs
/// once over the whole source before `parseBlock`.
fn prescanFunctionsAndVars(allocator: std.mem.Allocator, ctx: *Ctx, lines: []const []const u8) !void {
    for (lines) |line| {
        const t = trim(line);
        if (t.len == 0 or std.mem.startsWith(u8, t, "//") or
            std.mem.startsWith(u8, t, "/*") or std.mem.startsWith(u8, t, "*")) continue;
        if (parseFuncHeader(line)) |h| {
            if (lookupFunc(ctx, h.name) == null)
                try ctx.funcs.append(allocator, .{ .name = h.name, .returns_unit = h.returns_unit, .scalar_result = h.scalar_result });
            try collectParamNames(allocator, ctx, h);
            continue;
        }
        // Segment 36: `@const NAME = vtable { ... }` is the only vtable
        // declaration shape released; its name makes `let b = &NAME`
        // provable as a vtable base.
        if (isVtableDecl(t)) |name| {
            var seen = false;
            for (ctx.vtable_names.items) |v| if (std.mem.eql(u8, v, name)) {
                seen = true;
                break;
            };
            if (!seen) try ctx.vtable_names.append(allocator, name);
        }
        // Segment 36: a `let` binding is a declaration of a name too; without
        // this strip a `let f = ...` call site could not name its unprovable
        // binding in the diagnostic.
        const t_decl = if (isLetKeywordAt(t)) std.mem.trimStart(u8, t["let".len..], " \t") else t;
        if (declName(t_decl)) |name| try addVarName(allocator, ctx, name);
    }
}

/// Segment 36: `@const NAME = vtable { ... }` (SA-native line, passed through
/// verbatim). Only the head is inspected; slot names are irrelevant here.
fn isVtableDecl(t: []const u8) ?[]const u8 {
    const rest = std.mem.trimStart(u8, t, " \t");
    if (!std.mem.startsWith(u8, rest, "@const ")) return null;
    const after = std.mem.trimStart(u8, rest["@const ".len..], " \t");
    const eq = std.mem.indexOfScalar(u8, after, '=') orelse return null;
    const name = trim(after[0..eq]);
    if (!isIdentifier(name)) return null;
    const rhs = std.mem.trimStart(u8, after[eq + 1 ..], " \t");
    if (!std.mem.startsWith(u8, rhs, "vtable")) return null;
    const tail = std.mem.trimStart(u8, rhs["vtable".len..], " \t");
    if (tail.len == 0 or tail[0] != '{') return null;
    return name;
}

// ---- Segment 36: `.sai` interface signature collection -------------------
//
// Only `@extern name(params) -> ret` lines are callable signatures. An
// `@extern` name whose declaration is missing any of those parts is recorded
// as incomplete under its own name; a call to it is rejected, never guessed.
const SaiDecl = struct { name: []const u8, returns_unit: bool, complete: bool };

fn parseSaiDecl(line_in: []const u8) ?SaiDecl {
    var line = trim(line_in);
    // Drop trailing `// comment` without touching string contents (there are
    // no string literals in an interface signature).
    if (std.mem.indexOf(u8, line, "//")) |c| line = trim(line[0..c]);
    if (!std.mem.startsWith(u8, line, "@extern")) return null;
    const after = std.mem.trimStart(u8, line["@extern".len..], " \t");
    const open = std.mem.indexOfScalar(u8, after, '(');
    const name_end = open orelse {
        var e: usize = 0;
        while (e < after.len and (std.ascii.isAlphanumeric(after[e]) or after[e] == '_')) : (e += 1) {}
        if (e == 0) return null;
        return .{ .name = after[0..e], .returns_unit = false, .complete = false };
    };
    const name = trim(after[0..name_end]);
    if (!isIdentifier(name)) return null;
    if (open == null) return .{ .name = name, .returns_unit = false, .complete = false };

    var depth: usize = 0;
    var close: ?usize = null;
    for (after[open.?..], open.?..) |ch, i| {
        if (ch == '(') depth += 1;
        if (ch == ')') {
            if (depth == 0) return .{ .name = name, .returns_unit = false, .complete = false };
            depth -= 1;
            if (depth == 0) {
                close = i;
                break;
            }
        }
    }
    const cl = close orelse return .{ .name = name, .returns_unit = false, .complete = false };
    // Every parameter must be spelled `name: type` (leading & / ^ allowed).
    var params_ok = true;
    var it = std.mem.splitScalar(u8, after[open.? + 1 .. cl], ',');
    while (it.next()) |part| {
        const p = trim(part);
        if (p.len == 0) continue;
        var q = p;
        while (q.len > 0 and (q[0] == '&' or q[0] == '^')) q = trim(q[1..]);
        const colon = std.mem.indexOfScalar(u8, q, ':') orelse {
            params_ok = false;
            break;
        };
        if (!isIdentifier(trim(q[0..colon])) or trim(q[colon + 1 ..]).len == 0) {
            params_ok = false;
            break;
        }
    }

    const tail = std.mem.trimStart(u8, after[cl + 1 ..], " \t");
    if (!std.mem.startsWith(u8, tail, "->")) return .{ .name = name, .returns_unit = false, .complete = false };
    const ret = trim(tail["->".len..]);
    if (ret.len == 0) return .{ .name = name, .returns_unit = false, .complete = false };
    for (ret) |ch| if (std.ascii.isWhitespace(ch) or ch == ',') {
        return .{ .name = name, .returns_unit = false, .complete = false };
    };
    return .{
        .name = name,
        .returns_unit = std.mem.eql(u8, ret, "void") or std.mem.eql(u8, ret, "unit"),
        .complete = params_ok,
    };
}

/// Register signatures from already-resolved `.sai` file contents. A name
/// first seen as complete stays complete (forwarders re-import the real
/// declaration); an incomplete declaration is kept only when no complete one
/// exists for the same name.
fn registerSaiSources(allocator: std.mem.Allocator, ctx: *Ctx, sources: []const []const u8) !void {
    for (sources) |src| {
        var it = std.mem.splitScalar(u8, src, '\n');
        while (it.next()) |line| {
            const d = parseSaiDecl(line) orelse continue;
            var found: ?*ImportSig = null;
            for (ctx.import_sigs.items) |*e| if (std.mem.eql(u8, e.name, d.name)) {
                found = e;
                break;
            };
            if (found) |e| {
                if (d.complete) e.* = .{ .name = d.name, .returns_unit = d.returns_unit, .complete = true };
            } else {
                try ctx.import_sigs.append(allocator, .{
                    .name = d.name, .returns_unit = d.returns_unit, .complete = d.complete,
                });
            }
        }
    }
}

fn lookupImport(ctx: *const Ctx, name: []const u8) ?*const ImportSig {
    for (ctx.import_sigs.items) |*e| if (std.mem.eql(u8, e.name, name)) return e;
    return null;
}

// ---- Segment 36: provable fnptr bindings ---------------------------------

fn isBoundIn(scope: *const FnptrScope, name: []const u8, fnptr: bool) bool {
    const list = if (fnptr) scope.fnptr.items else scope.vtable.items;
    for (list) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

/// Scope 0 is reset at every function header (like string bindings); nested
/// blocks push their own table, so a binding never leaks out of its block.
fn isProvableFnptr(ctx: *const Ctx, name: []const u8) bool {
    var i = ctx.fnptr_scopes.items.len;
    while (i > 0) {
        i -= 1;
        if (isBoundIn(&ctx.fnptr_scopes.items[i], name, true)) return true;
    }
    return false;
}

fn isProvableVtable(ctx: *const Ctx, name: []const u8) bool {
    var i = ctx.fnptr_scopes.items.len;
    while (i > 0) {
        i -= 1;
        if (isBoundIn(&ctx.fnptr_scopes.items[i], name, false)) return true;
    }
    return false;
}

fn isGlobalVtable(ctx: *const Ctx, name: []const u8) bool {
    for (ctx.vtable_names.items) |v| if (std.mem.eql(u8, v, name)) return true;
    return false;
}

fn bindName(allocator: std.mem.Allocator, ctx: *Ctx, name: []const u8, fnptr: bool) !void {
    if (ctx.fnptr_scopes.items.len == 0 or !isIdentifier(name)) return;
    const scope = &ctx.fnptr_scopes.items[ctx.fnptr_scopes.items.len - 1];
    if (isBoundIn(scope, name, fnptr)) return;
    const list = if (fnptr) &scope.fnptr else &scope.vtable;
    try list.append(allocator, name);
}

/// `name = &VT` with a file-wide vtable const makes `name` a provable
/// vtable base. `name = load <base> + 0 as ptr` with a provable base makes
/// `name` a provable fnptr; so does a whole-RHS copy of another fnptr.
/// Unprovable sources are simply not registered — a later call site rejects
/// them loudly instead of this declaration line guessing a type.
fn registerFnptrBinding(allocator: std.mem.Allocator, ctx: *Ctx, line: []const u8) !void {
    const asn = assignmentLiteralRhs(trim(line)) orelse return;
    const name = asn.name;
    const rhs = trim(asn.rhs);
    if (rhs.len > 1 and rhs[0] == '&') {
        if (isGlobalVtable(ctx, rhs[1..]) and !isProvableVtable(ctx, name))
            try bindName(allocator, ctx, name, false);
        return;
    }
    if (std.mem.startsWith(u8, rhs, "load ")) {
        const rest = trim(rhs["load ".len..]);
        const plus = std.mem.indexOfScalar(u8, rest, '+') orelse return;
        const base = trim(rest[0..plus]);
        const off = trim(rest[plus + 1 ..]);
        if (!std.mem.startsWith(u8, off, "0 as ptr")) return;
        if (trim(off["0 as ptr".len..]).len != 0) return;
        if (isProvableVtable(ctx, base) and !isProvableFnptr(ctx, name))
            try bindName(allocator, ctx, name, true);
        return;
    }
    if (isIdentifier(rhs) and isProvableFnptr(ctx, rhs) and !isProvableFnptr(ctx, name))
        try bindName(allocator, ctx, name, true);
}

const CallLine = struct { lhs: ?[]const u8, call: CallSite };

/// Recognise the two call-sugar surfaces: `lhs = IDENT(args)` and the bare
/// statement `IDENT(args)`. Builtin instruction forms are not sugar sites.
fn callSurface(line: []const u8) ?CallLine {
    const t = trim(line);
    if (t.len == 0 or std.mem.startsWith(u8, t, "//") or t[0] == '@') return null;
    if (assignmentLiteralRhs(t)) |asn| {
        if (parseCallShape(asn.rhs)) |c| {
            if (!isCallBuiltin(c.name)) return .{ .lhs = asn.name, .call = c };
        }
    }
    if (parseCallShape(t)) |c| {
        if (!isCallBuiltin(c.name)) return .{ .lhs = null, .call = c };
    }
    return null;
}

fn lowerCall(allocator: std.mem.Allocator, line: []const u8, surf: CallLine, ctx: *const Ctx) ![]const u8 {
    const name = surf.call.name;
    const indent = leadingWhitespace(line);
    // A provable fnptr binding is the only callee that lowers to an indirect
    // call. Its return type is not tracked, so a bare call that would discard
    // a result is a boundary instead of a guess.
    if (isProvableFnptr(ctx, name)) {
        const lhs = surf.lhs orelse return error.FnptrResultDiscarded;
        return try std.fmt.allocPrint(allocator, "{s}{s} = call_indirect {s}({s})", .{ indent, lhs, name, surf.call.args });
    }
    if (lookupFunc(ctx, name)) |f| {
        if (isVarName(ctx, name)) return error.CallNameAmbiguous;
        if (surf.lhs) |lhs| {
            return try std.fmt.allocPrint(allocator, "{s}{s} = call @{s}({s})", .{ indent, lhs, name, surf.call.args });
        }
        if (!f.returns_unit) return error.CallResultDiscarded;
        return try std.fmt.allocPrint(allocator, "{s}call @{s}({s})", .{ indent, name, surf.call.args });
    }
    if (lookupImport(ctx, name)) |imp| {
        if (isVarName(ctx, name)) return error.CallNameAmbiguous;
        if (!imp.complete) return error.ImportSignatureIncomplete;
        if (surf.lhs) |lhs| {
            return try std.fmt.allocPrint(allocator, "{s}{s} = call @{s}({s})", .{ indent, lhs, name, surf.call.args });
        }
        if (!imp.returns_unit) return error.CallResultDiscarded;
        return try std.fmt.allocPrint(allocator, "{s}call @{s}({s})", .{ indent, name, surf.call.args });
    }
    // A binding exists but cannot be proved to be a fnptr / imported / local
    // function: name it in the error rather than guessing a call convention.
    if (isVarName(ctx, name)) return error.FnptrNotProvable;
    return error.CallTargetUndeclared;
}

fn callErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.CallTargetUndeclared => "`name(args)` callee is not a function declared in this .sa2 source or a complete signature in an imported .sai (SA2-DESIGN.md §92/§112)",
        error.CallNameAmbiguous => "`name(args)` callee is also a variable name; ambiguous call is a boundary (SA2-DESIGN.md §94)",
        error.CallResultDiscarded => "bare call to a non-void/non-unit function discards its result; assign it (SA2-DESIGN.md §93)",
        error.ImportSignatureIncomplete => "imported name has no complete `@extern name(params) -> ret` signature; call rejected (SA2-DESIGN.md §113)",
        error.FnptrNotProvable => "`name(args)` callee is not provably a fnptr binding; rejected without guessing (SA2-DESIGN.md §114)",
        error.FnptrResultDiscarded => "bare call to a fnptr discards a possibly non-void result; assign it (SA2-DESIGN.md §114)",
        else => "call sugar boundary (SA2-DESIGN.md §92-96/§112-116)",
    };
}

/// Segment 30: the exact label surface the SA flattener accepts
/// (`src/flattener/line_classifier.zig`): `L_` + at least one identifier
/// character + `:`. `L_ENTRY` is not privileged here — any `L_*` name counts
/// as an explicit entry label and must be preserved without duplication.
fn isEntryLabelLine(t: []const u8) bool {
    if (t.len < 4 or t[0] != 'L' or t[1] != '_' or t[t.len - 1] != ':') return false;
    for (t[2 .. t.len - 1]) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    }
    return true;
}

/// Segment 30: blanks and comment lines between a function header and its
/// first real body line are not a body line for the entry-label decision.
fn isEntryLabelSkippable(t: []const u8) bool {
    return t.len == 0 or std.mem.startsWith(u8, t, "//") or
        std.mem.startsWith(u8, t, "/*") or std.mem.startsWith(u8, t, "*") or
        std.mem.startsWith(u8, t, "*/");
}

// ---- Segment 32: embedded SA escape hatch --------------------------------
//
// A standalone `@sa:` line at statement position starts a verbatim block:
// every following line whose leading whitespace is strictly deeper than the
// header's is SA text, not SA2 source. The expander never parses, substitutes
// or macro-expands those lines — the downstream SA checker validates them
// exactly as if they had been written in a .sa file.

/// `@sa:` appearing anywhere except as a standalone statement-line header is
/// a loud boundary. Quote- and comment-aware so prose/strings never trigger.
fn containsSaToken(s: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and c == '@' and i + 3 < s.len and
            std.mem.eql(u8, s[i .. i + 3], "@sa") and s[i + 3] == ':')
        {
            if (i == 0 or !(std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_')) return true;
        }
        i += 1;
    }
    return false;
}

/// Collect a `@sa:` block's verbatim content. Each line is dedented by exactly
/// the header's leading-whitespace width, so an author who indents the body
/// one level deeper than `@sa:` gets SA text at the enclosing statement indent.
/// SA itself tolerates any amount of leading whitespace (核证见 RESULT §2);
/// this normalization exists only so the expansion is byte-comparable to
/// hand-written SA, never to give indentation any semantics. Returns null for
/// an empty block (no strictly-deeper line follows the header).
fn collectSaBlock(
    allocator: std.mem.Allocator,
    lines: []const []const u8,
    start: usize,
    header_indent: []const u8,
    consumed: *usize,
) !?[]const u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    var i = start;
    while (i < lines.len) : (i += 1) {
        const line = lines[i];
        const indent = leadingWhitespace(line);
        if (indent.len <= header_indent.len or !std.mem.startsWith(u8, indent, header_indent)) break;
        try out.appendSlice(line[header_indent.len..]);
        try out.append('\n');
    }
    consumed.* = i - start;
    if (out.items.len == 0) return null;
    return try out.toOwnedSlice();
}

/// Erase every `: string` parameter annotation in a function header, emitting
/// the exact bytes a hand-written `: ptr` signature would have. The parameter
/// names are registered in scope 0, which the caller resets at the header.
fn rewriteStringParams(
    allocator: std.mem.Allocator,
    line: []const u8,
    ctx: *Ctx,
) !?[]const u8 {
    const open = std.mem.indexOfScalar(u8, line, '(') orelse return null;
    const close = std.mem.indexOfScalarPos(u8, line, open + 1, ')') orelse return null;
    const Replacement = struct { start: usize, end: usize, name: []const u8 };
    var reps = std.array_list.Managed(Replacement).init(allocator);
    var cursor: usize = open + 1; // absolute offset of `part` in `line`
    var it = std.mem.splitScalar(u8, line[open + 1 .. close], ',');
    while (it.next()) |part| {
        defer cursor += part.len + 1; // +1 for the separating comma
        const colon = std.mem.indexOfScalar(u8, part, ':') orelse continue;
        var name = trim(part[0..colon]);
        while (name.len > 0 and (name[0] == '&' or name[0] == '^')) name = name[1..];
        if (!isIdentifier(name)) continue;
        var p = colon + 1;
        while (p < part.len and (part[p] == ' ' or part[p] == '\t')) p += 1;
        const tstart = p;
        while (p < part.len and (std.ascii.isAlphanumeric(part[p]) or part[p] == '_')) p += 1;
        if (!std.mem.eql(u8, part[tstart..p], "string")) continue;
        try reps.append(.{
            .start = cursor + tstart,
            .end = cursor + p,
            .name = name,
        });
    }
    if (reps.items.len == 0) return null;

    var out = std.array_list.Managed(u8).init(allocator);
    var pos: usize = 0;
    for (reps.items) |r| {
        try out.appendSlice(line[pos..r.start]);
        try out.appendSlice("ptr");
        pos = r.end;
    }
    try out.appendSlice(line[pos..]);
    if (ctx.string_scopes.items.len > 0) {
        const scope = &ctx.string_scopes.items[0];
        for (reps.items) |r| {
            var exists = false;
            for (scope.bindings.items) |b| {
                if (std.mem.eql(u8, b.name, r.name)) {
                    exists = true;
                    break;
                }
            }
            if (!exists) try scope.bindings.append(allocator, .{ .name = r.name, .const_name = "" });
        }
    }
    return try out.toOwnedSlice();
}

/// Segment 36: `: fnptr` parameter annotations are erased to `: ptr` exactly
/// like `: string` (byte-identical to a hand-written `ptr` signature) and bind
/// the parameter as a provable function pointer in this function only.
fn rewriteFnptrParams(
    allocator: std.mem.Allocator,
    line: []const u8,
    ctx: *Ctx,
) !?[]const u8 {
    const open = std.mem.indexOfScalar(u8, line, '(') orelse return null;
    const close = std.mem.indexOfScalarPos(u8, line, open + 1, ')') orelse return null;
    const Replacement = struct { start: usize, end: usize, name: []const u8 };
    var reps = std.array_list.Managed(Replacement).init(allocator);
    var cursor: usize = open + 1;
    var it = std.mem.splitScalar(u8, line[open + 1 .. close], ',');
    while (it.next()) |part| {
        defer cursor += part.len + 1;
        const colon = std.mem.indexOfScalar(u8, part, ':') orelse continue;
        var name = trim(part[0..colon]);
        while (name.len > 0 and (name[0] == '&' or name[0] == '^')) name = name[1..];
        if (!isIdentifier(name)) continue;
        var p = colon + 1;
        while (p < part.len and (part[p] == ' ' or part[p] == '\t')) p += 1;
        const tstart = p;
        while (p < part.len and (std.ascii.isAlphanumeric(part[p]) or part[p] == '_')) p += 1;
        if (!std.mem.eql(u8, part[tstart..p], "fnptr")) continue;
        try reps.append(.{ .start = cursor + tstart, .end = cursor + p, .name = name });
    }
    if (reps.items.len == 0) return null;

    var out = std.array_list.Managed(u8).init(allocator);
    var pos: usize = 0;
    for (reps.items) |r| {
        try out.appendSlice(line[pos..r.start]);
        try out.appendSlice("ptr");
        pos = r.end;
    }
    try out.appendSlice(line[pos..]);
    if (ctx.fnptr_scopes.items.len > 0) {
        for (reps.items) |r| try bindName(allocator, ctx, r.name, true);
    }
    return try out.toOwnedSlice();
}

// ---- Segment 27: Vec declarations and method sugar -----------------------
//
// `vec NAME i64` (or `vec NAME DeclaredStruct`) is a zero-byte-emission,
// declaration-position table entry. `NAME.new()` constructs an explicitly
// declared Vec value; push / len / ptr / get / set on that value lower to the
// exact c06 handwritten protocol (sa_vec_* calls and Vec_ptr / ptr_add /
// load / store). No type inference, no ownership inference, no temporary
// tracking: an undeclared receiver is a loud, line-numbered boundary, and
// undeclared sites keep writing the raw protocol unchanged.
// See SA2-DESIGN.md §72-76.

const VecDecl = struct {
    name: []const u8,
    elem: []const u8, // "i64" or a previously declared struct name
};

const VecValue = struct {
    name: []const u8,
    decl: []const u8, // the declared Vec name this value was constructed from
    elem: []const u8,
};

const VecScope = struct {
    decls: std.ArrayListUnmanaged(VecDecl) = .empty,
    values: std.ArrayListUnmanaged(VecValue) = .empty,
};

/// A `vec` token only denotes the sugar declaration when it has the full
/// `vec NAME ELEM` shape. An existing `.sa2` register literally named `vec`
/// (`vec = alloc Vec_SIZE`) is plain SA and must pass through untouched.
fn vecDeclTokenAt(s: []const u8, i: usize) bool {
    if (i + 3 > s.len or !std.mem.eql(u8, s[i .. i + 3], "vec")) return false;
    if (i > 0 and (std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_' or s[i - 1] == '@')) return false;
    if (i + 3 < s.len and (std.ascii.isAlphanumeric(s[i + 3]) or s[i + 3] == '_')) return false;
    var p = skipStructSpace(s, i + 3);
    const name_end = structWordEnd(s, p);
    if (name_end == p) return false;
    p = skipStructSpace(s, name_end);
    return structWordEnd(s, p) > p;
}

fn isVecKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "vec")) return false;
    if (!(t.len == 3 or t[3] == ' ' or t[3] == '\t')) return false;
    // `vec = alloc ...` is an existing SA register named vec, not a decl.
    const p = skipStructSpace(t, 3);
    return !(p < t.len and t[p] == '=');
}

/// Declaration-shaped `vec` outside declaration position (quote/comment
/// aware), so `@import "sa_std/vec.sa"`, `@sa_vec_new` and a register named
/// `vec` never trip the declaration guard.
fn containsVecToken(s: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and vecDeclTokenAt(s, i)) return true;
        i += 1;
    }
    return false;
}

fn lookupVec(ctx: *const Ctx, name: []const u8) ?*const VecDecl {
    var si = ctx.vec_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const ds = ctx.vec_scopes.items[si].decls.items;
        var di = ds.len;
        while (di > 0) {
            di -= 1;
            if (std.mem.eql(u8, ds[di].name, name)) return &ds[di];
        }
    }
    return null;
}

fn lookupVecValue(ctx: *const Ctx, name: []const u8) ?*const VecValue {
    var si = ctx.vec_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const vs = ctx.vec_scopes.items[si].values.items;
        var vi = vs.len;
        while (vi > 0) {
            vi -= 1;
            if (std.mem.eql(u8, vs[vi].name, name)) return &vs[vi];
        }
    }
    return null;
}

/// `vec NAME ELEM` on one line. ELEM is `i64` or an already declared struct
/// name — the same released token set as struct declarations (§62). Any other
/// token is a loud boundary; the declaration itself emits no bytes.
fn parseVecDecl(allocator: std.mem.Allocator, line: []const u8, ctx: *const Ctx) !VecDecl {
    const t = trim(line);
    var p = skipStructSpace(t, 3);
    const name_end = structWordEnd(t, p);
    if (name_end == p) return error.VecMissingName;
    const name = t[p..name_end];
    if (!isIdentifier(name)) return error.VecMissingName;
    p = skipStructSpace(t, name_end);
    if (p >= t.len) return error.VecMalformed;
    const elem_end = structWordEnd(t, p);
    if (elem_end == p) return error.VecMalformed;
    const elem = t[p..elem_end];
    p = skipStructSpace(t, elem_end);
    if (p != t.len and !std.mem.startsWith(u8, t[p..], "//")) return error.VecMalformed;
    if (!std.mem.eql(u8, elem, "i64")) {
        if (lookupStruct(ctx, elem) == null) {
            if (std.mem.eql(u8, elem, "i32") or std.mem.eql(u8, elem, "ptr") or
                std.mem.eql(u8, elem, "u64") or std.mem.eql(u8, elem, "u8"))
                return error.VecElemTypeUnsupported;
            return error.VecElemTypeUndeclared;
        }
    }
    _ = allocator;
    return .{ .name = name, .elem = elem };
}

/// Store type / byte width of one element. `i64` uses the c06 handwritten
/// shape verbatim (4-byte `i32` slot); a declared struct uses its 8-byte
/// pointer slot from §24. Neither is guessed from a value or a context.
const VecElemShape = struct { width: usize, ty: []const u8 };

fn vecElemShape(elem: []const u8) VecElemShape {
    return if (std.mem.eql(u8, elem, "i64")) .{ .width = 4, .ty = "i32" } else .{ .width = 8, .ty = "ptr" };
}

const VecCall = struct {
    recv: []const u8,
    method: []const u8,
    args: []const []const u8,
};

fn stripVecTrailingComment(s: []const u8) []const u8 {
    var in_string = false;
    for (s, 0..) |c, i| {
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') return trim(s[0..i]);
    }
    return trim(s);
}

/// Parse `<recv>.<method>(<plain args>)` covering the whole expression. Args
/// are plain tokens (identifiers / integer literals); no nested calls, no
/// expressions, no temporaries — anything else is not a released method form.
fn parseVecCall(allocator: std.mem.Allocator, s_in: []const u8) ?VecCall {
    const s = stripVecTrailingComment(s_in);
    const dot = std.mem.indexOfScalar(u8, s, '.') orelse return null;
    const recv = trim(s[0..dot]);
    if (!isIdentifier(recv)) return null;
    var p = skipStructSpace(s, dot + 1);
    const mend = structWordEnd(s, p);
    if (mend == p) return null;
    const method = s[p..mend];
    p = skipStructSpace(s, mend);
    if (p >= s.len or s[p] != '(') return null;
    const close = std.mem.lastIndexOfScalar(u8, s, ')') orelse return null;
    if (close < p) return null;
    if (trim(s[close + 1 ..]).len != 0) return null;
    const body = s[p + 1 .. close];
    var args = std.array_list.Managed([]const u8).init(allocator);
    defer args.deinit();
    var from: usize = 0;
    while (true) {
        const comma = std.mem.indexOfScalarPos(u8, body, from, ',');
        const end = comma orelse body.len;
        const arg = trim(body[from..end]);
        if (arg.len == 0 and (comma != null or body.len != 0)) return null;
        if (arg.len != 0) args.append(arg) catch return null;
        if (comma == null) break;
        from = comma.? + 1;
    }
    const owned = allocator.dupe([]const u8, args.items) catch return null;
    return .{ .recv = recv, .method = method, .args = owned };
}

fn isVecIntLiteral(s: []const u8) bool {
    if (s.len == 0) return false;
    var i: usize = if (s[0] == '-') 1 else 0;
    if (i == s.len) return false;
    while (i < s.len) : (i += 1) if (!std.ascii.isDigit(s[i])) return false;
    return true;
}

fn isVecOperand(s: []const u8) bool {
    return isIdentifier(s) or isVecIntLiteral(s);
}

fn isOwnVecError(err: anyerror) bool {
    return switch (err) {
        error.VecMissingName, error.VecMalformed, error.VecElemTypeUnsupported,
        error.VecElemTypeUndeclared, error.VecRedefinition, error.VecNotDecl,
        error.VecUndeclaredReceiver, error.VecMethodUnsupported,
        error.VecMethodMalformed, error.VecMethodBadContext => true,
        else => false,
    };
}

fn vecErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.VecMissingName => "vec declaration missing name (expected `vec NAME i64`)",
        error.VecMalformed => "malformed vec declaration (expected `vec NAME ELEM` on one line)",
        error.VecElemTypeUnsupported => "vec element type not released: only `i64` and already-declared struct names (SA2-DESIGN.md §72)",
        error.VecElemTypeUndeclared => "vec element type must be `i64` or an already-declared struct name",
        error.VecRedefinition => "vec redeclared in the same scope",
        error.VecNotDecl => "vec is only allowed as a declaration at line start (SA2-DESIGN.md §72)",
        error.VecUndeclaredReceiver => "Vec method receiver is not an explicitly declared Vec binding (SA2-DESIGN.md §73)",
        error.VecMethodUnsupported => "Vec method not released (new / push / len / ptr / get / set only)",
        error.VecMethodMalformed => "malformed Vec method call (plain arguments only, no nested calls or temporaries)",
        error.VecMethodBadContext => "Vec method is only allowed as a whole assignment RHS or a bare `v.set(...)` statement (SA2-DESIGN.md §73)",
        else => "Vec sugar boundary (SA2-DESIGN.md §72-76)",
    };
}

/// Lower one released method call. `lhs` is null for a bare `set` statement.
/// Lowered lines are appended verbatim; only `new` is emitted as a tracked
/// assignment so phase-2 auto-! reproduces the c06 `!v` at scope exit.
fn lowerVecCall(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    call: VecCall,
    lhs: ?[]const u8,
    indent: []const u8,
    ctx: *Ctx,
) !bool {
    const is_new = std.mem.eql(u8, call.method, "new");
    if (is_new) {
        const decl = lookupVec(ctx, call.recv) orelse return error.VecUndeclaredReceiver;
        if (call.args.len != 0 or lhs == null) return error.VecMethodMalformed;
        const scope = &ctx.vec_scopes.items[ctx.vec_scopes.items.len - 1];
        for (scope.values.items) |v| if (std.mem.eql(u8, v.name, lhs.?)) return error.VecRedefinition;
        try scope.values.append(allocator, .{ .name = lhs.?, .decl = decl.name, .elem = decl.elem });
        try appendLine(out, allocator, "{s}{s} = call @sa_vec_new()", .{ indent, lhs.? });
        return true; // tracked: phase 2 emits the matching `!lhs` at scope exit
    }

    const value = lookupVecValue(ctx, call.recv) orelse return error.VecUndeclaredReceiver;
    const shape = vecElemShape(value.elem);
    if (std.mem.eql(u8, call.method, "push")) {
        if (lhs == null or call.args.len != 1 or !isVecOperand(call.args[0])) return error.VecMethodMalformed;
        try appendLine(out, allocator, "{s}{s} = call @sa_vec_push(^{s}, {s}, {d})", .{
            indent, lhs.?, value.name, call.args[0], shape.width,
        });
    } else if (std.mem.eql(u8, call.method, "len")) {
        if (lhs == null or call.args.len != 0) return error.VecMethodMalformed;
        try appendLine(out, allocator, "{s}{s} = load {s}+Vec_len as u64", .{ indent, lhs.?, value.name });
    } else if (std.mem.eql(u8, call.method, "ptr")) {
        if (lhs == null or call.args.len != 0) return error.VecMethodMalformed;
        try appendLine(out, allocator, "{s}{s} = load {s}+Vec_ptr as ptr", .{ indent, lhs.?, value.name });
    } else if (std.mem.eql(u8, call.method, "get") or std.mem.eql(u8, call.method, "set")) {
        const is_set = std.mem.eql(u8, call.method, "set");
        const want_args: usize = if (is_set) 3 else 2;
        if (call.args.len != want_args) return error.VecMethodMalformed;
        const base = call.args[0];
        if (!isIdentifier(base)) return error.VecMethodMalformed;
        const idx = call.args[1];
        if (!isVecIntLiteral(idx) or idx[0] == '-') return error.VecMethodMalformed;
        const off = std.fmt.parseInt(usize, idx, 10) catch return error.VecMethodMalformed;
        if (!is_set and lhs == null) return error.VecMethodMalformed;
        if (is_set and lhs != null) return error.VecMethodBadContext;
        if (is_set and !isVecOperand(call.args[2])) return error.VecMethodMalformed;
        // Deterministic, collision-free temp name; p0/p1/p2 for the c06 reads.
        const temp = try std.fmt.allocPrint(allocator, "p{d}", .{ctx.vec_temp_counter});
        ctx.vec_temp_counter += 1;
        try appendLine(out, allocator, "{s}{s} = ptr_add {s}, {d}", .{
            indent, temp, base, off * shape.width,
        });
        if (is_set) {
            try appendLine(out, allocator, "{s}store {s}+0, {s} as {s}", .{
                indent, temp, call.args[2], shape.ty,
            });
        } else {
            try appendLine(out, allocator, "{s}{s} = load {s}+0 as {s}", .{
                indent, lhs.?, temp, shape.ty,
            });
        }
        try appendLine(out, allocator, "{s}!{s}", .{ indent, temp });
    } else {
        return error.VecMethodUnsupported;
    }
    return false;
}

/// Any `.new(` / `.push(` / `.len(` / `.ptr(` / `.get(` / `.set(` left on a
/// line the method path did not consume is a loud boundary. Native SA text
/// (`@import "sa_std/vec.sa"`, raw `call @sa_vec_*`) has no such surface.
fn hasBadVecSurface(line: []const u8) bool {
    const t = trim(line);
    if (std.mem.startsWith(u8, t, "@import") or std.mem.startsWith(u8, t, "//")) return false;
    const methods = [_][]const u8{ "new", "push", "len", "ptr", "get", "set" };
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) {
        const c = line[i];
        if (c == '"' and (i == 0 or line[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < line.len and line[i + 1] == '/') return false;
        if (!in_string and c == '.') {
            for (methods) |m| {
                if (std.mem.startsWith(u8, line[i + 1 ..], m)) {
                    const end = i + 1 + m.len;
                    var p = end;
                    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
                    if (p < line.len and line[p] == '(') return true;
                }
            }
        }
        i += 1;
    }
    return false;
}

// ---- Segment 33: fixed-length buffer declaration + index access ---------
//
// `buf NAME TYPE LEN` is a zero-byte-emission, declaration-position table
// entry that also binds NAME. The canonical form emits `stack_alloc` plus
// deterministic per-slot zero stores; `raw` emits only the allocation, so an
// author who initialises every slot can reproduce the hand-written c03/c09
// byte-for-byte. `a[i]` lowers to the hand-written off / addr / load-or-store
// chain using the element width from the declaration: no bounds checks, no
// type inference, no ownership tracking. See SA2-DESIGN.md §107-111.

const BufBinding = struct {
    name: []const u8,
    elem: []const u8,
    len: usize,
    width: usize,
};

const BufScope = struct {
    bindings: std.ArrayListUnmanaged(BufBinding) = .empty,
};

/// Released element types and their byte widths. `ptr` is a released SA `as`
/// type (§50.6) but is not a numeric buffer element; an unknown token is a
/// loud boundary, never a guessed width.
fn bufElemWidth(elem: []const u8) ?usize {
    if (std.mem.eql(u8, elem, "u8")) return 1;
    if (std.mem.eql(u8, elem, "u16")) return 2;
    if (std.mem.eql(u8, elem, "u32") or std.mem.eql(u8, elem, "i32")) return 4;
    if (std.mem.eql(u8, elem, "u64") or std.mem.eql(u8, elem, "i64")) return 8;
    return null;
}

/// `buf` only denotes the sugar when it has the full declaration shape
/// `buf NAME TYPE LEN`; a register named `buf` (`buf = take ...`) stays SA.
fn bufDeclTokenAt(s: []const u8, i: usize) bool {
    if (i + 3 > s.len or !std.mem.eql(u8, s[i .. i + 3], "buf")) return false;
    if (i > 0 and (std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_' or s[i - 1] == '@')) return false;
    if (i + 3 < s.len and (std.ascii.isAlphanumeric(s[i + 3]) or s[i + 3] == '_')) return false;
    var p = skipStructSpace(s, i + 3);
    const ne = structWordEnd(s, p);
    if (ne == p) return false;
    p = skipStructSpace(s, ne);
    const te = structWordEnd(s, p);
    if (te == p) return false;
    p = skipStructSpace(s, te);
    const le = memParseInt(s, &p);
    return le != null;
}

fn isBufKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "buf")) return false;
    if (!(t.len == 3 or t[3] == ' ' or t[3] == '\t')) return false;
    const p = skipStructSpace(t, 3);
    return !(p < t.len and t[p] == '=');
}

/// Declaration-shaped `buf` outside declaration position (quote/comment
/// aware), so prose and a register named `buf` never trip the guard.
fn containsBufToken(s: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and bufDeclTokenAt(s, i)) return true;
        i += 1;
    }
    return false;
}

fn lookupBuf(ctx: *const Ctx, name: []const u8) ?*const BufBinding {
    var si = ctx.buf_scopes.items.len;
    while (si > 0) {
        si -= 1;
        const bs = ctx.buf_scopes.items[si].bindings.items;
        var bi = bs.len;
        while (bi > 0) {
            bi -= 1;
            if (std.mem.eql(u8, bs[bi].name, name)) return &bs[bi];
        }
    }
    return null;
}

const BufDecl = struct {
    binding: BufBinding,
    zero_init: bool,
};

/// `buf NAME TYPE LEN [raw]` on one line. LEN is a positive decimal integer;
/// TYPE must be one of the released numeric element widths. The optional
/// `raw` marker suppresses zero stores and emits only the allocation.
fn parseBufDecl(line: []const u8, ctx: *const Ctx) !BufDecl {
    _ = ctx;
    const t = stripVecTrailingComment(line);
    var p = skipStructSpace(t, 3);
    const ne = structWordEnd(t, p);
    if (ne == p) return error.BufMissingName;
    const name = t[p..ne];
    if (!isIdentifier(name)) return error.BufMissingName;
    p = skipStructSpace(t, ne);
    const te = structWordEnd(t, p);
    if (te == p) return error.BufMissingType;
    const elem = t[p..te];
    p = skipStructSpace(t, te);
    const le = memParseInt(t, &p);
    if (le == null) return error.BufMissingLen;
    const len = std.fmt.parseInt(usize, le.?, 10) catch return error.BufBadLength;
    if (len == 0) return error.BufBadLength;
    const width = bufElemWidth(elem) orelse {
        if (std.mem.eql(u8, elem, "ptr") or std.mem.eql(u8, elem, "f64") or std.mem.eql(u8, elem, "f32"))
            return error.BufElemTypeUnsupported;
        return error.BufElemTypeUndeclared;
    };
    if (len > max_source_bytes / width) return error.BufBadLength;
    var zero_init = true;
    p = skipStructSpace(t, p);
    if (p < t.len) {
        const we = structWordEnd(t, p);
        if (we == p or !std.mem.eql(u8, t[p..we], "raw") or !memAtEnd(t, we))
            return error.BufMalformed;
        zero_init = false;
    }
    return .{ .binding = .{ .name = name, .elem = elem, .len = len, .width = width }, .zero_init = zero_init };
}

fn isOwnBufError(err: anyerror) bool {
    return switch (err) {
        error.BufMissingName, error.BufMissingType, error.BufMissingLen, error.BufBadLength,
        error.BufMalformed, error.BufElemTypeUnsupported, error.BufElemTypeUndeclared,
        error.BufRedefinition, error.BufNotDecl, error.BufUndeclaredReceiver,
        error.BufNotBufferBinding, error.BufIndexMalformed, error.BufIndexBadContext,
        error.BufIndexTempCollision => true,
        else => false,
    };
}

fn bufErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.BufMissingName => "buf declaration missing name (expected `buf NAME TYPE LEN`)",
        error.BufMissingType => "buf declaration missing element type (expected `buf NAME TYPE LEN`)",
        error.BufMissingLen => "buf declaration missing length (expected `buf NAME TYPE LEN`)",
        error.BufBadLength => "buf length must be a positive decimal integer with a representable byte size",
        error.BufMalformed => "malformed buf declaration (expected `buf NAME TYPE LEN [raw]` on one line)",
        error.BufElemTypeUnsupported => "buf element type not released: use u8/u16/u32/i32/u64/i64 (SA2-DESIGN.md §108)",
        error.BufElemTypeUndeclared => "unknown buf element type (use u8/u16/u32/i32/u64/i64)",
        error.BufRedefinition => "buffer redeclared in the same scope",
        error.BufNotDecl => "buf is only allowed as a declaration at line start (SA2-DESIGN.md §108)",
        error.BufUndeclaredReceiver => "index receiver is not declared by a preceding `buf NAME TYPE LEN` (SA2-DESIGN.md §109)",
        error.BufNotBufferBinding => "index receiver is a register binding, not a declared buffer (SA2-DESIGN.md §109)",
        error.BufIndexMalformed => "malformed buffer index (expected `NAME[i]` with a plain integer literal or identifier)",
        error.BufIndexBadContext => "buffer index is only allowed as a whole assignment RHS or a bare `a[i] = v` statement (SA2-DESIGN.md §109)",
        error.BufIndexTempCollision => "buffer index needs `off`/`addr` protocol names; rename the existing `off`/`addr` register (SA2-DESIGN.md §109)",
        else => "buffer sugar boundary (SA2-DESIGN.md §107-111)",
    };
}

/// Emit the declaration: one `stack_alloc` and, unless `raw`, one explicit
/// zero store per slot. These are existing SA instructions, always emitted
/// as `.generated` so phase-2 auto-! is unchanged.
fn lowerBufDecl(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    indent: []const u8,
    decl: BufDecl,
) !void {
    const b = decl.binding;
    try appendLine(out, allocator, "{s}{s} = stack_alloc {d}", .{ indent, b.name, b.len * b.width });
    if (decl.zero_init) {
        var i: usize = 0;
        while (i < b.len) : (i += 1) {
            try appendLine(out, allocator, "{s}store {s}+{d}, 0 as {s}", .{ indent, b.name, i * b.width, b.elem });
        }
    }
}

const BufIndex = struct {
    name: []const u8,
    index: []const u8,
    literal: ?usize,
};

/// Parse a whole `NAME[i]`; the index is a plain non-negative decimal literal
/// or an identifier. No expressions, no chained brackets, no casts.
fn parseBufIndex(s_in: []const u8) ?BufIndex {
    const s = stripVecTrailingComment(s_in);
    const open = std.mem.indexOfScalar(u8, s, '[') orelse return null;
    const close = std.mem.lastIndexOfScalar(u8, s, ']') orelse return null;
    if (close <= open + 1 or trim(s[close + 1 ..]).len != 0) return null;
    const name = trim(s[0..open]);
    if (!isIdentifier(name)) return null;
    const index = trim(s[open + 1 .. close]);
    if (isVecIntLiteral(index)) {
        const off = std.fmt.parseInt(usize, index, 10) catch return null;
        return .{ .name = name, .index = index, .literal = off };
    }
    if (!isIdentifier(index)) return null;
    return .{ .name = name, .index = index, .literal = null };
}

fn requireBufBinding(ctx: *const Ctx, name: []const u8) !*const BufBinding {
    if (lookupBuf(ctx, name)) |b| return b;
    if (isVarName(ctx, name)) return error.BufNotBufferBinding;
    return error.BufUndeclaredReceiver;
}

/// The fixed protocol names `off`/`addr` must not silently clobber an
/// author-visible register. A literal index needs no protocol names at all.
fn checkBufIndexTemps(ctx: *const Ctx) !void {
    if (isVarName(ctx, "off") or isVarName(ctx, "addr")) return error.BufIndexTempCollision;
    if (lookupBuf(ctx, "off") != null or lookupBuf(ctx, "addr") != null) return error.BufIndexTempCollision;
}

/// Append the hand-written off / addr chain for a variable index. Width 1
/// folds the index straight into `ptr_add` (the c09 shape); wider elements
/// reuse the existing expression layer for `off = i * W`, so temp numbering
/// matches the hand-written c03 exactly.
fn lowerBufAddress(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    indent: []const u8,
    b: *const BufBinding,
    idx: []const u8,
    ctx: *Ctx,
) !void {
    if (b.width == 1) {
        try appendLine(out, allocator, "{s}addr = ptr_add {s}, {s}", .{ indent, b.name, idx });
        return;
    }
    try checkBufIndexTemps(ctx);
    const off_line = try std.fmt.allocPrint(allocator, "{s}off = {s} * {d}", .{ indent, idx, b.width });
    const expanded = (try expandAssignment(allocator, off_line, ctx)) orelse return error.BufIndexMalformed;
    var it = std.mem.splitScalar(u8, expanded, '\n');
    while (it.next()) |gl| {
        if (gl.len == 0) continue;
        try out.appendSlice(gl);
        try out.append('\n');
    }
    try appendLine(out, allocator, "{s}addr = ptr_add {s}, off", .{ indent, b.name });
}

fn lowerBufRead(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    indent: []const u8,
    b: *const BufBinding,
    idx: BufIndex,
    lhs: []const u8,
    ctx: *Ctx,
) !void {
    if (idx.literal) |off| {
        try appendLine(out, allocator, "{s}{s} = load {s}+{d} as {s}", .{ indent, lhs, b.name, off * b.width, b.elem });
        return;
    }
    try lowerBufAddress(allocator, out, indent, b, idx.index, ctx);
    try appendLine(out, allocator, "{s}{s} = load addr+0 as {s}", .{ indent, lhs, b.elem });
}

fn lowerBufWrite(
    allocator: std.mem.Allocator,
    out: *std.array_list.Managed(u8),
    indent: []const u8,
    b: *const BufBinding,
    idx: BufIndex,
    rhs: []const u8,
    ctx: *Ctx,
) !void {
    if (idx.literal == null) try lowerBufAddress(allocator, out, indent, b, idx.index, ctx);
    const v = trim(rhs);
    if (v.len == 0 or std.mem.indexOfScalar(u8, v, '[') != null or
        std.mem.indexOfScalar(u8, v, '"') != null) return error.BufIndexMalformed;
    var expr: ?*Expr = try parseExpression(allocator, v);
    if (expr == null) {
        // A bare literal / identifier / opaque call is plain SA, not an
        // expression owned by the expander; evalExpr still handles it with
        // zero generated lines, matching the hand-written store operand.
        var p = ExprParser{ .allocator = allocator, .src = v };
        const e = p.parseExpr() catch return error.BufIndexMalformed;
        if (p.next() != .eof) return error.BufIndexMalformed;
        expr = e;
    }
    const value = try evalExpr(out, allocator, expr.?, indent, ctx);
    if (idx.literal) |off| {
        try appendLine(out, allocator, "{s}store {s}+{d}, {s} as {s}", .{ indent, b.name, off * b.width, value, b.elem });
    } else {
        try appendLine(out, allocator, "{s}store addr+0, {s} as {s}", .{ indent, value, b.elem });
    }
}

/// Any `IDENT[` left on a line the index paths did not consume is a loud
/// boundary. `[MACRO]` / `[END_MACRO]` directive lines have no leading
/// identifier and keep passing through untouched.
fn hasBadBufSurface(line: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) {
        const c = line[i];
        if (c == '"' and (i == 0 or line[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < line.len and line[i + 1] == '/') return false;
        if (!in_string and (std.ascii.isAlphabetic(c) or c == '_')) {
            i += 1;
            while (i < line.len and (std.ascii.isAlphanumeric(line[i]) or line[i] == '_')) i += 1;
            var p = i;
            while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
            if (p < line.len and line[p] == '[') return true;
            continue;
        }
        i += 1;
    }
    return false;
}

/// Count `{` / `}` outside strings and `//` comments, for the future-decl
/// pre-scan only. This is a lexical guard, not a parser: nested blocks are
/// skipped so a block-local const never enters the enclosing scope's table.
fn braceDelta(s: []const u8) isize {
    var delta: isize = 0;
    var in_string = false;
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string) {
            if (c == '{') delta += 1 else if (c == '}') delta -= 1;
        }
        i += 1;
    }
    return delta;
}

fn prescanFutureConsts(
    allocator: std.mem.Allocator,
    ctx: *Ctx,
    lines: []const []const u8,
    start: usize,
) !void {
    var depth: isize = 0;
    var i = start;
    while (i < lines.len) : (i += 1) {
        const t = trim(lines[i]);
        if (depth == 0 and std.mem.startsWith(u8, t, "}")) break;
        if (depth == 0 and isConstKeywordAt(t)) {
            if (constDeclParts(lines[i]) catch null) |parts| {
                const scope = &ctx.const_scopes.items[ctx.const_scopes.items.len - 1];
                var known = false;
                for (scope.future.items) |n| {
                    if (std.mem.eql(u8, n, parts.name)) {
                        known = true;
                        break;
                    }
                }
                if (!known) try scope.future.append(allocator, parts.name);
            }
        }
        depth += braceDelta(t);
        if (depth < 0) break;
    }
}

/// Whole-word replacement of known const names. Strings, trailing comments
/// and `@`-sigilled identifiers are left byte-for-byte untouched. When no
/// const is in scope the caller skips this entirely, so files without const
/// cannot change by even one byte.
fn substituteConsts(
    allocator: std.mem.Allocator,
    ctx: *const Ctx,
    line: []const u8,
) ![]const u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) {
        const c = line[i];
        if (c == '"' and (i == 0 or line[i - 1] != '\\')) {
            in_string = !in_string;
            try out.append(c);
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < line.len and line[i + 1] == '/') {
            try out.appendSlice(line[i..]);
            break;
        }
        if (!in_string and (std.ascii.isAlphanumeric(c) or c == '_')) {
            const start = i;
            i += 1;
            while (i < line.len and (std.ascii.isAlphanumeric(line[i]) or line[i] == '_')) i += 1;
            const word = line[start..i];
            if (start > 0 and line[start - 1] == '@') {
                try out.appendSlice(word); // @main, @f, @const, ...
            } else if (lookupConst(ctx, word)) |lit| {
                try out.appendSlice(lit);
            } else if (isFutureConst(ctx, word)) {
                return error.ConstUseBeforeDecl;
            } else {
                try out.appendSlice(word);
            }
            continue;
        }
        try out.append(c);
        i += 1;
    }
    return try out.toOwnedSlice();
}

/// Expand an assignment line that carries an infix expression. Compound
/// assignments (`+=`, `-=`, `*=`) are first rewritten to `x = x op e`.
/// Returns null for lines that are not expressions owned by the expander.
fn expandAssignment(allocator: std.mem.Allocator, line: []const u8, ctx: *Ctx) !?[]const u8 {
    const t = trim(line);
    const indent = leadingWhitespace(line);
    // A comment may mention `x += 1` as prose; never treat it as code.
    if (std.mem.startsWith(u8, t, "//")) return null;
    // Segment 19: a standalone memory_addr assignment descends to the exact
    // same SA line. Return the original bytes so scope/ownership tracking is
    // unchanged (`.raw` semantics) — zero new semantics, zero extra temps.
    if (std.mem.indexOfScalar(u8, t, '=')) |eq| {
        if (eq > 0 and !(t[eq - 1] == '=' or t[eq - 1] == '!' or
            t[eq - 1] == '<' or t[eq - 1] == '>'))
        {
            const name = trim(t[0..eq]);
            if (isIdentifier(name)) {
                if (parseMemWhole(trim(t[eq + 1 ..]))) |f| {
                    switch (f) {
                        .store => {},
                        else => return try allocator.dupe(u8, line),
                    }
                }
            }
        }
    }
    var work = t;

    const comps = [_]struct { tok: []const u8, sym: []const u8 }{
        .{ .tok = "+=", .sym = "+" },
        .{ .tok = "-=", .sym = "-" },
        .{ .tok = "*=", .sym = "*" },
    };
    for (comps) |c| {
        if (std.mem.indexOf(u8, work, c.tok)) |p| {
            const name = trim(work[0..p]);
            if (!isIdentifier(name)) return error.BadCompoundAssign;
            const rhs = trim(work[p + c.tok.len ..]);
            if (rhs.len == 0) return error.BadCompoundAssign;
            work = try std.fmt.allocPrint(allocator, "{s} = {s} {s} {s}", .{ name, name, c.sym, rhs });
            break;
        }
    }

    const eq = std.mem.indexOfScalar(u8, work, '=') orelse return null;
    if (eq > 0) {
        const prev = work[eq - 1];
        if (prev == '=' or prev == '!' or prev == '<' or prev == '>') return null;
    }
    const name = trim(work[0..eq]);
    if (!isIdentifier(name)) return null;
    const rhs = trim(work[eq + 1 ..]);

    const expr = (try parseExpression(allocator, rhs)) orelse return null;
    var buf = std.array_list.Managed(u8).init(allocator);
    const operand = try evalExpr(&buf, allocator, expr, indent, ctx);
    try appendLine(&buf, allocator, "{s}{s} = {s}", .{ indent, name, operand });
    return try buf.toOwnedSlice();
}

/// Returns the byte length of the `while ` / `for ` prefix when `t` opens a
/// loop line, else null. `while(` / `for(` are deliberately recognised so they
/// can be rejected with a clear "malformed loop" error instead of passing
/// through as SA text.
fn loopKeywordPrefix(t: []const u8) ?usize {
    if (std.mem.startsWith(u8, t, "while ")) return 6;
    if (std.mem.startsWith(u8, t, "for ")) return 4;
    if (std.mem.startsWith(u8, t, "while(") or std.mem.startsWith(u8, t, "for(")) return 0;
    return null;
}

/// Parse a `while <cond> {` / `for <cond> {` block. `prefix_len` is 6 for
/// `while ` and 4 for `for `; 0 means the malformed `keyword(` form.
fn parseLoop(
    allocator: std.mem.Allocator,
    lines: []const []const u8,
    idx: *usize,
    ctx: *Ctx,
    prefix_len: usize,
    effective_line: []const u8,
) anyerror!Node {
    const line_no = idx.* + 1;
    // Use the const-substituted line so loop conditions take the same path
    // as if conditions; the source line is only used for its indentation.
    const t = trim(effective_line);
    if (prefix_len == 0) {
        return fail(ctx, line_no, "malformed loop (expected 'while <cond> {' or 'for <cond> {')", error.BadLoopLine);
    }
    if (!std.mem.endsWith(u8, t, "{")) {
        return fail(ctx, line_no, "loop line must end with '{'", error.BadLoopLine);
    }
    const cond_text = trim(t[prefix_len .. t.len - 1]);
    const indent = leadingWhitespace(lines[idx.*]);
    const cond_exp = expandCondition(allocator, cond_text, indent, ctx) catch |err| {
        if (err == error.BadTernary) return fail(ctx, line_no, "ternary boundary: condition must be an expression and arms must be expressions", err);
        return fail(ctx, line_no, "invalid loop condition (float/unmappable form is a boundary)", err);
    };

    idx.* += 1;
    ctx.loop_depth += 1;
    const body_nodes = try parseBlock(allocator, lines, idx, ctx, true);
    ctx.loop_depth -= 1;
    if (idx.* >= lines.len) {
        return fail(ctx, lines.len, "unclosed loop block (missing '}')", error.UnclosedBlock);
    }
    const close = trim(lines[idx.*]);
    if (!std.mem.eql(u8, close, "}")) {
        return fail(ctx, idx.* + 1, "expected '}' to close loop block", error.BadLoopClose);
    }
    idx.* += 1;

    return .{ .loop_node = .{
        .cond = cond_exp.reg,
        .cond_prelude = cond_exp.prelude,
        .indent = indent,
        .body_nodes = body_nodes,
    } };
}

// ---- Segment 42: trait contracts ----------------------------------------

fn isTraitKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "trait")) return false;
    return t.len == 5 or t[5] == ' ' or t[5] == '\t';
}

fn isImplKeywordAt(t: []const u8) bool {
    if (!std.mem.startsWith(u8, t, "impl")) return false;
    return t.len == 4 or t[4] == ' ' or t[4] == '\t';
}

/// Whole-word keyword outside declaration position (quote/comment aware).
fn containsWordToken(s: []const u8, word: []const u8) bool {
    var i: usize = 0;
    var in_string = false;
    while (i < s.len) {
        const c = s[i];
        if (c == '"' and (i == 0 or s[i - 1] != '\\')) {
            in_string = !in_string;
            i += 1;
            continue;
        }
        if (!in_string and c == '/' and i + 1 < s.len and s[i + 1] == '/') break;
        if (!in_string and i + word.len <= s.len and std.mem.eql(u8, s[i .. i + word.len], word)) {
            const before_ok = i == 0 or
                !(std.ascii.isAlphanumeric(s[i - 1]) or s[i - 1] == '_' or s[i - 1] == '@');
            const after_ok = i + word.len == s.len or
                !(std.ascii.isAlphanumeric(s[i + word.len]) or s[i + word.len] == '_');
            if (before_ok and after_ok) return true;
        }
        i += 1;
    }
    return false;
}

fn traitErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.TraitMalformed => "malformed trait declaration (expected `trait NAME { ... }` with one signature per line)",
        error.TraitDuplicate => "trait declared more than once with the same name",
        error.TraitSigMalformed => "malformed trait signature (expected `fn NAME(self[, p: type, ...]) -> RET`)",
        error.TraitSigSelfTyped => "trait signature receiver must be bare `self`; its type is the impl target",
        error.TraitSigDuplicate => "duplicate method name inside a trait declaration",
        error.TraitNotDecl => "trait is only allowed as a declaration at line start (SA2-DESIGN.md §137)",
        error.TraitUndeclared => "impl names a trait that was never declared",
        error.ImplMissingMethod => "impl is missing one or more trait methods (names printed in the diagnostic)",
        error.ImplSignatureMismatch => "impl method parameter/return shape differs from the trait (names printed in the diagnostic)",
        else => "trait contract boundary (SA2-DESIGN.md §137-141)",
    };
}

fn implErrorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.ImplMalformed => "malformed impl (expected `impl TRAIT for TYPE`)",
        error.ImplTypeUndeclared => "impl names a type not declared as a struct or enum",
        error.ImplDuplicate => "duplicate impl: the same type already implements this trait",
        error.ImplNotStatement => "impl is only allowed as a declaration at line start (SA2-DESIGN.md §138)",
        else => "impl boundary (SA2-DESIGN.md §137-141)",
    };
}

/// Parse one signature line inside a trait block:
/// `fn NAME(self[, p: type, ...]) -> RET` (no trailing `:` — that is an
/// implementation header, which would be picked up by the file-wide function
/// prescan). The receiver must be bare `self`; only the non-self parameter
/// types and the return token are remembered for comparison.
fn parseTraitSignature(allocator: std.mem.Allocator, line_in: []const u8) !TraitSig {
    var line = trim(line_in);
    if (std.mem.indexOf(u8, line, "//")) |c| line = trim(line[0..c]);
    if (!std.mem.startsWith(u8, line, "fn ")) return error.TraitSigMalformed;
    const rest = line[3..];
    const open = std.mem.indexOfScalar(u8, rest, '(') orelse return error.TraitSigMalformed;
    const name = trim(rest[0..open]);
    if (!isIdentifier(name)) return error.TraitSigMalformed;
    const close = std.mem.lastIndexOfScalar(u8, rest, ')') orelse return error.TraitSigMalformed;
    if (close < open) return error.TraitSigMalformed;
    const params = rest[open + 1 .. close];
    const tail = trim(rest[close + 1 ..]);
    const arrow = std.mem.indexOf(u8, tail, "->") orelse return error.TraitSigMalformed;
    const ret = trim(tail[arrow + 2 ..]);
    if (ret.len == 0) return error.TraitSigMalformed;
    for (ret) |c| if (std.ascii.isWhitespace(c) or c == ',') return error.TraitSigMalformed;
    const first_comma = std.mem.indexOfScalar(u8, params, ',');
    const self_param = trim(params[0 .. first_comma orelse params.len]);
    if (!std.mem.eql(u8, self_param, "self")) return error.TraitSigSelfTyped;
    const tail_params = if (first_comma) |c| params[c + 1 ..] else "";
    if (tail_params.len != 0) {
        var it = std.mem.splitScalar(u8, tail_params, ',');
        while (it.next()) |part| {
            const p = trim(part);
            if (p.len == 0 or std.mem.indexOfScalar(u8, p, ':') == null)
                return error.TraitSigMalformed;
        }
    }
    return .{
        .name = name,
        .param_types = try paramTypesFromList(allocator, tail_params),
        .ret = ret,
        .line_no = 0,
    };
}

/// Consume `trait NAME { ... }`. The declaration block emits nothing; each
/// signature is registered on a file-wide trait table. `idx` finishes on the
/// closing `}` line; the caller advances past it.
fn parseTraitDecl(
    allocator: std.mem.Allocator,
    lines: []const []const u8,
    idx: *usize,
    ctx: *Ctx,
) !void {
    const t = trim(lines[idx.*]);
    var p = skipStructSpace(t, 5); // past the `trait` keyword
    const name_end = structWordEnd(t, p);
    if (name_end == p) return error.TraitMalformed;
    const name = t[p..name_end];
    if (!isIdentifier(name)) return error.TraitMalformed;
    p = skipStructSpace(t, name_end);
    if (p >= t.len or t[p] != '{') return error.TraitMalformed;

    var methods = std.array_list.Managed(TraitSig).init(allocator);
    var li = idx.* + 1;
    while (li < lines.len) {
        const lt = trim(lines[li]);
        if (lt.len == 0 or std.mem.startsWith(u8, lt, "//")) {
            li += 1;
            continue;
        }
        if (lt[0] == '}') break;
        var sig = try parseTraitSignature(allocator, lines[li]);
        sig.line_no = li + 1;
        for (methods.items) |m| {
            if (std.mem.eql(u8, m.name, sig.name)) return error.TraitSigDuplicate;
        }
        try methods.append(sig);
        li += 1;
    }
    if (li >= lines.len) return error.TraitMalformed;
    for (ctx.trait_decls.items) |d| {
        if (std.mem.eql(u8, d.name, name)) return error.TraitDuplicate;
    }
    try ctx.trait_decls.append(allocator, .{
        .name = name,
        .methods = try methods.toOwnedSlice(),
        .line_no = idx.* + 1,
    });
    idx.* = li;
}

/// Consume `impl TRAIT for TYPE`. The line emits nothing; it is checked later
/// in a whole-file pass so a contract may appear before the type it names.
fn parseImplDecl(
    allocator: std.mem.Allocator,
    line_in: []const u8,
    line_no: usize,
    ctx: *Ctx,
) !void {
    var line = trim(line_in);
    if (std.mem.indexOf(u8, line, "//")) |c| line = trim(line[0..c]);
    var it = std.mem.tokenizeAny(u8, line, " \t");
    _ = it.next() orelse return error.ImplMalformed; // `impl`
    const trait_name = it.next() orelse return error.ImplMalformed;
    const kw = it.next() orelse return error.ImplMalformed;
    if (!std.mem.eql(u8, kw, "for")) return error.ImplMalformed;
    const type_name = it.next() orelse return error.ImplMalformed;
    if (it.next() != null) return error.ImplMalformed;
    if (!isIdentifier(trait_name) or !isIdentifier(type_name)) return error.ImplMalformed;
    try ctx.impl_decls.append(allocator, .{
        .trait_name = trait_name,
        .type_name = type_name,
        .line_no = line_no,
    });
}

/// Register every hand-written top-level `sa_*` function signature. The
/// `sa_<Type>_<method>` prefix is interpreted against the set of declared
/// type names only during the final check (Vec's `sa_vec_*` helpers are not
/// declarations of a type called `vec`, so they are never associated).
fn prescanSaFuncs(allocator: std.mem.Allocator, ctx: *Ctx, lines: []const []const u8) !void {
    for (lines) |line| {
        const h = parseFuncHeader(line) orelse continue;
        if (!std.mem.startsWith(u8, h.name, "sa_")) continue;
        const open = std.mem.indexOfScalar(u8, h.body, '(') orelse continue;
        const close = std.mem.indexOfScalarPos(u8, h.body, open + 1, ')') orelse continue;
        const types = paramTypesFromList(allocator, h.body[open + 1 .. close]) catch continue;
        const tail = h.body[close + 1 ..];
        const arrow = std.mem.indexOf(u8, tail, "->") orelse continue;
        var p = arrow + 2;
        while (p < tail.len and (tail[p] == ' ' or tail[p] == '\t')) p += 1;
        const end = std.mem.indexOfScalarPos(u8, tail, p, ':') orelse tail.len;
        const ret = trim(tail[p..end]);
        if (ret.len == 0) continue;
        try ctx.sa_funcs.append(allocator, .{ .name = h.name, .param_types = types, .ret = ret });
    }
}

fn findTrait(ctx: *const Ctx, name: []const u8) ?*const TraitDecl {
    for (ctx.trait_decls.items) |*d| {
        if (std.mem.eql(u8, d.name, name)) return d;
    }
    return null;
}

fn hasDeclaredType(ctx: *const Ctx, name: []const u8) bool {
    for (ctx.all_type_names.items) |n| {
        if (std.mem.eql(u8, n, name)) return true;
    }
    return false;
}

const MethodShape = struct {
    param_types: []const []const u8,
    ret: []const u8,
};

/// Find a method of `type_name` named `method_name`. Two sources, both of
/// which the segment-41 lowering treats as ordinary top-level functions:
/// struct-block method definitions, and hand-written `sa_<Type>_<method>`
/// functions. The first parameter (`self`) is skipped on both sides so a
/// trait signature never has to spell the implementing type.
fn findMethodShape(allocator: std.mem.Allocator, ctx: *const Ctx, type_name: []const u8, method_name: []const u8) !?MethodShape {
    for (ctx.method_defs.items) |d| {
        if (std.mem.eql(u8, d.struct_name, type_name) and
            std.mem.eql(u8, d.method_name, method_name))
        {
            return .{
                .param_types = try paramTypesFromList(allocator, d.params_tail),
                .ret = d.ret,
            };
        }
    }
    const lowered = try std.fmt.allocPrint(allocator, "sa_{s}_{s}", .{ type_name, method_name });
    for (ctx.sa_funcs.items) |f| {
        if (std.mem.eql(u8, f.name, lowered)) {
            if (f.param_types.len == 0) return null; // a method must take a receiver
            return .{ .param_types = f.param_types[1..], .ret = f.ret };
        }
    }
    return null;
}

/// The whole-file contract check. All impls are verified after parsing so a
/// trait/impl may appear before or after the type/methods it names, and so a
/// contract can never influence a single emitted byte.
fn checkTraitImpls(allocator: std.mem.Allocator, ctx: *Ctx) !void {
    for (ctx.impl_decls.items) |*impl| {
        if (impl.checked) continue;
        const trait = findTrait(ctx, impl.trait_name) orelse
            return failNamed(ctx, impl.line_no, traitErrorMessage(error.TraitUndeclared), impl.trait_name, error.TraitUndeclared);
        if (!hasDeclaredType(ctx, impl.type_name))
            return failNamed(ctx, impl.line_no, implErrorMessage(error.ImplTypeUndeclared), impl.type_name, error.ImplTypeUndeclared);
        for (ctx.impl_decls.items) |*prev| {
            if (prev == impl) break;
            if (std.mem.eql(u8, prev.trait_name, impl.trait_name) and
                std.mem.eql(u8, prev.type_name, impl.type_name))
                return failNamed(ctx, impl.line_no, implErrorMessage(error.ImplDuplicate), impl.type_name, error.ImplDuplicate);
        }

        var missing = std.array_list.Managed([]const u8).init(allocator);
        var mismatched = std.array_list.Managed([]const u8).init(allocator);
        for (trait.methods) |sig| {
            const shape = try findMethodShape(allocator, ctx, impl.type_name, sig.name);
            if (shape == null) {
                try missing.append(sig.name);
            } else if (!sameTypes(shape.?.param_types, sig.param_types) or
                !std.mem.eql(u8, shape.?.ret, sig.ret))
            {
                try mismatched.append(sig.name);
            }
        }
        if (missing.items.len != 0) {
            const names = try std.mem.join(allocator, ", ", missing.items);
            return failNamed(ctx, impl.line_no, traitErrorMessage(error.ImplMissingMethod), names, error.ImplMissingMethod);
        }
        if (mismatched.items.len != 0) {
            const names = try std.mem.join(allocator, ", ", mismatched.items);
            return failNamed(ctx, impl.line_no, traitErrorMessage(error.ImplSignatureMismatch), names, error.ImplSignatureMismatch);
        }
        impl.checked = true;
    }
}

/// Parse statements until a closing `}` (or EOF at top level).
/// A line starting with `}` is returned to the caller without consuming it.
fn parseBlock(
    allocator: std.mem.Allocator,
    lines: []const []const u8,
    idx: *usize,
    ctx: *Ctx,
    in_block: bool,
) ![]Node {
    var nodes = std.array_list.Managed(Node).init(allocator);
    // Segment 21: file scope is the first scope; every nested block gets its
    // own const table, popped on every exit path (including error returns).
    // The pre-scan records names declared later in this block so a
    // use-before-declaration can be rejected instead of silently passing.
    try ctx.const_scopes.append(allocator, .{});
    defer {
        _ = ctx.const_scopes.pop();
    }
    // Segment 24: same block scoping for struct declarations. A struct
    // declared in a block is visible there and in nested blocks only.
    try ctx.struct_scopes.append(allocator, .{});
    defer {
        _ = ctx.struct_scopes.pop();
    }
    // Segment 25: literal bindings follow the same block scoping.
    try ctx.string_scopes.append(allocator, .{});
    defer {
        _ = ctx.string_scopes.pop();
    }
    // Segment 27: Vec declarations and constructed values follow the same
    // block scoping, popped on every exit path including errors.
    try ctx.vec_scopes.append(allocator, .{});
    defer {
        _ = ctx.vec_scopes.pop();
    }
    // Segment 33: same block scoping for buffer declarations/bindings.
    try ctx.buf_scopes.append(allocator, .{});
    defer {
        _ = ctx.buf_scopes.pop();
    }
    // Segment 36: provable fnptr / vtable bindings follow the same block
    // scoping; scope index 0 is reset at every function header.
    try ctx.fnptr_scopes.append(allocator, .{});
    defer {
        _ = ctx.fnptr_scopes.pop();
    }
    // Segment 38: enum declarations follow the same block scoping.
    try ctx.enum_scopes.append(allocator, .{});
    defer {
        _ = ctx.enum_scopes.pop();
    }
    try prescanFutureConsts(allocator, ctx, lines, idx.*);

    // Segment 30: pending entry-label insertion for a top-level function
    // body. Only the top-level `parseBlock` call ever sets/reads this flag
    // (function headers are recognised only when `in_block` is false).
    var need_entry_label = false;

    while (idx.* < lines.len) {
        const line_no = idx.* + 1;
        const line = lines[idx.*];
        var t = trim(line);

        // End of the current block; caller decides what the closer means.
        if (std.mem.startsWith(u8, t, "}")) return nodes.toOwnedSlice();

        // Segment 30: a function header was the previous line. Skip leading
        // blanks/comments; an explicit `L_*` label satisfies the body start,
        // otherwise emit a bare `L_ENTRY:` before the first real body line.
        // The emitted bytes are exactly what an author-written `L_ENTRY:`
        // line produces, so no other expansion rule is touched.
        if (need_entry_label) {
            if (isEntryLabelLine(t)) {
                need_entry_label = false;
            } else if (!isEntryLabelSkippable(t)) {
                try nodes.append(.{ .generated = "L_ENTRY:" });
                need_entry_label = false;
            }
        }

        // Segment 32: embedded SA escape hatch. A standalone `@sa:` line at
        // statement position consumes every following strictly-deeper-indented
        // line as verbatim SA text. The block is emitted through `.sa_block`
        // (no phase-2 tracking, no parsing); a `@sa:` written anywhere else is
        // a loud boundary. Content lines are never fed back through parseBlock,
        // so a `@sa:` token inside a block is just ordinary SA text — nesting
        // is excluded by construction (SA2-DESIGN.md §97).
        if (std.mem.eql(u8, t, "@sa:")) {
            const header_indent = leadingWhitespace(line);
            var sa_consumed: usize = 0;
            const content = (try collectSaBlock(allocator, lines, idx.* + 1, header_indent, &sa_consumed)) orelse
                return fail(ctx, line_no, "empty @sa: block: no deeper-indented SA line follows the header (SA2-DESIGN.md §97)", error.EmptySaBlock);
            try nodes.append(.{ .sa_block = .{ .content = content, .line = line_no } });
            idx.* += 1 + sa_consumed; // header + verbatim content lines
            continue;
        }
        if (containsSaToken(t)) {
            return fail(ctx, line_no, "@sa: is only allowed as a standalone statement-line block header (SA2-DESIGN.md §97)", error.SaBlockNotStatement);
        }

        // Segment 20: consume a declaration-position `let` marker. The marker
        // is erased and the exact "remove `let`" bytes go through the existing
        // assignment/RHS path, so output is byte-identical to the bare form.
        // Any other use of the `let` keyword is a loud boundary (§53).
        var effective_line = line;
        if (isLetKeywordAt(t)) {
            effective_line = deLetLine(allocator, line) catch |err| {
                return fail(ctx, line_no, letErrorMessage(err), err);
            };
        } else if (containsLetToken(t)) {
            return fail(ctx, line_no, "let is only allowed as a declaration at line start (SA2-DESIGN.md §53)", error.LetNotDecl);
        }

        // Segment 29: a top-level function header starts a fresh
        // function-local receiver scope. `: string` parameter annotations are
        // erased to `: ptr` here, so the emitted SA is byte-identical to the
        // hand-written signature, and the names become provable receivers in
        // that function only.
        if (!in_block and isFunctionHeader(trim(effective_line))) {
            if (ctx.string_scopes.items.len > 0)
                ctx.string_scopes.items[0].bindings.clearRetainingCapacity();
            if (try rewriteStringParams(allocator, effective_line, ctx)) |rewritten|
                effective_line = rewritten;
            // Segment 36: fresh fnptr/vtable scope per function; erase
            // `: fnptr` to `: ptr` and bind those parameters as provable.
            if (ctx.fnptr_scopes.items.len > 0) {
                ctx.fnptr_scopes.items[0].fnptr.clearRetainingCapacity();
                ctx.fnptr_scopes.items[0].vtable.clearRetainingCapacity();
            }
            if (try rewriteFnptrParams(allocator, effective_line, ctx)) |rewritten|
                effective_line = rewritten;
            // Segment 40: `-> Result(<ty>):` installs the built-in enum and is
            // erased to the hand-written SA return type `-> ptr:`.
            const ann_name = if (resultAnnotation(effective_line)) |ra| ra.text else "Result";
            const result_line = applyResultAnnotation(allocator, ctx, effective_line) catch |err|
                return failNamed(ctx, line_no, resultErrorMessage(err), ann_name, err);
            if (result_line) |rewritten| effective_line = rewritten;
            // Segment 31: a header written without `@` gets the prefix back,
            // emitting byte-for-byte what the author-written `@` form emits.
            // Explicit `@` / `@export` headers are left untouched.
            if (!std.mem.startsWith(u8, trim(effective_line), "@")) {
                effective_line = try std.fmt.allocPrint(allocator, "{s}@{s}", .{
                    leadingWhitespace(effective_line), trim(effective_line),
                });
            }
            t = trim(effective_line);
            // Segment 30: the next real body line decides whether an entry
            // label must be supplied.
            need_entry_label = true;
        }

        // Segment 21: consume a declaration-position const. The line emits
        // nothing; the literal is registered for whole-word substitution at
        // use sites, which happens before any expression parsing below.
        const t_eff = trim(effective_line);
        if (isConstKeywordAt(t_eff)) {
            const parts = constDeclParts(effective_line) catch |err| {
                return fail(ctx, line_no, constErrorMessage(err), err);
            };
            const literal = resolveConstRhs(allocator, ctx, parts.name, parts.rhs) catch |err| {
                return fail(ctx, line_no, constErrorMessage(err), err);
            };
            if (isConstInCurrentScope(ctx, parts.name)) {
                return fail(ctx, line_no, constErrorMessage(error.ConstRedefinition), error.ConstRedefinition);
            }
            const scope = &ctx.const_scopes.items[ctx.const_scopes.items.len - 1];
            try scope.entries.append(allocator, .{ .name = parts.name, .literal = literal });
            idx.* += 1;
            continue;
        } else if (containsConstToken(t_eff)) {
            return fail(ctx, line_no, "const is only allowed as a declaration at line start (SA2-DESIGN.md §57)", error.ConstNotDecl);
        }

        // Segment 24: a `struct NAME { ... }` declaration emits nothing. It
        // registers field names and their 8-byte slot offsets for literals.
        if (isStructKeywordAt(t_eff)) {
            const methods_start = ctx.method_defs.items.len;
            parseStructDecl(allocator, lines, idx, ctx) catch |err| {
                if (isOwnStructMethodError(err))
                    return fail(ctx, line_no, structMethodErrorMessage(err), err);
                return fail(ctx, line_no, structErrorMessage(err), err);
            };
            const methods_end = ctx.method_defs.items.len;
            // Segment 41: each method lowers to an ordinary top-level function
            // emitted at the struct's position, byte-identical to the
            // hand-written oracle. Captured end so a struct declared inside a
            // method body cannot be emitted twice.
            var mi = methods_start;
            while (mi < methods_end) : (mi += 1) {
                if (ctx.method_defs.items[mi].emitted) continue;
                ctx.method_defs.items[mi].emitted = true;
                emitStructMethod(allocator, &nodes, &ctx.method_defs.items[mi], ctx) catch |err| {
                    if (isOwnStructMethodError(err))
                        return fail(ctx, line_no, structMethodErrorMessage(err), err);
                    if (isOwnStructError(err))
                        return fail(ctx, line_no, structErrorMessage(err), err);
                    return fail(ctx, line_no, "struct method body boundary", err);
                };
            }
            idx.* += 1; // parseStructDecl stops on the declaration/closing line
            continue;
        } else if (containsStructToken(t_eff)) {
            return fail(ctx, line_no, structErrorMessage(error.StructNotDecl), error.StructNotDecl);
        }

        // Segment 38: `enum NAME { ... }` is a zero-byte declaration that
        // registers the variant table and a synthetic record for dot reads.
        if (isEnumKeywordAt(t_eff)) {
            parseEnumDecl(allocator, lines, idx, ctx) catch |err| {
                if (err == error.ResultReserved)
                    return failNamed(ctx, line_no, enumErrorMessage(err), "Result", err);
                return fail(ctx, line_no, enumErrorMessage(err), err);
            };
            idx.* += 1;
            continue;
        } else if (containsEnumToken(t_eff)) {
            return fail(ctx, line_no, enumErrorMessage(error.EnumNotDecl), error.EnumNotDecl);
        }

        // Segment 42: trait contracts are pure declarations. Neither form
        // emits a byte; impls are checked once after the whole file parses.
        if (isTraitKeywordAt(t_eff)) {
            parseTraitDecl(allocator, lines, idx, ctx) catch |err| {
                return fail(ctx, line_no, traitErrorMessage(err), err);
            };
            idx.* += 1; // parseTraitDecl stops on the closing `}` line
            continue;
        } else if (containsWordToken(t_eff, "trait")) {
            return fail(ctx, line_no, traitErrorMessage(error.TraitNotDecl), error.TraitNotDecl);
        }
        if (isImplKeywordAt(t_eff)) {
            parseImplDecl(allocator, effective_line, line_no, ctx) catch |err| {
                return fail(ctx, line_no, implErrorMessage(err), err);
            };
            idx.* += 1;
            continue;
        } else if (containsWordToken(t_eff, "impl")) {
            return fail(ctx, line_no, implErrorMessage(error.ImplNotStatement), error.ImplNotStatement);
        }

        // Segment 27: `vec NAME ELEM` is a zero-byte declaration-position
        // entry. It runs after struct declarations so a struct name is a legal
        // element type, and before const substitution / literal rewrites.
        const t_vec_decl = trim(effective_line);
        if (isVecKeywordAt(t_vec_decl)) {
            const decl = parseVecDecl(allocator, effective_line, ctx) catch |err| {
                return fail(ctx, line_no, vecErrorMessage(err), err);
            };
            const scope = &ctx.vec_scopes.items[ctx.vec_scopes.items.len - 1];
            for (scope.decls.items) |old| {
                if (std.mem.eql(u8, old.name, decl.name))
                    return fail(ctx, line_no, vecErrorMessage(error.VecRedefinition), error.VecRedefinition);
            }
            try scope.decls.append(allocator, decl);
            idx.* += 1;
            continue;
        } else if (containsVecToken(t_vec_decl)) {
            return fail(ctx, line_no, vecErrorMessage(error.VecNotDecl), error.VecNotDecl);
        }

        // Segment 33: `buf NAME TYPE LEN [raw]` declares and binds a
        // fixed-length buffer. The declaration emits the allocation (plus
        // explicit zero stores unless `raw`) and emits no table bytes.
        const t_buf_decl = trim(effective_line);
        if (isBufKeywordAt(t_buf_decl)) {
            const decl = parseBufDecl(effective_line, ctx) catch |err| {
                return fail(ctx, line_no, bufErrorMessage(err), err);
            };
            const scope = &ctx.buf_scopes.items[ctx.buf_scopes.items.len - 1];
            for (scope.bindings.items) |old| {
                if (std.mem.eql(u8, old.name, decl.binding.name))
                    return fail(ctx, line_no, bufErrorMessage(error.BufRedefinition), error.BufRedefinition);
            }
            try scope.bindings.append(allocator, decl.binding);
            var snippet = std.array_list.Managed(u8).init(allocator);
            try lowerBufDecl(allocator, &snippet, leadingWhitespace(effective_line), decl);
            var bit = std.mem.splitScalar(u8, snippet.items, '\n');
            while (bit.next()) |gl| {
                if (gl.len == 0) continue;
                try nodes.append(.{ .generated = gl });
            }
            idx.* += 1;
            continue;
        } else if (containsBufToken(t_buf_decl)) {
            return fail(ctx, line_no, bufErrorMessage(error.BufNotDecl), error.BufNotDecl);
        }

        if (hasAnyConst(ctx) and !std.mem.startsWith(u8, t_eff, "@const")) {
            effective_line = substituteConsts(allocator, ctx, effective_line) catch |err| {
                return fail(ctx, line_no, constErrorMessage(err), err);
            };
            t = trim(effective_line);
        }

        // N2(a): inside `-> Result(<ty>):` a `return` must carry a bare
        // payload of type <ty>. `return Ok(...)` / `return Err(...)` /
        // `return Result.Ok(...)` / `return Result.Err(...)` / returning a
        // Result record are loud named rejections, not silent passthrough to
        // a confusing `sa check`. `@sa:` verbatim content never reaches here.
        if (ctx.result_payload_ty.len != 0) {
            const tr_ret = trim(effective_line);
            if (isReturnLine(tr_ret)) {
                if (returnRejectsResultShape(ctx, tr_ret)) |nm|
                    return failNamed(ctx, line_no, resultErrorMessage(error.ResultReturnNotPayload), nm, error.ResultReturnNotPayload);
            }
        }

        // Segment 40: bare `Ok(v)` / `Err(e)` are variant constructions on the
        // built-in Result; their payload is checked against the annotation
        // before the ordinary enum-construction path lowers them.
        if (try rewriteBareResultCtor(allocator, effective_line, ctx)) |rewritten| {
            effective_line = rewritten;
            t = trim(effective_line);
        }
        {
            const t_res = trim(effective_line);
            if (assignmentLiteralRhs(t_res)) |asn_res| {
                checkResultPayload(allocator, asn_res.rhs, ctx) catch |err| {
                    const nm = if (parseEnumConstruction(asn_res.rhs)) |c| c.variant_name else "Result";
                    return failNamed(ctx, line_no, resultErrorMessage(err), nm, err);
                };
            }
        }

        // Segment 24: a struct literal is only legal as a plain assignment
        // RHS — the only context that can descend to allocation + stores.
        // Everything else (condition, call argument, ternary arm, mixed
        // expression, ...) is a loud boundary. This runs before the if/loop
        // recognisers so `if P { ... }` is rejected as a literal context,
        // not mis-parsed as a malformed structured block.
        const t_struct = trim(effective_line);
        if (assignmentLiteralRhs(t_struct)) |asn| {
            if (parseStructLiteralHead(asn.rhs) != null) {
                var snippet = std.array_list.Managed(u8).init(allocator);
                lowerStructLiteral(allocator, &snippet, asn.rhs, leadingWhitespace(effective_line), asn.name, ctx) catch |err| {
                    if (isOwnStructError(err))
                        return fail(ctx, line_no, structErrorMessage(err), err);
                    if (err == error.BadTernary)
                        return fail(ctx, line_no, "ternary boundary: arms must be expressions and condition must be an expression", err);
                    return fail(ctx, line_no, "expression error (float/unknown form is a boundary)", err);
                };
                var sit = std.mem.splitScalar(u8, snippet.items, '\n');
                while (sit.next()) |gl| {
                    if (gl.len == 0) continue;
                    try nodes.append(.{ .generated = gl });
                }
                // Segment 28: bind the constructed name to its declared type
                // in this block, so `p.x` can find the field table. Nested
                // literal temporaries are never registered here.
                const head = parseStructLiteralHead(asn.rhs).?;
                const scope = &ctx.struct_scopes.items[ctx.struct_scopes.items.len - 1];
                try scope.values.append(allocator, .{ .name = asn.name, .type_name = head.type_name });
                idx.* += 1;
                continue;
            }
        }
        if (hasBadStructLiteral(t_struct, ctx)) {
            return fail(ctx, line_no, structErrorMessage(error.StructLiteralBadContext), error.StructLiteralBadContext);
        }

        // Segment 38: `x = NAME.Variant(v, ...)` is the only construction
        // surface. It lowers to the hand-written tag + payload store chain
        // and binds `x` as an enum record value for dot reads. Every other
        // occurrence of a declared enum name followed by `.` is loud.
        const t_enum = trim(effective_line);
        if (assignmentLiteralRhs(t_enum)) |asn| {
            if (parseEnumConstruction(asn.rhs)) |ctor0| {
                // Vec/struct/string sugar keeps its own `base.member(...)` surface.
                if (isEnumCtorSurface(ctx, ctor0)) {
                    const ctor = ctor0;
                    var snippet = std.array_list.Managed(u8).init(allocator);
                    lowerEnumConstruction(allocator, &snippet, asn.rhs,
                        leadingWhitespace(effective_line), asn.name, ctx) catch |err| {
                        if (isOwnEnumError(err)) {
                            const nm = switch (err) {
                                error.EnumVariantUnknown, error.EnumPayloadArity,
                                error.EnumPayloadTypeMismatch => ctor.variant_name,
                                else => ctor.enum_name,
                            };
                            return failNamed(ctx, line_no, enumErrorMessage(err), nm, err);
                        }
                        if (err == error.BadTernary)
                            return fail(ctx, line_no, "ternary boundary: arms must be expressions and condition must be an expression", err);
                        return fail(ctx, line_no, "enum payload expression boundary (float/unknown form)", err);
                    };
                    var eit = std.mem.splitScalar(u8, snippet.items, '\n');
                    while (eit.next()) |gl| {
                        if (gl.len == 0) continue;
                        try nodes.append(.{ .generated = gl });
                    }
                    const scope = &ctx.struct_scopes.items[ctx.struct_scopes.items.len - 1];
                    try scope.values.append(allocator, .{ .name = asn.name, .type_name = ctor.enum_name });
                    idx.* += 1;
                    continue;
                }
            }
        }
        if (hasBadEnumConstructionSurface(t_enum, ctx)) {
            const nm = if (parseEnumConstruction(t_enum)) |c| c.enum_name else t_enum;
            return failNamed(ctx, line_no, enumErrorMessage(error.EnumConstructionBadContext), nm, error.EnumConstructionBadContext);
        }

        // Segment 40: postfix `?` on a binding provably built as a Result.
        // It lowers through the segment-39 match path, byte-identically to
        // the corresponding hand-written match.
        const t_question = trim(effective_line);
        if (assignmentLiteralRhs(t_question)) |asn_q| {
            const rhs_q = stripVecTrailingComment(asn_q.rhs);
            if (rhs_q.len != 0 and rhs_q[rhs_q.len - 1] == '?') {
                const subject_q = trim(rhs_q[0 .. rhs_q.len - 1]);
                if (ctx.result_payload_ty.len == 0)
                    return failNamed(ctx, line_no, resultErrorMessage(error.QuestionOutsideResultFn), asn_q.name, error.QuestionOutsideResultFn);
                if (!isIdentifier(subject_q))
                    return fail(ctx, line_no, resultErrorMessage(error.QuestionMalformed), error.QuestionMalformed);
                if (!isResultBinding(ctx, subject_q))
                    return failNamed(ctx, line_no, resultErrorMessage(error.QuestionSubjectNotResult), subject_q, error.QuestionSubjectNotResult);
                lowerQuestion(allocator, &nodes, asn_q.name, subject_q,
                    leadingWhitespace(effective_line), ctx) catch |err| {
                    return failNamed(ctx, line_no, resultErrorMessage(err), subject_q, err);
                };
                idx.* += 1;
                continue;
            }
        }

        // Segment 41: a struct method call on a provably-bound struct value.
        // This runs before the Vec path so a struct receiver is never reported
        // as an undeclared Vec. A known Vec / string receiver is left to its
        // own path; an unknown receiver naming a real struct method is loud.
        const t_smethod = trim(effective_line);
        var sm_call: ?VecCall = null;
        var sm_lhs: ?[]const u8 = null;
        if (assignmentLiteralRhs(t_smethod)) |asn| {
            if (parseVecCall(allocator, asn.rhs)) |c| {
                sm_call = c;
                sm_lhs = asn.name;
            }
        }
        if (sm_call == null) {
            if (parseVecCall(allocator, t_smethod)) |c| {
                sm_call = c;
                sm_lhs = null;
            }
        }
        if (sm_call) |c| {
            if (lookupStructValue(ctx, c.recv) != null) {
                var snippet = std.array_list.Managed(u8).init(allocator);
                lowerStructMethodCall(allocator, &snippet, c, sm_lhs,
                    leadingWhitespace(effective_line), ctx) catch |err| {
                    if (isOwnStructMethodError(err))
                        return failNamed(ctx, line_no, structMethodErrorMessage(err), c.method, err);
                    return fail(ctx, line_no, "struct method call boundary", err);
                };
                var smit = std.mem.splitScalar(u8, snippet.items, '\n');
                while (smit.next()) |gl| {
                    if (gl.len == 0) continue;
                    try nodes.append(.{ .raw = gl });
                }
                idx.* += 1;
                continue;
            }
            if (lookupVecValue(ctx, c.recv) == null and lookupString(ctx, c.recv) == null and
                structMethodNameExists(ctx, c.method))
            {
                return failNamed(ctx, line_no,
                    structMethodErrorMessage(error.StructMethodReceiverNotDeclared),
                    c.recv, error.StructMethodReceiverNotDeclared);
            }
        }
        if (hasBadStructMethodSurface(effective_line, ctx)) {
            return fail(ctx, line_no,
                structMethodErrorMessage(error.StructMethodBadContext),
                error.StructMethodBadContext);
        }

        // Segment 27: a whole-RHS Vec method call (or a bare `v.set(...)`)
        // is the only method surface. Both descend to existing protocol lines;
        // every other occurrence is a loud boundary. This runs before the
        // string scan so `v.len()` / `v.ptr()` are not read as string fields.
        const t_vec = trim(effective_line);
        var vec_call: ?VecCall = null;
        var vec_lhs: ?[]const u8 = null;
        if (assignmentLiteralRhs(t_vec)) |asn| {
            if (parseVecCall(allocator, asn.rhs)) |c| {
                vec_call = c;
                vec_lhs = asn.name;
            }
        }
        if (vec_call == null) {
            if (parseVecCall(allocator, t_vec)) |c| {
                vec_call = c;
                vec_lhs = null;
            }
        }
        if (vec_call) |c| {
            var snippet = std.array_list.Managed(u8).init(allocator);
            const vec_indent = leadingWhitespace(effective_line);
            const tracked = lowerVecCall(allocator, &snippet, c, vec_lhs, vec_indent, ctx) catch |err| {
                if (isOwnVecError(err))
                    return fail(ctx, line_no, vecErrorMessage(err), err);
                return fail(ctx, line_no, "Vec sugar boundary", err);
            };
            var vit = std.mem.splitScalar(u8, snippet.items, '\n');
            while (vit.next()) |gl| {
                if (gl.len == 0) continue;
                try nodes.append(if (tracked) .{ .raw = gl } else .{ .generated = gl });
            }
            idx.* += 1;
            continue;
        }
        if (hasBadVecSurface(t_vec)) {
            return fail(ctx, line_no, vecErrorMessage(error.VecMethodBadContext), error.VecMethodBadContext);
        }

        // Segment 33: `a[i] = expr` (bare statement) and `x = a[i]` (whole
        // assignment RHS) are the only released index surfaces. Both descend
        // to the hand-written off / addr / load-or-store chain. Any other
        // `IDENT[` surface is a loud boundary below, never raw pass-through.
        const t_index = trim(effective_line);
        const index_ok = !std.mem.startsWith(u8, t_index, "//") and
            !std.mem.startsWith(u8, t_index, "@import");
        if (index_ok) {
          if (plainAssignEq(t_index)) |eq| {
            const lhs = trim(t_index[0..eq]);
            if (std.mem.indexOfScalar(u8, lhs, '[') != null) {
                const acc = parseBufIndex(lhs) orelse
                    return fail(ctx, line_no, bufErrorMessage(error.BufIndexMalformed), error.BufIndexMalformed);
                const binding = requireBufBinding(ctx, acc.name) catch |err| {
                    return fail(ctx, line_no, bufErrorMessage(err), err);
                };
                var snippet = std.array_list.Managed(u8).init(allocator);
                lowerBufWrite(allocator, &snippet, leadingWhitespace(effective_line), binding, acc,
                    trim(t_index[eq + 1 ..]), ctx) catch |err| {
                    if (isOwnBufError(err)) return fail(ctx, line_no, bufErrorMessage(err), err);
                    return fail(ctx, line_no, "buffer index expression boundary (float/unknown form)", err);
                };
                var iit = std.mem.splitScalar(u8, snippet.items, '\n');
                while (iit.next()) |gl| {
                    if (gl.len == 0) continue;
                    try nodes.append(.{ .generated = gl });
                }
                idx.* += 1;
                continue;
            }
          }
        }
        if (assignmentLiteralRhs(t_index)) |asn| {
            if (parseBufIndex(asn.rhs)) |acc| {
                const binding = requireBufBinding(ctx, acc.name) catch |err| {
                    return fail(ctx, line_no, bufErrorMessage(err), err);
                };
                var snippet = std.array_list.Managed(u8).init(allocator);
                lowerBufRead(allocator, &snippet, leadingWhitespace(effective_line), binding, acc, asn.name, ctx) catch |err| {
                    if (isOwnBufError(err)) return fail(ctx, line_no, bufErrorMessage(err), err);
                    return fail(ctx, line_no, "buffer index boundary", err);
                };
                var iit = std.mem.splitScalar(u8, snippet.items, '\n');
                while (iit.next()) |gl| {
                    if (gl.len == 0) continue;
                    try nodes.append(.{ .generated = gl });
                }
                idx.* += 1;
                continue;
            }
            if (std.mem.indexOfScalar(u8, asn.rhs, '[')) |open| {
                if (isIdentifier(trim(asn.rhs[0..open])))
                    return fail(ctx, line_no, bufErrorMessage(error.BufIndexMalformed), error.BufIndexMalformed);
            }
        }
        if (hasBadBufSurface(effective_line)) {
            return fail(ctx, line_no, bufErrorMessage(error.BufIndexBadContext), error.BufIndexBadContext);
        }

        // Segment 28: field write `p.x = expr`. The dotted LHS is detected
        // before the generic assignment path so it can never pass through as
        // raw SA. Reuse the standard expression layer for the RHS.
        const t_field = trim(effective_line);
        // Comment prose may contain `p.x = ...` or `1..5 = 15`; it is not
        // code and must never become a field write boundary.
        const field_write_ok = !std.mem.startsWith(u8, t_field, "//") and
            !std.mem.startsWith(u8, t_field, "@import");
        if (field_write_ok) {
          if (plainAssignEq(t_field)) |eq| {
            const lhs = trim(t_field[0..eq]);
            if (std.mem.indexOfScalar(u8, lhs, '.') != null) {
                const acc = structFieldAccessParts(lhs) orelse
                    return fail(ctx, line_no, structErrorMessage(error.StructFieldBadContext), error.StructFieldBadContext);
                // Segment 29: a string receiver is a value, not a struct; no
                // field write is defined for it, known or unknown.
                if (lookupString(ctx, acc.recv) != null)
                    return fail(ctx, line_no, stringErrorMessage(error.StringFieldUnknown), error.StringFieldUnknown);
                if (acc.chain)
                    return fail(ctx, line_no, structErrorMessage(error.StructFieldChainUnsupported), error.StructFieldChainUnsupported);
                var snippet = std.array_list.Managed(u8).init(allocator);
                lowerStructFieldWrite(allocator, &snippet, acc.recv, acc.field,
                    trim(t_field[eq + 1 ..]), leadingWhitespace(effective_line), ctx) catch |err| {
                    if (isOwnStructError(err))
                        return fail(ctx, line_no, structErrorMessage(err), err);
                    if (err == error.BadTernary)
                        return fail(ctx, line_no, "ternary boundary: arms must be expressions and condition must be an expression", err);
                    return fail(ctx, line_no, "expression error (float/unknown form is a boundary)", err);
                };
                var fit = std.mem.splitScalar(u8, snippet.items, '\n');
                while (fit.next()) |gl| {
                    if (gl.len == 0) continue;
                    try nodes.append(.{ .generated = gl });
                }
                idx.* += 1;
                continue;
            }
          }
        }

        // Segment 28: field read as a whole assignment RHS. A `.len` / `.ptr`
        // access on a name that is not a struct binding is left to the string
        // path (so its established diagnostic is unchanged); every other
        // non-struct receiver is a loud boundary here.
        if (assignmentLiteralRhs(t_field)) |asn| {
            if (structFieldAccessParts(asn.rhs)) |acc| {
                const is_struct = lookupStructValue(ctx, acc.recv) != null;
                if (!is_struct and lookupString(ctx, acc.recv) != null and
                    !std.mem.eql(u8, acc.field, "len") and
                    !std.mem.eql(u8, acc.field, "ptr"))
                {
                    // Segment 29: a provable string has exactly two fields.
                    return fail(ctx, line_no, stringErrorMessage(error.StringFieldUnknown), error.StringFieldUnknown);
                }
                if (!is_struct and
                    (std.mem.eql(u8, acc.field, "len") or std.mem.eql(u8, acc.field, "ptr")) and
                    !acc.chain)
                {
                    // Defer to segment 25/29 (string receiver, including its
                    // unbound-receiver negative case).
                } else {
                    if (acc.chain)
                        return fail(ctx, line_no, structErrorMessage(error.StructFieldChainUnsupported), error.StructFieldChainUnsupported);
                    var snippet = std.array_list.Managed(u8).init(allocator);
                    lowerStructFieldRead(allocator, &snippet, acc.recv, acc.field,
                        asn.name, leadingWhitespace(effective_line), ctx) catch |err| {
                        if (isOwnStructError(err))
                            return fail(ctx, line_no, structErrorMessage(err), err);
                        return fail(ctx, line_no, "struct field boundary", err);
                    };
                    var fit = std.mem.splitScalar(u8, snippet.items, '\n');
                    while (fit.next()) |gl| {
                        if (gl.len == 0) continue;
                        try nodes.append(.{ .generated = gl });
                    }
                    idx.* += 1;
                    continue;
                }
            }
        }

        // Segment 25: a bare string literal or a whole-RHS `.len` / `.ptr`
        // access is the only string sugar surface. Both descend to existing
        // SA lines; every other occurrence is a loud boundary. This runs
        // before if/loop/store recognition so bad contexts cannot be
        // mis-parsed as structured blocks or raw SA.
        const t_string = trim(effective_line);
        if (assignmentLiteralRhs(t_string)) |asn| {
            if (parseStringLiteral(asn.rhs) != null or stringAccessParts(asn.rhs) != null) {
                var snippet = std.array_list.Managed(u8).init(allocator);
                const string_indent = leadingWhitespace(effective_line);
                if (parseStringLiteral(asn.rhs) != null) {
                    lowerStringConstruction(allocator, &snippet, asn.rhs, string_indent, asn.name, ctx) catch |err| {
                        if (isOwnStringError(err))
                            return fail(ctx, line_no, stringErrorMessage(err), err);
                        return fail(ctx, line_no, "string sugar boundary (float/unknown form)", err);
                    };
                } else {
                    lowerStringAccess(allocator, &snippet, stringAccessParts(asn.rhs).?, string_indent, asn.name, ctx) catch |err| {
                        if (isOwnStringError(err))
                            return fail(ctx, line_no, stringErrorMessage(err), err);
                        return fail(ctx, line_no, "string sugar boundary (float/unknown form)", err);
                    };
                }
                var sit = std.mem.splitScalar(u8, snippet.items, '\n');
                while (sit.next()) |gl| {
                    if (gl.len == 0) continue;
                    try nodes.append(.{ .generated = gl });
                }
                idx.* += 1;
                continue;
            }
            // Segment 29: a whole-RHS copy of a provable receiver keeps the
            // LHS provable. The line itself is ordinary SA and stays raw, so
            // phase-2 decl/auto-! handling is exactly the hand-written one.
            if (isIdentifier(asn.rhs) and lookupString(ctx, asn.rhs) != null) {
                try nodes.append(.{ .raw = effective_line });
                try registerStringBinding(ctx, allocator, asn.name);
                idx.* += 1;
                continue;
            }
        }
        if (hasBadStringSurface(t_string)) {
            return fail(ctx, line_no, stringErrorMessage(error.StringLiteralBadContext), error.StringLiteralBadContext);
        }

        // Segment 28: any field access left over in a condition, a call
        // argument, a mixed expression or a compound assignment is a loud
        // boundary — never a silent raw-SA pass-through.
        if (hasBadStructFieldSurface(effective_line)) {
            return fail(ctx, line_no, structErrorMessage(error.StructFieldBadContext), error.StructFieldBadContext);
        }

        if (loopKeywordPrefix(t)) |prefix_len| {
            try nodes.append(try parseLoop(allocator, lines, idx, ctx, prefix_len, effective_line));
            continue;
        }

        if (std.mem.eql(u8, t, "break") or std.mem.eql(u8, t, "continue") or
            std.mem.startsWith(u8, t, "break ") or std.mem.startsWith(u8, t, "continue "))
        {
            const is_break = std.mem.startsWith(u8, t, "break");
            if (!std.mem.eql(u8, t, if (is_break) "break" else "continue")) {
                return fail(ctx, line_no, "malformed break/continue (bare statement only)", error.BadBreakContinue);
            }
            if (ctx.loop_depth == 0) {
                return fail(ctx, line_no, "break/continue outside loop", error.StrayBreakContinue);
            }
            const indent = leadingWhitespace(line);
            try nodes.append(if (is_break) .{ .break_node = indent } else .{ .continue_node = indent });
            idx.* += 1;
            continue;
        }

        if (std.mem.startsWith(u8, t, "else")) {
            return fail(ctx, line_no, "stray 'else' (no matching if)", error.StrayElse);
        }
        if (std.mem.startsWith(u8, t, "if") and !std.mem.startsWith(u8, t, "if ")) {
            return fail(ctx, line_no, "malformed 'if' (expected 'if <cond> {')", error.BadIfLine);
        }
        if (in_block and line.len > 0 and line[0] != ' ' and line[0] != '\t' and
            std.mem.endsWith(u8, t, ":"))
        {
            return fail(ctx, line_no, "bare label inside block is not allowed", error.BareLabelInBlock);
        }

        // Segment 39: `match <enum-binding> { ... }` lowers to a tag-comparison
        // if/else chain. A `match ` statement line always goes through this
        // path so a malformed match is loud, never raw-SA pass-through.
        if (std.mem.startsWith(u8, t, "match ")) {
            try nodes.appendSlice(try parseMatch(allocator, lines, idx, ctx));
            continue;
        }

        if (std.mem.startsWith(u8, t, "if ")) {
            if (!std.mem.endsWith(u8, t, "{")) {
                return fail(ctx, line_no, "'if' line must end with '{'", error.BadIfLine);
            }
            const cond_text = trim(t[3 .. t.len - 1]);
            const indent = leadingWhitespace(line);
            const cond_exp = expandCondition(allocator, cond_text, indent, ctx) catch |err| {
                if (err == error.BadTernary) return fail(ctx, line_no, "ternary boundary: condition must be an expression and arms must be expressions", err);
                return fail(ctx, line_no, "invalid if condition (float/unmappable form is a boundary)", err);
            };

            idx.* += 1;
            const then_nodes = try parseBlock(allocator, lines, idx, ctx, true);
            if (idx.* >= lines.len) {
                return fail(ctx, lines.len, "unclosed if block (missing '}')", error.UnclosedBlock);
            }

            const close = trim(lines[idx.*]);
            var else_nodes: ?[]Node = null;
            if (std.mem.startsWith(u8, close, "} else")) {
                if (!std.mem.eql(u8, close, "} else {")) {
                    return fail(ctx, idx.* + 1, "expected exactly '} else {'", error.BadElse);
                }
                idx.* += 1;
                else_nodes = try parseBlock(allocator, lines, idx, ctx, true);
                if (idx.* >= lines.len) {
                    return fail(ctx, lines.len, "unclosed else block (missing '}')", error.UnclosedBlock);
                }
                const close2 = trim(lines[idx.*]);
                if (!std.mem.eql(u8, close2, "}")) {
                    return fail(ctx, idx.* + 1, "expected '}' to close else block", error.BadElse);
                }
            } else if (!std.mem.eql(u8, close, "}")) {
                return fail(ctx, idx.* + 1, "expected '}' or '} else {' after then block", error.BadElse);
            }

            idx.* += 1; // consume the closing '}'
            try nodes.append(.{
                .if_node = .{
                    .cond = cond_exp.reg,
                    .cond_prelude = cond_exp.prelude,
                    .indent = indent,
                    .then_nodes = then_nodes,
                    .else_nodes = else_nodes,
                },
            });
            continue;
        }

        // Segment 31: function-call sugar. `r = take(sl)` descends to the exact
        // hand-written `r = call @take(sl)` line (emitted `.raw`, so phase-2
        // decl/auto-! tracking is identical). A bare `take(sl)` is legal only
        // for a source-declared void/unit function. Builtin instruction forms
        // and explicit `call @` lines are not sugar sites. Undeclared targets,
        // non-void bare calls and variable-name collisions are loud boundaries.
        if (callSurface(effective_line)) |surf| {
            const out_line = lowerCall(allocator, effective_line, surf, ctx) catch |err| {
                return failNamed(ctx, line_no, callErrorMessage(err), surf.call.name, err);
            };
            try nodes.append(.{ .raw = out_line });
            idx.* += 1;
            continue;
        }

        // Segment 36: register plain declaration-position bindings that make
        // a later call provably indirect. Runs after call-sugar recognition so
        // `f = g` is still an ordinary assignment line when emitted.
        try registerFnptrBinding(allocator, ctx, effective_line);

        // Segment 19: `store` is a memory_addr statement, not an assignment.
        // Recognise the empirical shapes and keep the line verbatim; a
        // malformed `store` is a loud boundary, never a silent pass-through.
        if (std.mem.startsWith(u8, t, "store ")) {
            if (parseMemTail(t, "store", 6, true)) |_| {
                try nodes.append(.{ .raw = effective_line });
            } else {
                return fail(ctx, line_no, "memory_addr boundary: malformed store (expected `store <base>+<off>, <val> as <ty>`)", error.BadMemoryForm);
            }
            idx.* += 1;
            continue;
        }

        // Phase 3: lower an infix expression on an assignment RHS (including
        // `+=` / `-=` / `*=`) into plain SA lines. Non-expression lines are
        // still passed through verbatim.
        const expanded = expandAssignment(allocator, effective_line, ctx) catch |err| {
            if (err == error.BadTernary) return fail(ctx, line_no, "ternary boundary: arms must be expressions and condition must be an expression", err);
            if (err == error.BadMemoryForm) return fail(ctx, line_no, "memory_addr boundary: form not in the empirical shape list (SA2-DESIGN.md §50-52)", err);
            return fail(ctx, line_no, "expression error (float/unknown form is a boundary)", err);
        };
        if (expanded) |snippet| {
            var sit = std.mem.splitScalar(u8, snippet, '\n');
            while (sit.next()) |gl| {
                if (gl.len == 0) continue;
                try nodes.append(.{ .generated = gl });
            }
        } else {
            try nodes.append(.{ .raw = effective_line });
        }
        idx.* += 1;
    }

    if (in_block) {
        return fail(ctx, lines.len, "unclosed block (missing '}')", error.UnclosedBlock);
    }
    // Segment 30: a header with no body lines still gets the entry label
    // (the "empty body" boundary — pure insertion, never a new error).
    if (need_entry_label) {
        try nodes.append(.{ .generated = "L_ENTRY:" });
    }
    return nodes.toOwnedSlice();
}

fn endsWithTerminator(buf: []const u8) bool {
    var it = std.mem.splitScalar(u8, buf, '\n');
    var last: []const u8 = "";
    while (it.next()) |line| {
        const t = trim(line);
        if (t.len == 0 or std.mem.startsWith(u8, t, "//")) continue;
        last = t;
    }
    if (last.len == 0) return false;
    const end = std.mem.indexOfAny(u8, last, " \t(") orelse last.len;
    const tok = last[0..end];
    return std.mem.eql(u8, tok, "return") or
        std.mem.eql(u8, tok, "jmp") or
        std.mem.eql(u8, tok, "br") or
        std.mem.eql(u8, tok, "br_null") or
        std.mem.eql(u8, tok, "panic");
}

fn appendLine(out: *std.array_list.Managed(u8), allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
    const s = try std.fmt.allocPrint(allocator, fmt, args);
    try out.appendSlice(s);
    try out.append('\n');
}

fn emitNodes(
    out: *std.array_list.Managed(u8),
    allocator: std.mem.Allocator,
    nodes: []const Node,
    counter: *usize,
    loop_stack: *std.array_list.Managed(usize),
    state: *EmitState,
    ctx: *Ctx,
) !void {
    for (nodes) |node| {
        switch (node) {
            .generated => |line| {
                // Phase-4 guardrail: a ternary result (`name = __sa2_t_N`)
                // assigned to a release-eligible (owned) register conflicts
                // with scope-exit auto-! — the slot value is not the owned
                // value and SA reports RegisterRedefinition/leak. Register a
                // boundary, never fabricate ownership semantics.
                const t = trim(line);
                if (std.mem.indexOf(u8, t, " = __sa2_t_")) |eq| {
                    const name = trim(t[0..eq]);
                    if (isIdentifier(name)) {
                        for (state.scopes.items) |scope| {
                            if (inNames(scope.eligible.items, name)) {
                                return fail(ctx, 0, "ternary slot/auto-! interference: result assigned to a release-eligible register", error.TernarySlotAutoBangConflict);
                            }
                        }
                    }
                }
                // Phase-3 instruction lines: emitted verbatim, never tracked
                // for phase-2 auto-! (they are implementation-detail temps).
                try out.appendSlice(line);
                try out.append('\n');
            },
            .sa_block => |sa_blk| {
                const content = sa_blk.content;
                // Segment 32: verbatim embedded SA — no scope tracking, no
                // generated-name guardrails, no rewriting of any kind.
                // N3: `@sa:` auto-! suspension. Content is verbatim; phase-2
                // scope tracking does NOT enter it. Names bound inside `@sa:`
                // are NOT scope-tracked (no `name =`, no scope-exit auto-`!`,
                // no `transfer`, no `return`). Re-binding a name that is
                // currently scope-tracked OUTSIDE the block, inside raw SA,
                // silently shadows it and cannot be kept auto-`!`-consistent
                // -> loud named `SaBlockNameNotTracked`. No semantic change:
                // emitted bytes unchanged; only fired for outer names that are
                // release-eligible (auto-`!`); not fired when the outer name
                // is `!`-consumed, or the inner name is released inside.
                if (saBlockShadowsTrackedName(state, content))
                    return fail(ctx, sa_blk.line, saBlockNameNotTrackedMessage(), error.SaBlockNameNotTracked);
                try out.appendSlice(content);
            },
            .raw => |line| {
                const t = trim(line);
                const indent = leadingWhitespace(line);

                // The document AST is flat across function bodies. A local
                // spelling, including an explicitly moved name, is not an
                // ownership identity in the next function. Labels and the
                // document-wide generated-label counter are unaffected.
                if (state.scopes.items.len == 1 and startsOwnershipBody(t)) {
                    state.scopes.items[0] = .{};
                    state.consumed = .empty;
                }

                // A `name = ...` assignment declares `name` in the innermost
                // active scope (first assignment wins; reassignments do not
                // create a second declaration).
                const dst = declName(t);
                if (dst) |name| {
                    const cur = &state.scopes.items[state.scopes.items.len - 1];
                    // SA registers are function-local: writing an outer
                    // binding in an arm does not make it arm-owned.
                    const declared = for (state.scopes.items) |scope| {
                        if (inNames(scope.decls.items, name)) break true;
                    } else false;
                    if (!declared) {
                        try cur.decls.append(allocator, name);
                        const eq = std.mem.indexOfScalar(u8, t, '=').?;
                        const rhs = trim(t[eq + 1 ..]);
                        if (scopeExitEligible(ctx, rhs)) {
                            try cur.eligible.append(allocator, name);
                        }
                    }
                }
                // Manual `!x` consumes x on this path.
                if (t.len > 1 and t[0] == '!') try consumeName(allocator, state, trim(t[1..]));
                // SA ownership moves: `transfer c, v`, bare `^x`.
                if (transferMoveOperand(t)) |name| try consumeName(allocator, state, name);
                try consumeCallMoves(allocator, state, t, dst);

                // `return` (and `ret`) is an exit from every active scope.
                if (isReturnLine(t)) {
                    if (returnOperandIdent(t)) |name| try consumeName(allocator, state, name);
                    try emitScopeExits(out, allocator, state, state.scopes.items.len - 1, 0, indent);
                }
                try out.appendSlice(line);
                try out.append('\n');
            },
            .if_node => |ifn| {
                const n = counter.*;
                counter.* += 1;
                const consumed_before = state.consumed;

                // ---- then arm ----
                state.consumed = try cloneNames(allocator, consumed_before.items);
                try state.scopes.append(allocator, .{});
                var then_buf = std.array_list.Managed(u8).init(allocator);
                try emitNodes(&then_buf, allocator, ifn.then_nodes, counter, loop_stack, state, ctx);
                const then_term = endsWithTerminator(then_buf.items);
                if (!then_term) {
                    const top = state.scopes.items.len - 1;
                    try emitScopeExits(&then_buf, allocator, state, top, top, ifn.indent);
                    try appendLine(&then_buf, allocator, "{s}jmp L_SA2_end_{d}", .{ ifn.indent, n });
                }
                const then_scope = state.scopes.pop().?;
                try dropScopeNames(allocator, state, &then_scope);
                const then_consumed = state.consumed;

                // Condition instructions run once, before the branch.
                try out.appendSlice(ifn.cond_prelude);

                // ---- else arm / merge ----
                if (ifn.else_nodes) |else_nodes| {
                    state.consumed = try cloneNames(allocator, consumed_before.items);
                    try state.scopes.append(allocator, .{});
                    var else_buf = std.array_list.Managed(u8).init(allocator);
                    try emitNodes(&else_buf, allocator, else_nodes, counter, loop_stack, state, ctx);
                    const else_term = endsWithTerminator(else_buf.items);
                    if (!else_term) {
                        const top = state.scopes.items.len - 1;
                        try emitScopeExits(&else_buf, allocator, state, top, top, ifn.indent);
                        try appendLine(&else_buf, allocator, "{s}jmp L_SA2_end_{d}", .{ ifn.indent, n });
                    }
                    const else_scope = state.scopes.pop().?;
                    try dropScopeNames(allocator, state, &else_scope);
                    const else_consumed = state.consumed;

                    if (then_term and else_term) {
                        state.consumed = consumed_before;
                    } else if (then_term) {
                        state.consumed = else_consumed;
                    } else if (else_term) {
                        state.consumed = then_consumed;
                    } else {
                        state.consumed = try intersectNames(allocator, then_consumed.items, else_consumed.items);
                    }

                    try appendLine(out, allocator, "{s}br {s} -> L_SA2_then_{d}, L_SA2_else_{d}", .{ ifn.indent, ifn.cond, n, n });
                    try appendLine(out, allocator, "L_SA2_then_{d}:", .{n});
                    try out.appendSlice(then_buf.items);
                    try appendLine(out, allocator, "L_SA2_else_{d}:", .{n});
                    try out.appendSlice(else_buf.items);
                    if (!then_term or !else_term) try appendLine(out, allocator, "L_SA2_end_{d}:", .{n});
                } else {
                    // No else arm: the false path reaches the join unchanged.
                    if (then_term) {
                        state.consumed = consumed_before;
                    } else {
                        state.consumed = try intersectNames(allocator, then_consumed.items, consumed_before.items);
                    }
                    try appendLine(out, allocator, "{s}br {s} -> L_SA2_then_{d}, L_SA2_end_{d}", .{ ifn.indent, ifn.cond, n, n });
                    try appendLine(out, allocator, "L_SA2_then_{d}:", .{n});
                    try out.appendSlice(then_buf.items);
                    try appendLine(out, allocator, "L_SA2_end_{d}:", .{n});
                }
            },
            .loop_node => |lp| {
                const n = counter.*;
                counter.* += 1;
                const consumed_before = state.consumed;

                state.consumed = try cloneNames(allocator, consumed_before.items);
                try state.scopes.append(allocator, .{ .is_loop_body = true });
                var body_buf = std.array_list.Managed(u8).init(allocator);
                try loop_stack.append(n);
                try emitNodes(&body_buf, allocator, lp.body_nodes, counter, loop_stack, state, ctx);
                _ = loop_stack.pop();
                const body_term = endsWithTerminator(body_buf.items);
                if (!body_term) {
                    const top = state.scopes.items.len - 1;
                    try emitScopeExits(&body_buf, allocator, state, top, top, lp.indent);
                    try appendLine(&body_buf, allocator, "{s}jmp L_SA2_loop_{d}_cond", .{ lp.indent, n });
                }
                const loop_scope = state.scopes.pop().?;
                try dropScopeNames(allocator, state, &loop_scope);
                // The loop may run zero times, so nothing from the body is
                // definitely consumed at the loop exit.
                state.consumed = consumed_before;

                try appendLine(out, allocator, "L_SA2_loop_{d}_cond:", .{n});
                // Condition instructions are re-evaluated at the loop head on
                // every iteration (the temps are redefined there each time).
                try out.appendSlice(lp.cond_prelude);
                try appendLine(out, allocator, "{s}br {s} -> L_SA2_loop_{d}_body, L_SA2_loop_{d}_end", .{ lp.indent, lp.cond, n, n });
                try appendLine(out, allocator, "L_SA2_loop_{d}_body:", .{n});
                try out.appendSlice(body_buf.items);
                try appendLine(out, allocator, "L_SA2_loop_{d}_end:", .{n});
            },
            .break_node => |indent| {
                // break exits all scopes down to and including the innermost
                // loop body; outer loop bodies are not exited.
                var target: usize = 0;
                var si = state.scopes.items.len;
                while (si > 0) {
                    si -= 1;
                    if (state.scopes.items[si].is_loop_body) {
                        target = si;
                        break;
                    }
                }
                try emitScopeExits(out, allocator, state, state.scopes.items.len - 1, target, indent);
                const n = loop_stack.items[loop_stack.items.len - 1];
                try appendLine(out, allocator, "{s}jmp L_SA2_loop_{d}_end", .{ indent, n });
            },
            .continue_node => |indent| {
                var target: usize = 0;
                var si = state.scopes.items.len;
                while (si > 0) {
                    si -= 1;
                    if (state.scopes.items[si].is_loop_body) {
                        target = si;
                        break;
                    }
                }
                try emitScopeExits(out, allocator, state, state.scopes.items.len - 1, target, indent);
                const n = loop_stack.items[loop_stack.items.len - 1];
                try appendLine(out, allocator, "{s}jmp L_SA2_loop_{d}_cond", .{ indent, n });
            },
        }
    }
}

// ---- public, reusable API (formal toolchain component) --------------------

/// Bumped whenever expansion output for any input can change. The import-time
/// cache key includes this string, so an expander upgrade can never reuse SA
/// text produced by an older expander.
pub const expander_version = "sa2-expand-v25";

/// Filled on failure with the 1-based .sa2 source line and a static reason.
/// `msg` is owned by this module (a string literal), valid for the process.
/// `name()` is the offending callee/import name copied into this value, so a
/// diagnostic stays valid after the expansion arena is released.
pub const Diag = struct {
    line_no: usize = 0,
    msg: []const u8 = "",
    name_buf: [128]u8 = undefined,
    name_len: usize = 0,

    pub fn name(self: *const Diag) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn setName(self: *Diag, s: []const u8) void {
        const n = @min(s.len, self.name_buf.len);
        @memcpy(self.name_buf[0..n], s[0..n]);
        self.name_len = n;
    }
};

pub const Expansion = struct {
    text: []u8,
    structured_blocks: usize,
};

/// Interface signatures already resolved and read by the caller. Keeping the
/// file I/O outside `expandSource*` preserves the pure text-expansion core.
pub const ImportSources = struct {
    sai: []const []const u8 = &.{},
};

/// Expand .sa2 source text into SA source text. Shared by the CLI and by the
/// import hook; no file I/O, no globals, no environment access. On failure
/// `diag` (when supplied) carries the line and reason for a loud caller-side
/// message, and the expander's specific error is returned unchanged.
pub fn expandSource(allocator: std.mem.Allocator, source: []const u8, diag: ?*Diag) !Expansion {
    return expandSourceWithImports(allocator, source, diag, .{});
}

/// Same as `expandSource`, with the caller-supplied `.sai` interface contents
/// used to resolve imported-function call sugar (segment 36).
pub fn expandSourceWithImports(
    allocator: std.mem.Allocator,
    source: []const u8,
    diag: ?*Diag,
    imports: ImportSources,
) !Expansion {
    if (diag) |d| d.* = .{};
    if (std.mem.indexOf(u8, source, "L_SA2_") != null or
        std.mem.indexOf(u8, source, "__sa2_") != null)
    {
        if (diag) |d| d.* = .{ .msg = "reserved prefix 'L_SA2_' or '__sa2_' found in input" };
        return error.ReservedPrefix;
    }

    // The standalone CLI used one process-wide arena, so the historical
    // expansion helpers never free their temp-name strings. The compiler
    // caller uses a leak-checked allocator; run the whole expansion in a
    // private arena and hand back only a caller-owned copy of the output.
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var lines_list = std.array_list.Managed([]const u8).init(a);
    var split = std.mem.splitScalar(u8, source, '\n');
    while (split.next()) |raw| {
        const line = if (raw.len > 0 and raw[raw.len - 1] == '\r') raw[0 .. raw.len - 1] else raw;
        try lines_list.append(line);
    }

    const origins = try @import("density.zig").compact(a, &lines_list, diag, parseFuncHeader);
    errdefer if (origins) |map| {
        if (diag) |d| {
            if (d.line_no > 0 and d.line_no <= map.len) d.line_no = map[d.line_no - 1];
        }
    };
    if (std.mem.indexOfScalar(u8, source, ';') != null) try @import("density.zig").semicolons(a, lines_list.items, diag);
    try @import("density.zig").tails(a, lines_list.items, diag, parseFuncHeader);

    var ctx = Ctx{};
    // Segment 36: scope 0 of the fnptr table is the function-body scope.
    try ctx.fnptr_scopes.append(a, .{});
    // Segment 36: imported signatures, read by the caller from `.sai` files.
    try registerSaiSources(a, &ctx, imports.sai);
    // Segment 31: file-wide function/variable table, built before the parse
    // so a call may resolve to a function declared later in the source.
    try prescanFunctionsAndVars(a, &ctx, lines_list.items);
    // Segment 38: a construction may only name an enum provable at that site.
    try prescanEnumNames(a, &ctx, lines_list.items);
    // Segment 42: hand-written `sa_*` top-level signatures, matched against
    // declared type names during the final contract check.
    try prescanSaFuncs(a, &ctx, lines_list.items);
    var idx: usize = 0;
    const nodes = parseBlock(a, lines_list.items, &idx, &ctx, false) catch |err| {
        if (diag) |d| {
            d.* = .{ .line_no = ctx.line_no, .msg = ctx.msg };
            d.setName(ctx.msg_name);
        }
        return err;
    };
    // Segment 42: check every trait/impl after the whole source is parsed.
    // This is a pure check — it emits nothing and cannot alter `nodes`.
    checkTraitImpls(a, &ctx) catch |err| {
        if (diag) |d| {
            d.* = .{ .line_no = ctx.line_no, .msg = ctx.msg };
            d.setName(ctx.msg_name);
        }
        return err;
    };
    if (idx != lines_list.items.len) {
        if (diag) |d| d.* = .{ .line_no = idx + 1, .msg = "trailing content after top-level block" };
        return error.TrailingContent;
    }

    var out = std.array_list.Managed(u8).init(a);
    var counter: usize = 0;
    var loop_stack = std.array_list.Managed(usize).init(a);
    var state = EmitState{};
    try state.scopes.append(a, .{}); // function body = scope 0
    emitNodes(&out, a, nodes, &counter, &loop_stack, &state, &ctx) catch |err| {
        if (diag) |d| {
            d.* = .{ .line_no = ctx.line_no, .msg = ctx.msg };
            d.setName(ctx.msg_name);
        }
        return err;
    };
    return .{ .text = try allocator.dupe(u8, out.items), .structured_blocks = counter };
}

// ---- Segment 36: caller-side `.sai` import resolution -------------------
//
// `expandSource*` stays pure; the CLI (and the import hook) resolve `@import`
// paths here and hand the interface contents in. Only `.sai` interfaces are
// relevant to call sugar — `.sa`/`.sal` imports are ordinary source text and
// remain the flattener's business.

fn parseSaiImportPath(t_in: []const u8) ?[]const u8 {
    const t = trim(t_in);
    if (!std.mem.startsWith(u8, t, "@import") or t.len == "@import".len) return null;
    const rest = std.mem.trimStart(u8, t["@import".len..], " \t");
    if (rest.len < 2 or rest[0] != '"') return null;
    const end = std.mem.indexOfScalarPos(u8, rest, 1, '"') orelse return null;
    const path = rest[1..end];
    if (!std.mem.endsWith(u8, path, ".sai")) return null;
    return path;
}

fn fileExists(path: []const u8) bool {
    std.Io.Dir.cwd().access(Shim.get(), path, .{}) catch return false;
    return true;
}

fn resolveSaiPath(allocator: std.mem.Allocator, from_path: []const u8, import_path: []const u8) !?[]const u8 {
    // First the source-relative chain, then a cwd-relative `../` ascent:
    // relative dirname ascent stops at ".", but a `.sa2` in experiments/sa2
    // imports `sa_std/...` from the repository root, an ancestor of cwd.
    var base = std.fs.path.dirname(from_path) orelse ".";
    var depth: usize = 0;
    while (true) : (depth += 1) {
        const candidate = try std.fs.path.join(allocator, &.{ base, import_path });
        if (fileExists(candidate)) return candidate;
        const parent = std.fs.path.dirname(base) orelse break;
        if (std.mem.eql(u8, parent, base)) break;
        base = parent;
        if (depth >= 12) break;
    }
    var prefix = std.array_list.Managed(u8).init(allocator);
    var up: usize = 0;
    while (up <= 12) : (up += 1) {
        const candidate = try std.fs.path.join(allocator, &.{ prefix.items, import_path });
        if (fileExists(candidate)) return candidate;
        try prefix.appendSlice("../");
    }
    return null;
}

/// Resolve and read every `.sai` reachable from `source_path`, following
/// forwarder imports inside interfaces. Missing files are ignored here: the
/// flattener owns import diagnostics, and the expander must not invent one.
pub fn collectSaiSources(
    allocator: std.mem.Allocator,
    source_path: []const u8,
    source: []const u8,
) ![]const []const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    var visited = std.array_list.Managed([]const u8).init(allocator);
    var queue = std.array_list.Managed([]const u8).init(allocator);

    var src_it = std.mem.splitScalar(u8, source, '\n');
    while (src_it.next()) |line| {
        if (parseSaiImportPath(line)) |p| {
            if (try resolveSaiPath(allocator, source_path, p)) |full| try queue.append(full);
        }
    }

    var head: usize = 0;
    while (head < queue.items.len) : (head += 1) {
        const path = queue.items[head];
        var seen = false;
        for (visited.items) |v| if (std.mem.eql(u8, v, path)) {
            seen = true;
            break;
        };
        if (seen) continue;
        try visited.append(path);
        const content = readFile(allocator, path) catch continue;
        try out.append(content);
        var it = std.mem.splitScalar(u8, content, '\n');
        while (it.next()) |line| {
            if (parseSaiImportPath(line)) |p| {
                if (try resolveSaiPath(allocator, path, p)) |full| try queue.append(full);
            }
        }
    }
    return try out.toOwnedSlice();
}

pub fn main(init: std.process.Init) void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var args_it = std.process.Args.Iterator.init(init.minimal.args);
    defer args_it.deinit();
    var argv = std.array_list.Managed([:0]u8).init(allocator);
    while (args_it.next()) |arg| {
        argv.append(allocator.dupeSentinel(u8, arg, 0) catch oom()) catch oom();
    }
    if (argv.items.len != 3) {
        std.debug.print("usage: sa2expand <input.sa2> <output.sa>\n", .{});
        std.process.exit(2);
    }
    const input = argv.items[1];
    const output = argv.items[2];

    const source = readFile(allocator, input) catch |err| {
        std.debug.print("error: read {s}: {s}\n", .{ input, @errorName(err) });
        std.process.exit(1);
    };

    const sai_sources = collectSaiSources(allocator, input, source) catch |err| {
        std.debug.print("error: resolve imports for {s}: {s}\n", .{ input, @errorName(err) });
        std.process.exit(1);
    };
    var diag = Diag{};
    const expansion = expandSourceWithImports(allocator, source, &diag, .{ .sai = sai_sources }) catch |err| {
        if (diag.msg.len != 0) {
            if (diag.name().len != 0) {
                std.debug.print("error: line {d}: {s}: name '{s}' ({s})\n", .{ diag.line_no, diag.msg, diag.name(), @errorName(err) });
            } else {
                std.debug.print("error: line {d}: {s} ({s})\n", .{ diag.line_no, diag.msg, @errorName(err) });
            }
        } else {
            std.debug.print("error: {s}: {s}\n", .{ input, @errorName(err) });
        }
        std.process.exit(1);
    };

    writeFile(output, expansion.text) catch |err| {
        std.debug.print("error: write {s}: {s}\n", .{ output, @errorName(err) });
        std.process.exit(1);
    };
    std.debug.print("expanded {s} -> {s}: {d} structured block(s)\n", .{ input, output, expansion.structured_blocks });
}

// ---- inline smoke tests: zig test src/sa2/expand.zig ----

fn expandForTest(allocator: std.mem.Allocator, source: []const u8) ![]const u8 {
    return (try expandSource(allocator, source, null)).text;
}

test "if/else with returning arms omits join label" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    cond = 1
        \\    if cond {
        \\        return 11
        \\    } else {
        \\        return 22
        \\    }
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "br cond -> L_SA2_then_0, L_SA2_else_0") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_then_0:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_else_0:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_end_0:") == null);
}

test "no-else always emits join label" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    if cond {
        \\        store slot+0, 9 as i64
        \\    }
        \\L_AFTER:
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "br cond -> L_SA2_then_0, L_SA2_end_0") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    jmp L_SA2_end_0") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_end_0:") != null);
}

test "nested if gets distinct labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    if c1 {
        \\        if c2 {
        \\            return 1
        \\        } else {
        \\            return 2
        \\        }
        \\    }
        \\    return 3
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_then_0:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_then_1:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_end_1:") == null);
}

test "expression condition is rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lines_list = std.array_list.Managed([]const u8).init(a);
    const src = "L_ENTRY:\n    if slt x, 6 {\n        return 1\n    }\n";
    var split = std.mem.splitScalar(u8, src, '\n');
    while (split.next()) |line| try lines_list.append(line);
    var ctx = Ctx{};
    var idx: usize = 0;
    try std.testing.expectError(error.BadCondition, parseBlock(a, lines_list.items, &idx, &ctx, false));
}

test "while expands to cond/body/end labels with back-edge" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    while more {
        \\        more = sle i, 5
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_loop_0_cond:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    br more -> L_SA2_loop_0_body, L_SA2_loop_0_end") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_loop_0_body:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    jmp L_SA2_loop_0_cond") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_loop_0_end:") != null);
}

test "for uses the same expansion as while" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    for more {
        \\        return 1
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_loop_0_cond:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    br more -> L_SA2_loop_0_body, L_SA2_loop_0_end") != null);
    // body terminates with return, so no implicit back-edge
    try std.testing.expect(std.mem.indexOf(u8, got, "jmp L_SA2_loop_0_cond") == null);
}

test "break and continue target the innermost loop" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    while o_more {
        \\        while i_more {
        \\            if hit {
        \\                break
        \\            }
        \\            if skip {
        \\                continue
        \\            }
        \\        }
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "                jmp L_SA2_loop_1_end") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "                jmp L_SA2_loop_1_cond") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_loop_0_cond:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_loop_1_cond:") != null);
}

test "break outside loop is rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lines_list = std.array_list.Managed([]const u8).init(a);
    const src = "L_ENTRY:\n    break\n";
    var split = std.mem.splitScalar(u8, src, '\n');
    while (split.next()) |line| try lines_list.append(line);
    var ctx = Ctx{};
    var idx: usize = 0;
    try std.testing.expectError(error.StrayBreakContinue, parseBlock(a, lines_list.items, &idx, &ctx, false));
}

test "loop expression condition is rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lines_list = std.array_list.Managed([]const u8).init(a);
    const src = "L_ENTRY:\n    while sle i, 5 {\n        return 1\n    }\n";
    var split = std.mem.splitScalar(u8, src, '\n');
    while (split.next()) |line| try lines_list.append(line);
    var ctx = Ctx{};
    var idx: usize = 0;
    try std.testing.expectError(error.BadCondition, parseBlock(a, lines_list.items, &idx, &ctx, false));
}

// ---- phase 2: scope-exit auto-! tests ----

test "phase2: reverse declaration order at return" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = alloc 8
        \\    b = alloc 8
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    const p_a = std.mem.indexOf(u8, got, "    !a\n").?;
    const p_b = std.mem.indexOf(u8, got, "    !b\n").?;
    try std.testing.expect(p_b < p_a); // b declared later -> released first
    try std.testing.expect(p_a < std.mem.indexOf(u8, got, "    return 0").?);
}

test "phase2: manual ! is not doubled" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = alloc 8
        \\    !a
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| {
        if (std.mem.eql(u8, trim(line), "!a")) count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), count);
}

test "phase2: returned value is not released" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@mk() -> ^ptr:
        \\L_ENTRY:
        \\    p = alloc 8
        \\    return p
        \\
        \\@main() -> i32:
        \\L_ENTRY:
        \\    q = call @mk()
        \\    !q
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    // Exactly two `!` lines total: the manual `!q` and nothing for p.
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| {
        if (trim(line).len > 0 and trim(line)[0] == '!') count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), count);
}

test "phase2: return inside nested scopes releases every level" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    o = alloc 8
        \\    more = 1
        \\    while more {
        \\        c = 1
        \\        if c {
        \\            i = alloc 8
        \\            imore = 1
        \\            while imore {
        \\                d = alloc 8
        \\                return 7
        \\            }
        \\        }
        \\        more = 0
        \\    }
        \\    !o
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    const p_ret = std.mem.indexOf(u8, got, "                return 7").?;
    const p_d = std.mem.lastIndexOf(u8, got[0..p_ret], "                !d\n").?;
    const p_i = std.mem.lastIndexOf(u8, got[0..p_ret], "                !i\n").?;
    const p_o = std.mem.lastIndexOf(u8, got[0..p_ret], "                !o\n").?;
    try std.testing.expect(p_d < p_i and p_i < p_o); // innermost scope first
}

test "phase2: break and continue release loop-body declarations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    more = 1
        \\    while more {
        \\        t = alloc 8
        \\        if more {
        \\            break
        \\        }
        \\        if more {
        \\            continue
        \\        }
        \\        more = 0
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    // One release before each of: break-jmp, continue-jmp, back-edge jmp.
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| {
        if (std.mem.eql(u8, trim(line), "!t")) count += 1;
    }
    try std.testing.expectEqual(@as(usize, 3), count);
}

test "phase2: stack_alloc is exempt from auto-!" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    slot = stack_alloc 8
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "!slot") == null);
}

// ---- phase 3: integer expression tests ----

test "phase3: multiplicative precedes additive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = 2 + 3 * 4\n");
    const p_mul = std.mem.indexOf(u8, got, "    __sa2_e_0 = mul 3, 4\n").?;
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_1 = add 2, __sa2_e_0\n").?;
    const p_x = std.mem.indexOf(u8, got, "    x = __sa2_e_1\n").?;
    try std.testing.expect(p_mul < p_add and p_add < p_x);
}

test "phase3: parentheses override precedence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = (2 + 3) * 4\n");
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_0 = add 2, 3\n").?;
    const p_mul = std.mem.indexOf(u8, got, "    __sa2_e_1 = mul __sa2_e_0, 4\n").?;
    try std.testing.expect(p_add < p_mul);
}

test "phase3: relational binds looser than additive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = 1 + 2 < 4\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = add 1, 2\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = slt __sa2_e_0, 4\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = __sa2_e_1\n") != null);
}

test "phase3: equality binds looser than relational" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a < b == 1\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = slt a, b\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = eq __sa2_e_0, 1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = __sa2_e_1\n") != null);
}

test "phase3: division and remainder map to corpus sdiv/srem" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = 7 / 2 % 3\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = sdiv 7, 2\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = srem __sa2_e_0, 3\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = __sa2_e_1\n") != null);
}

test "phase3: unary minus folds into a negative literal" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = -2 + 3\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = add -2, 3\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = __sa2_e_0\n") != null);
}

test "phase3: compound assignment rewrites then expands" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x += 2 * 3\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = mul 2, 3\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = add x, __sa2_e_0\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = __sa2_e_1\n") != null);
}

test "phase3: call operand is lowered to a temp before use" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = call @f() + 1\n");
    const p_call = std.mem.indexOf(u8, got, "    __sa2_e_0 = call @f()\n").?;
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_1 = add __sa2_e_0, 1\n").?;
    try std.testing.expect(p_call < p_add);
}

test "phase3: if comparison condition expands to cmp + br" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    if a < b {
        \\        return 1
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    const p_cmp = std.mem.indexOf(u8, got, "    __sa2_e_0 = slt a, b\n").?;
    const p_br = std.mem.indexOf(u8, got, "    br __sa2_e_0 -> L_SA2_then_0, L_SA2_end_0").?;
    try std.testing.expect(p_cmp < p_br);
}

test "phase3: loop condition is re-evaluated at the loop head" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    while i < n - 1 {
        \\        return 1
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    const p_head = std.mem.indexOf(u8, got, "L_SA2_loop_0_cond:\n").?;
    const p_sub = std.mem.indexOf(u8, got, "    __sa2_e_0 = sub n, 1\n").?;
    const p_cmp = std.mem.indexOf(u8, got, "    __sa2_e_1 = slt i, __sa2_e_0\n").?;
    const p_br = std.mem.indexOf(u8, got, "    br __sa2_e_1 -> L_SA2_loop_0_body, L_SA2_loop_0_end").?;
    try std.testing.expect(p_head < p_sub and p_sub < p_cmp and p_cmp < p_br);
}

test "phase3: arithmetic-only condition uses ne truthiness" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    if x - 1 {
        \\        return 7
        \\    }
        \\    return 9
        \\
    ;
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = sub x, 1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    br __sa2_e_1 -> L_SA2_then_0, L_SA2_end_0").? >
        std.mem.indexOf(u8, got, "    __sa2_e_1 = ne __sa2_e_0, 0\n").?);
}

test "phase3: temp names are deterministic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "    x = 2 + 3 * 4\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

test "phase3: plain SA assignment passes through unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = add a, b\n");
    try std.testing.expectEqualStrings("    x = add a, b\n\n", got); // trailing empty line passes through
}

test "phase3: generated temps are never auto-released" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    x = call @f() + 1
        \\    return x
        \\
    ;
    const got = try expandForTest(a, src);
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| {
        if (std.mem.eql(u8, trim(line), "!x")) count += 1;
    }
    try std.testing.expectEqual(@as(usize, 0), count);
}

test "phase3: float literal is a hard boundary error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "    x = 1.5 + 2\n";
    try std.testing.expectError(error.FloatOutOfScope, expandForTest(arena.allocator(), src));
}

test "phase3: malformed compound assignment is a hard error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "    x += \n";
    try std.testing.expectError(error.BadCompoundAssign, expandForTest(arena.allocator(), src));
}

// ---- phase 4: ternary expression tests ----

test "phase4: basic ternary uses the stack-slot merge shape" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = c ? a : b\n");
    const p_slot = std.mem.indexOf(u8, got, "    __sa2_s_0 = stack_alloc 8\n").?;
    const p_br = std.mem.indexOf(u8, got, "    br c -> L_SA2_tern_then_0, L_SA2_tern_else_0\n").?;
    const p_then = std.mem.indexOf(u8, got, "L_SA2_tern_then_0:\n").?;
    const p_store_a = std.mem.indexOf(u8, got, "    store __sa2_s_0+0, a as i64\n").?;
    const p_jmp = std.mem.indexOf(u8, got, "    jmp L_SA2_tern_end_0\n").?;
    const p_else = std.mem.indexOf(u8, got, "L_SA2_tern_else_0:\n").?;
    const p_store_b = std.mem.indexOf(u8, got, "    store __sa2_s_0+0, b as i64\n").?;
    const p_end = std.mem.indexOf(u8, got, "L_SA2_tern_end_0:\n").?;
    const p_load = std.mem.indexOf(u8, got, "    __sa2_t_1 = load __sa2_s_0+0 as i64\n").?;
    const p_x = std.mem.indexOf(u8, got, "    x = __sa2_t_1\n").?;
    try std.testing.expect(p_slot < p_br and p_br < p_then);
    try std.testing.expect(p_then < p_store_a and p_store_a < p_jmp and p_jmp < p_else);
    try std.testing.expect(p_else < p_store_b and p_store_b < p_end and p_end < p_load and p_load < p_x);
}

test "phase4: comparison condition reuses cmp + br (no truthiness)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a < b ? a : b\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = slt a, b\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    br __sa2_e_0 -> L_SA2_tern_then_0, L_SA2_tern_else_0\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = ne") == null);
}

test "phase4: nested ternary gets independent slots and labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a ? b : c ? d : e\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_tern_then_0:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_tern_then_1:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_tern_end_0:") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_tern_end_1:") != null);
    // Inner ternary is in the false arm, evaluated before the outer store.
    const p_inner = std.mem.indexOf(u8, got, "L_SA2_tern_then_1:").?;
    const p_outer_store = std.mem.indexOf(u8, got, "    store __sa2_s_0+0, __sa2_t_").?;
    try std.testing.expect(p_inner < p_outer_store);
}

test "phase4: arm with call lowers to a temp inside the arm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = c ? call @f() + 1 : 2\n");
    const p_call = std.mem.indexOf(u8, got, "    __sa2_e_1 = call @f()\n").?;
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_2 = add __sa2_e_1, 1\n").?;
    const p_store = std.mem.indexOf(u8, got, "    store __sa2_s_0+0, __sa2_e_2 as i64\n").?;
    try std.testing.expect(p_call < p_add and p_add < p_store);
}

test "phase4: arithmetic/comparison in an arm is lowered" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = c ? a + 1 < b : b\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = add a, 1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_2 = slt __sa2_e_1, b\n") != null);
}

test "phase4: ternary in a loop condition is re-evaluated at the loop head" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    while (flag ? i < n : i < 1) {
        \\        return 1
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    const p_head = std.mem.indexOf(u8, got, "L_SA2_loop_0_cond:\n").?;
    const p_slot = std.mem.indexOf(u8, got, "    __sa2_s_0 = stack_alloc 8\n").?;
    const p_end = std.mem.indexOf(u8, got, "L_SA2_tern_end_0:\n").?;
    const p_truth = std.mem.indexOf(u8, got, "    __sa2_e_4 = ne __sa2_t_3, 0\n").?;
    const p_br = std.mem.indexOf(u8, got, "    br __sa2_e_4 -> L_SA2_loop_0_body, L_SA2_loop_0_end\n").?;
    try std.testing.expect(p_head < p_slot and p_slot < p_end and p_end < p_truth and p_truth < p_br);
}

test "phase4: ternary temps are deterministic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "    x = c ? a : b\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

test "phase4: statement in an arm is a hard boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "    x = c ? return 1 : 2\n";
    try std.testing.expectError(error.BadTernary, expandForTest(arena.allocator(), src));
}

test "phase4: non-expression condition is a hard boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "    x = slt a, b ? 1 : 2\n";
    try std.testing.expectError(error.BadTernary, expandForTest(arena.allocator(), src));
}

test "phase4: slot result assigned to an owned register is a hard boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@mk() -> ^ptr:
        \\L_ENTRY:
        \\    p = alloc 8
        \\    return p
        \\@main() -> i32:
        \\L_ENTRY:
        \\    q = call @mk()
        \\    v = load q+0 as i64
        \\    q = flag ? v : v
        \\    return v
        \\
    ;
    try std.testing.expectError(error.TernarySlotAutoBangConflict, expandForTest(a, src));
}

// ---- Phase 5: bitwise / shift expression sugar -----------------------------

test "phase5: and/or/xor map to corpus instructions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a & b ^ c | d\n");
    // '&' binds tighter than '^', which binds tighter than '|'.
    const p_and = std.mem.indexOf(u8, got, "    __sa2_e_0 = and a, b\n").?;
    const p_xor = std.mem.indexOf(u8, got, "    __sa2_e_1 = xor __sa2_e_0, c\n").?;
    const p_or = std.mem.indexOf(u8, got, "    __sa2_e_2 = or __sa2_e_1, d\n").?;
    const p_x = std.mem.indexOf(u8, got, "    x = __sa2_e_2\n").?;
    try std.testing.expect(p_and < p_xor and p_xor < p_or and p_or < p_x);
}

test "phase5: shl/shr map to corpus instructions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a >> 2 << 1\n");
    const p_shr = std.mem.indexOf(u8, got, "    __sa2_e_0 = shr a, 2\n").?;
    const p_shl = std.mem.indexOf(u8, got, "    __sa2_e_1 = shl __sa2_e_0, 1\n").?;
    try std.testing.expect(p_shr < p_shl);
}

test "phase5: additive binds tighter than shift" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = 1 + 2 << 3\n");
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_0 = add 1, 2\n").?;
    const p_shl = std.mem.indexOf(u8, got, "    __sa2_e_1 = shl __sa2_e_0, 3\n").?;
    try std.testing.expect(p_add < p_shl);
}

test "phase5: shift binds tighter than bitwise and" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a & b << 1\n");
    const p_shl = std.mem.indexOf(u8, got, "    __sa2_e_0 = shl b, 1\n").?;
    const p_and = std.mem.indexOf(u8, got, "    __sa2_e_1 = and a, __sa2_e_0\n").?;
    try std.testing.expect(p_shl < p_and);
}

test "phase5: bitwise binds tighter than comparison" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a & b == c\n");
    const p_and = std.mem.indexOf(u8, got, "    __sa2_e_0 = and a, b\n").?;
    const p_eq = std.mem.indexOf(u8, got, "    __sa2_e_1 = eq __sa2_e_0, c\n").?;
    try std.testing.expect(p_and < p_eq);
}

test "phase5: parentheses override bitwise precedence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = (a | b) & c\n");
    const p_or = std.mem.indexOf(u8, got, "    __sa2_e_0 = or a, b\n").?;
    const p_and = std.mem.indexOf(u8, got, "    __sa2_e_1 = and __sa2_e_0, c\n").?;
    try std.testing.expect(p_or < p_and);
}

test "phase5: bitwise condition uses ne truthiness" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\L_ENTRY:
        \\    if a & b {
        \\        return 1
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(a, src);
    const p_and = std.mem.indexOf(u8, got, "    __sa2_e_0 = and a, b\n").?;
    const p_ne = std.mem.indexOf(u8, got, "    __sa2_e_1 = ne __sa2_e_0, 0\n").?;
    const p_br = std.mem.indexOf(u8, got, "    br __sa2_e_1 -> L_SA2_then_0, L_SA2_end_0").?;
    try std.testing.expect(p_and < p_ne and p_ne < p_br);
}

test "phase5: bitwise temps are deterministic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "    x = a ^ b\n    y = c | d\n";
    const got = try expandForTest(a, src);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = xor a, b\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = or c, d\n") != null);
}

test "phase6: unsigned comparisons map to corpus ult/ule/ugt/uge" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a u< b u<= c u> d u>= e\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = ult a, b\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = ule __sa2_e_0, c\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_2 = ugt __sa2_e_1, d\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_3 = uge __sa2_e_2, e\n") != null);
}

test "phase6: unsigned div/rem map to corpus udiv/urem" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = 17 u/ 5 u% 3\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = udiv 17, 5\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = urem __sa2_e_0, 3\n") != null);
}

test "phase6: unsigned div/rem share multiplicative precedence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // (17 u/ 5) + 1 -> udiv first, then add
    const got = try expandForTest(arena.allocator(), "    x = 17 u/ 5 + 1\n");
    const p_div = std.mem.indexOf(u8, got, "    __sa2_e_0 = udiv 17, 5\n").?;
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_1 = add __sa2_e_0, 1\n").?;
    try std.testing.expect(p_div < p_add);
}

test "phase6: unsigned comparison binds looser than additive, tighter than equality" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // (a + 1) u< b == c -> add, ult, eq
    const got = try expandForTest(arena.allocator(), "    x = a + 1 u< b == c\n");
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_0 = add a, 1\n").?;
    const p_ult = std.mem.indexOf(u8, got, "    __sa2_e_1 = ult __sa2_e_0, b\n").?;
    const p_eq = std.mem.indexOf(u8, got, "    __sa2_e_2 = eq __sa2_e_1, c\n").?;
    try std.testing.expect(p_add < p_ult and p_ult < p_eq);
}

test "phase6: unsigned comparison condition uses cmp + br (no truthiness)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    if a u< b {
        \\        return 1
        \\    }
        \\    return 2
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    const p_cmp = std.mem.indexOf(u8, got, "    __sa2_e_0 = ult a, b\n").?;
    const p_br = std.mem.indexOf(u8, got, "    br __sa2_e_0 -> L_SA2_then_0, L_SA2_end_0").?;
    try std.testing.expect(p_cmp < p_br);
    // no `ne ..., 0` truthiness line for a comparison-root condition
    try std.testing.expect(std.mem.indexOf(u8, got, " = ne __sa2_e_0, 0\n") == null);
}

test "phase6: unsigned arithmetic condition uses ne truthiness" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    if a u% b {
        \\        return 1
        \\    }
        \\    return 2
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    const p_rem = std.mem.indexOf(u8, got, "    __sa2_e_0 = urem a, b\n").?;
    const p_ne = std.mem.indexOf(u8, got, "    __sa2_e_1 = ne __sa2_e_0, 0\n").?;
    try std.testing.expect(p_rem < p_ne);
}

test "phase6: unsigned ops inside a ternary arm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = a u< b ? 17 u/ 5 : 17 u% 5\n");
    // shared counter: cond ult=e0, slot=s1, then udiv=e2, else urem=e3, result=t4
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_2 = udiv 17, 5\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_3 = urem 17, 5\n") != null);
}

test "phase6: unsigned temps are deterministic and u-prefixed identifiers pass through" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "    x = a u< b\n    y = c u> d\n    z = ult\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
    try std.testing.expect(std.mem.indexOf(u8, one, "    __sa2_e_0 = ult a, b\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, one, "    __sa2_e_1 = ugt c, d\n") != null);
    // `ult` has no operator after `u`: it is an ordinary identifier, passed through.
    try std.testing.expect(std.mem.indexOf(u8, one, "    z = ult\n") != null);
}

test "phase6: float operand in an unsigned expression is a hard boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.FloatOutOfScope,
        expandForTest(arena.allocator(), "    x = a u< 1.5\n"));
}

// ---- phase 7 (segment 14): evaluation-order-safe folded shapes ------------
// The rewrite channel now folds a temp across provably transparent lines
// (SA2-DESIGN §31).  These tests pin the expander's side of that contract: a
// folded expression lowers its operands strictly left-to-right, so moving the
// producer to the consumer line does not reorder anything the expander emits.

test "phase7: folded shift + unsigned-compare chain lowers operands left to right" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    grow = cap_is_zero | (((len + tombs) << 1) u>= cap)\n");
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_0 = add len, tombs\n").?;
    const p_shl = std.mem.indexOf(u8, got, "    __sa2_e_1 = shl __sa2_e_0, 1\n").?;
    const p_uge = std.mem.indexOf(u8, got, "    __sa2_e_2 = uge __sa2_e_1, cap\n").?;
    const p_or = std.mem.indexOf(u8, got, "    __sa2_e_3 = or cap_is_zero, __sa2_e_2\n").?;
    const p_grow = std.mem.indexOf(u8, got, "    grow = __sa2_e_3\n").?;
    try std.testing.expect(p_add < p_shl and p_shl < p_uge and p_uge < p_or and p_or < p_grow);
}

test "phase7: folded bitwise chain evaluates both operands before the outer op" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    h = (a ^ b) ^ (a >> k)\n");
    const p_xor = std.mem.indexOf(u8, got, "    __sa2_e_0 = xor a, b\n").?;
    const p_shr = std.mem.indexOf(u8, got, "    __sa2_e_1 = shr a, k\n").?;
    const p_outer = std.mem.indexOf(u8, got, "    __sa2_e_2 = xor __sa2_e_0, __sa2_e_1\n").?;
    try std.testing.expect(p_xor < p_shr and p_shr < p_outer);
}

test "phase7: two call primaries in one expression keep source evaluation order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    x = call @f(a) + call @g(b)\n");
    const p_f = std.mem.indexOf(u8, got, "    __sa2_e_0 = call @f(a)\n").?;
    const p_g = std.mem.indexOf(u8, got, "    __sa2_e_1 = call @g(b)\n").?;
    const p_add = std.mem.indexOf(u8, got, "    __sa2_e_2 = add __sa2_e_0, __sa2_e_1\n").?;
    try std.testing.expect(p_f < p_g and p_g < p_add);
}

test "phase7: a pure as-cast line passes through unchanged as a transparent line" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    shift1 = 32 as u64\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    shift1 = 32 as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "__sa2_e_") == null);
}

// ---- phase 8 (segment 15): shared merge labels ----------------------------
// The rewrite channel structures a br whose join label S is shared by >=2
// incoming edges: the terminal arm moves into an `if` and the false path
// falls through into S.  These tests pin the expander's side of that contract:
// S is emitted verbatim (never consumed or duplicated), every incoming edge
// to it still resolves, and a relocated terminating arm keeps its releases.

test "phase8: terminating if arm keeps the synthetic join before a shared label" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    if c {
        \\        !x
        \\        return 1
        \\    }
        \\L_SHARED:
        \\    br d -> L_A, L_B
        \\L_A:
        \\    jmp L_SHARED
        \\L_B:
        \\    return 2
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    const p_end = std.mem.indexOf(u8, got, "L_SA2_end_0:\n").?;
    const p_shared = std.mem.indexOf(u8, got, "L_SHARED:\n").?;
    try std.testing.expect(p_end < p_shared); // synthetic join precedes reused label
    try std.testing.expect(std.mem.indexOf(u8, got, "br c -> L_SA2_then_0, L_SA2_end_0") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    jmp L_SHARED\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "br d -> L_A, L_B") != null);
    const p_then = std.mem.indexOf(u8, got, "L_SA2_then_0:\n").?;
    const p_ret = std.mem.indexOf(u8, got, "        return 1\n").?;
    try std.testing.expect(p_then < p_ret and p_ret < p_end);
}

test "phase8: both edges into a shared join survive expansion" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    br c -> L_T, L_SHARED
        \\L_T:
        \\    jmp L_SHARED
        \\L_SHARED:
        \\    return 0
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    try std.testing.expect(std.mem.indexOf(u8, got, "br c -> L_T, L_SHARED") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    jmp L_SHARED\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SHARED:\n") != null);
    // Exactly one textual definition of the join label.
    var count: usize = 0;
    var it = std.mem.splitSequence(u8, got, "L_SHARED:\n");
    while (it.next()) |_| count += 1;
    try std.testing.expectEqual(@as(usize, 2), count); // one definition + split tail
}

test "phase8: indented internal labels in a structured loop body are preserved" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    while more {
        \\    L_INNER:
        \\        br c -> L_X, L_INNER
        \\    L_X:
        \\        more = 0
        \\    }
        \\    return 0
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    try std.testing.expect(std.mem.indexOf(u8, got, "    L_INNER:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    br c -> L_X, L_INNER") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    L_X:\n") != null);
}

// ---- phase 9 (segment 17): widening gates for R1 / R5 ---------------------
// The rewrite channel gained (a) signed opcode->infix spelling for consumers,
// (b) literal multi-use folds, and (c) the mirror shared-join shape
// `br cond -> T(shared), F(next)` -> `if cond == 0 { F }`.  These tests pin the
// expander side: the spelled forms lower to the same corpus opcodes, the
// duplicated literal keeps source operand order, and the mirrored if keeps a
// single textual definition of the shared join label.

test "phase9: signed infix lowers to the same corpus opcode as the SA spelling" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    x = a * b
        \\    y = a == b
        \\    return x
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    const p_mul = std.mem.indexOf(u8, got, "__sa2_e_0 = mul a, b\n").?;
    const p_eq = std.mem.indexOf(u8, got, "__sa2_e_1 = eq a, b\n").?;
    try std.testing.expect(p_mul < p_eq);
}

test "phase9: a duplicated literal operand keeps left-to-right lowering" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // The rewrite replaces `tmp = 0` by `(0)` at each consumer, so both
    // operands of the comparison must land on the same SA instruction.
    const src =
        \\L_ENTRY:
        \\    x = (0) u< n
        \\    y = (0) * m
        \\    return x
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    try std.testing.expect(std.mem.indexOf(u8, got, "__sa2_e_0 = ult 0, n\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "__sa2_e_1 = mul 0, m\n") != null);
}

test "phase9: negated if arm preserves the shared join label verbatim" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    if done == 0 {
        \\    L_BODY:
        \\        x = mul a, 2
        \\    }
        \\L_SHARED:
        \\    y = add x, 1
        \\    return y
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    const p_cmp = std.mem.indexOf(u8, got, "__sa2_e_0 = eq done, 0\n").?;
    const p_br = std.mem.indexOf(u8, got, "br __sa2_e_0 -> L_SA2_then_0, L_SA2_end_0").?;
    try std.testing.expect(p_cmp < p_br);
    try std.testing.expect(std.mem.indexOf(u8, got, "    L_BODY:\n") != null);
    const p_end = std.mem.indexOf(u8, got, "L_SA2_end_0:\n").?;
    const p_shared = std.mem.indexOf(u8, got, "L_SHARED:\n").?;
    try std.testing.expect(p_end < p_shared); // reused join stays after the arm
    var count: usize = 0;
    var it = std.mem.splitSequence(u8, got, "L_SHARED:\n");
    while (it.next()) |_| count += 1;
    try std.testing.expectEqual(@as(usize, 2), count); // exactly one definition
}

// ---- phase 10 (segment 19): memory_addr expression forms ------------------
// Every accepted shape below is taken verbatim from survey_memaddr.py over
// the 41,998 author-owned lines (SA2-DESIGN.md §50-51).  Standalone forms are
// byte-identical to the handwritten SA; nested forms descend to the same
// existing single instructions.  Shapes outside the census are hard errors.

test "segment19: standalone memory_addr forms are byte-identical" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    tmp = load m+Vec_len as u64
        \\    store m+Vec_len, tmp as u64
        \\    addr = ptr_add m, tmp
        \\    slot = stack_alloc Slice_SIZE
        \\    store slot+0, ^m as ptr
        \\    return tmp
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    try std.testing.expect(std.mem.indexOf(u8, got, "    tmp = load m+Vec_len as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store m+Vec_len, tmp as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    addr = ptr_add m, tmp\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    slot = stack_alloc Slice_SIZE\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store slot+0, ^m as ptr\n") != null);
    // Identity path: no generated temps at all.
    try std.testing.expect(std.mem.indexOf(u8, got, "__sa2_e_") == null);
}

test "segment19: nested load descends to one load instruction plus the operator" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "L_ENTRY:\n    y = load p+0 as i64 + 1\n    return y\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = load p+0 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = add __sa2_e_0, 1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    y = __sa2_e_1\n") != null);
}

test "segment19: nested ptr_add and stack_alloc keep existing opcodes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "L_ENTRY:\n    ok = ptr_add base, off == 0\n    n = stack_alloc 8 + 1\n    return ok\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = ptr_add base, off\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = eq __sa2_e_0, 0\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_2 = stack_alloc 8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_3 = add __sa2_e_2, 1\n") != null);
}

test "segment19: empirical macro-local names and all seven types pass through" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\L_ENTRY:
        \\    a = load %heap_reg+BinaryHeap_buf as ptr
        \\    b = load slot+0 as u8
        \\    c = load slot+2 as u16
        \\    d = load slot+4 as u32
        \\    e = load slot+8 as u64
        \\    f = load slot+16 as i32
        \\    g = load slot+24 as i64
        \\    return a
        \\
    ;
    const got = try expandForTest(arena.allocator(), src);
    inline for (.{ "ptr", "u8", "u16", "u32", "u64", "i32", "i64" }) |ty| {
        try std.testing.expect(std.mem.indexOf(u8, got, ty) != null);
    }
    try std.testing.expect(std.mem.indexOf(u8, got, "__sa2_e_") == null);
}

test "segment19: out-of-census memory forms are loud boundaries" {
    const bad = [_][]const u8{
        "L_ENTRY:\n    x = load p as i64\n", // no +<off>
        "L_ENTRY:\n    x = load p+0 as f64\n", // type not in census
        "L_ENTRY:\n    x = load p+-1 as i64\n", // negative offset
        "L_ENTRY:\n    x = load p+0*2 as i64\n", // scaled offset
        "L_ENTRY:\n    store p+0, v\n", // store without `as <ty>`
        "L_ENTRY:\n    x = ptr_add p, o, z\n", // three operands
        "L_ENTRY:\n    x = stack_alloc\n", // missing size
        "L_ENTRY:\n    x = store p+0, v as i64\n", // store as an expression
    };
    for (bad) |src| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectError(error.BadMemoryForm, expandForTest(arena.allocator(), src));
    }
}

// ---- Segment 20: `let` declaration marker -------------------------------

test "segment20: let erases to byte-identical output for all RHS forms" {
    const cases = [_][2][]const u8{
        .{ "L_ENTRY:\n    x = 1 + 2 * 3\n    return x\n", "L_ENTRY:\n    let x = 1 + 2 * 3\n    return x\n" },
        .{ "L_ENTRY:\n    x = call @f(1)\n    return x\n", "L_ENTRY:\n    let x = call @f(1)\n    return x\n" },
        .{ "L_ENTRY:\n    x = load p+0 as i64\n    return x\n", "L_ENTRY:\n    let x = load p+0 as i64\n    return x\n" },
        .{ "L_ENTRY:\n    x = ptr_add p, o\n    return x\n", "L_ENTRY:\n    let x = ptr_add p, o\n    return x\n" },
        .{ "L_ENTRY:\n    x = stack_alloc 8\n    return x\n", "L_ENTRY:\n    let x = stack_alloc 8\n    return x\n" },
        .{ "L_ENTRY:\n    x = 1 // let in prose\n    return x\n", "L_ENTRY:\n    let x = 1 // let in prose\n    return x\n" },
    };
    for (cases) |pair| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const bare = try expandForTest(arena.allocator(), pair[0]);
        const with_let = try expandForTest(arena.allocator(), pair[1]);
        try std.testing.expectEqualStrings(bare, with_let);
    }
}

test "segment20: let in a block keeps phase-2 auto-! unchanged" {
    const bare =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    if c {
        \\        x = alloc 8
        \\        y = alloc 8
        \\        return 0
        \\    }
        \\    return 1
        \\
    ;
    const with_let =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    if c {
        \\        let x = alloc 8
        \\        let y = alloc 8
        \\        return 0
        \\    }
        \\    return 1
        \\
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got_a = try expandForTest(a, bare);
    const got_b = try expandForTest(a, with_let);
    try std.testing.expectEqualStrings(got_a, got_b);
    try std.testing.expect(std.mem.indexOf(u8, got_b, "    !y\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got_b, "    !x\n") != null);
}

test "segment20: let outside declaration position is a loud boundary" {
    const bad = [_][]const u8{
        "L_ENTRY:\n    x = let y = 1\n    return x\n",
        "L_ENTRY:\n    if let c {\n        return 1\n    }\n    return 0\n",
        "L_ENTRY:\n    while let c {\n        break\n    }\n    return 0\n",
    };
    for (bad) |src| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectError(error.LetNotDecl, expandForTest(arena.allocator(), src));
    }
}

test "segment20: malformed let declarations are loud boundaries" {
    const cases = [_]struct { src: []const u8, err: anyerror }{
        .{ .src = "L_ENTRY:\n    let\n", .err = error.LetMissingName },
        .{ .src = "L_ENTRY:\n    let = 1\n", .err = error.LetMissingName },
        .{ .src = "L_ENTRY:\n    let x 1\n", .err = error.LetMissingEq },
        .{ .src = "L_ENTRY:\n    let x == 1\n", .err = error.LetMissingEq },
        .{ .src = "L_ENTRY:\n    let x =\n", .err = error.LetMissingValue },
        .{ .src = "L_ENTRY:\n    let x: i64 = 1\n", .err = error.LetTypedAnnotation },
        .{ .src = "L_ENTRY:\n    let mut x = 1\n", .err = error.LetMutNotReleased },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectError(c.err, expandForTest(arena.allocator(), c.src));
    }
}

test "segment20: let in comments and string literals is not a boundary" {
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    // let is a pure erasure marker
        \\    x = 1 // let in trailing comment
        \\    @const S = utf8:"let"
        \\    return x
        \\
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), src);
    try std.testing.expect(std.mem.indexOf(u8, got, "utf8:\"let\"") != null);
}

test "segment21: const whole-word replacement matches the literal spelling" {
    // plain form / const form. Expansion must be byte-identical for each pair.
    const pairs = [_][2][]const u8{
        .{
            "L_ENTRY:\n    x = 8 + 2\n    return x\n",
            "L_ENTRY:\n    const N = 8\n    x = N + 2\n    return x\n",
        },
        .{
            "L_ENTRY:\n    slot = stack_alloc 16\n    store slot+8, 3 as i64\n    v = load slot+8 as i64\n    return v\n",
            "L_ENTRY:\n    const OFF = 8\n    slot = stack_alloc 16\n    store slot+OFF, 3 as i64\n    v = load slot+OFF as i64\n    return v\n",
        },
        .{
            "L_ENTRY:\n    if 1 == 1 {\n        return 7\n    }\n    return 0\n",
            "L_ENTRY:\n    const ONE = 1\n    if ONE == ONE {\n        return 7\n    }\n    return 0\n",
        },
        .{
            "L_ENTRY:\n    x = 5 + 1\n    return x\n",
            "L_ENTRY:\n    const A = 5\n    const B = A\n    x = B + 1\n    return x\n",
        },
        .{
            "L_ENTRY:\n    x = -3 + 1\n    return x\n",
            "L_ENTRY:\n    const N = -3\n    x = N + 1\n    return x\n",
        },
        .{
            "L_ENTRY:\n    x = 1 + 4\n    if x {\n        x = 9 + 1\n        return x\n    }\n    y = 1 + 2\n    return y\n",
            "L_ENTRY:\n    const N = 1\n    x = N + 4\n    if x {\n        const N = 9\n        x = N + 1\n        return x\n    }\n    y = N + 2\n    return y\n",
        },
    };
    for (pairs) |pair| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const plain = try expandForTest(arena.allocator(), pair[0]);
        const with_const = try expandForTest(arena.allocator(), pair[1]);
        try std.testing.expectEqualStrings(plain, with_const);
    }
}

test "segment21: const declaration emits nothing and phase-2 is unchanged" {
    const plain =
        \\L_ENTRY:
        \\    p = alloc 8
        \\    store p+0, 7 as i64
        \\    v = load p+0 as i64
        \\    !p
        \\    return v
        \\
    ;
    const with_const =
        \\L_ENTRY:
        \\    const OFF = 0
        \\    p = alloc 8
        \\    store p+OFF, 7 as i64
        \\    v = load p+OFF as i64
        \\    !p
        \\    return v
        \\
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings(
        try expandForTest(arena.allocator(), plain),
        try expandForTest(arena.allocator(), with_const),
    );
}

test "segment21: const in comments, strings and @const lines is untouched" {
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    // const N = 99 is prose
        \\    @const S = utf8:"const N = 7"
        \\    const N = 3
        \\    x = N + 1 // const N = 99 again
        \\    return x
        \\
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), src);
    try std.testing.expect(std.mem.indexOf(u8, got, "const N = 99 is prose") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "@const S = utf8:\"const N = 7\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "x = 3 + 1") != null);
}

test "segment21: const boundaries are loud" {
    const cases = [_]struct { src: []const u8, err: anyerror }{
        // non-literal RHS: expression, call result, string
        .{ .src = "L_ENTRY:\n    const A = 1 + 2\n", .err = error.ConstNonLiteralRhs },
        .{ .src = "L_ENTRY:\n    const A = call @f()\n", .err = error.ConstNonLiteralRhs },
        .{ .src = "L_ENTRY:\n    const A = \"x\"\n", .err = error.ConstNonLiteralRhs },
        // chain to undeclared / self / future declaration
        .{ .src = "L_ENTRY:\n    const A = B\n", .err = error.ConstUndeclaredRef },
        .{ .src = "L_ENTRY:\n    const A = A\n", .err = error.ConstCycle },
        .{ .src = "L_ENTRY:\n    const A = B\n    const B = 2\n", .err = error.ConstUseBeforeDecl },
        // declaration syntax not released
        .{ .src = "L_ENTRY:\n    const A: i64 = 1\n", .err = error.ConstTypedAnnotation },
        .{ .src = "L_ENTRY:\n    const mut A = 1\n", .err = error.ConstMutNotReleased },
        .{ .src = "L_ENTRY:\n    const = 1\n", .err = error.ConstMissingName },
        .{ .src = "L_ENTRY:\n    const A 1\n", .err = error.ConstMissingEq },
        .{ .src = "L_ENTRY:\n    const A =\n", .err = error.ConstMissingValue },
        // same-scope redefinition and use before declaration
        .{ .src = "L_ENTRY:\n    const A = 1\n    const A = 2\n", .err = error.ConstRedefinition },
        .{ .src = "L_ENTRY:\n    x = A + 1\n    const A = 2\n", .err = error.ConstUseBeforeDecl },
        // non-declaration position
        .{ .src = "L_ENTRY:\n    x = const A = 1\n", .err = error.ConstNotDecl },
        .{ .src = "L_ENTRY:\n    if const A {\n        return 1\n    }\n    return 0\n", .err = error.ConstNotDecl },
        // a float literal RHS is accepted as a declaration, but using it in
        // an expression keeps the existing float boundary (no new semantics)
        .{ .src = "L_ENTRY:\n    const F = 3.14\n    x = F + 1\n", .err = error.FloatOutOfScope },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectError(c.err, expandForTest(arena.allocator(), c.src));
    }
}

// ---- segment 24: struct declaration + literal -----------------------------

test "segment24: literal lowers to the handwritten c05 stack-record shape" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { x: 3, y: 4 }\n");
    try std.testing.expectEqualStrings(
        "    p = stack_alloc 16\n" ++
        "    store p+0, 3 as i64\n" ++
        "    store p+8, 4 as i64\n" ++
        "\n", got);
}

test "segment24: explicit let form lowers identically to the bare assignment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const decl = "struct P { x: i64, y: i64 }\n";
    const bare = try expandForTest(arena.allocator(), decl ++ "    p = P { x: 3, y: 4 }\n");
    const let_ = try expandForTest(arena.allocator(), decl ++ "    let p = P { x: 3, y: 4 }\n");
    try std.testing.expectEqualStrings(bare, let_);
}

test "segment24: field evaluation follows declaration order, not written order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { y: call @f(), x: (1 + 2) }\n");
    const add = std.mem.indexOf(u8, got, "    __sa2_e_0 = add 1, 2\n").?;
    const px = std.mem.indexOf(u8, got, "    store p+0, __sa2_e_0 as i64\n").?;
    const call = std.mem.indexOf(u8, got, "    __sa2_e_1 = call @f()\n").?;
    const py = std.mem.indexOf(u8, got, "    store p+8, __sa2_e_1 as i64\n").?;
    try std.testing.expect(add < px and px < call and call < py);
}

test "segment24: missing fields get explicit deterministic zero stores" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64, y: i64, z: i64 }\n" ++
        "    p = P { z: 9 }\n");
    try std.testing.expectEqualStrings(
        "    p = stack_alloc 24\n" ++
        "    store p+0, 0 as i64\n" ++
        "    store p+8, 0 as i64\n" ++
        "    store p+16, 9 as i64\n" ++
        "\n", got);
}

test "segment24: nested literal lowers at its field's turn with a ptr store" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct I { a: i64 }\n" ++
        "struct O { h: I, n: i64 }\n" ++
        "    o = O { n: 7, h: I { a: 2 + 3 } }\n");
    const inner_alloc = std.mem.indexOf(u8, got, "    __sa2_sr_0 = stack_alloc 8\n").?;
    const inner_store = std.mem.indexOf(u8, got, "    store __sa2_sr_0+0, __sa2_e_1 as i64\n").?;
    const outer_ptr = std.mem.indexOf(u8, got, "    store o+0, __sa2_sr_0 as ptr\n").?;
    const outer_scalar = std.mem.indexOf(u8, got, "    store o+8, 7 as i64\n").?;
    try std.testing.expect(inner_alloc < inner_store and inner_store < outer_ptr and outer_ptr < outer_scalar);
}

test "segment24: expression and call field values reuse the existing temp path" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { x: (a + 1) * 2, y: call @f() }\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = add a, 1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_1 = mul __sa2_e_0, 2\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_2 = call @f()\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store p+8, __sa2_e_2 as i64\n") != null);
}

test "segment24: `as i64` on a field value is erased, other casts are rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64 }\n" ++
        "    p = P { x: 7 as i64 }\n");
    try std.testing.expectEqualStrings(
        "    p = stack_alloc 8\n" ++
        "    store p+0, 7 as i64\n" ++
        "\n", got);
    try std.testing.expectError(error.StructFieldTypeMismatch, expandForTest(arena.allocator(),
        "struct P { x: i64 }\n" ++
        "    p = P { x: 7 as i32 }\n"));
}

test "segment24: unknown and duplicate literal fields are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.StructUnknownField, expandForTest(a,
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { x: 1, z: 2 }\n"));
    try std.testing.expectError(error.StructLiteralDuplicateField, expandForTest(a,
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { x: 1, x: 2 }\n"));
    try std.testing.expectError(error.StructDuplicateField, expandForTest(a,
        "struct P { x: i64, x: i64 }\n"));
}

test "segment24: declared field types are enforced without inference" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Only the 8-byte slot type is released at declaration time.
    try std.testing.expectError(error.StructFieldTypeUnsupported, expandForTest(a,
        "struct P { x: i32 }\n"));
    // A struct-typed field only takes a literal of exactly that struct.
    try std.testing.expectError(error.StructFieldTypeMismatch, expandForTest(a,
        "struct I { a: i64 }\n" ++
        "struct O { h: I }\n" ++
        "    o = O { h: 1 }\n"));
    try std.testing.expectError(error.StructFieldTypeMismatch, expandForTest(a,
        "struct I { a: i64 }\n" ++
        "struct J { b: i64 }\n" ++
        "struct O { h: I }\n" ++
        "    o = O { h: J { b: 1 } }\n"));
    // A scalar field cannot take a struct literal or a string.
    try std.testing.expectError(error.StructFieldTypeMismatch, expandForTest(a,
        "struct I { a: i64 }\n" ++
        "struct P { x: i64 }\n" ++
        "    p = P { x: I { a: 1 } }\n"));
}

test "segment24: literals outside assignment RHS are loud boundaries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const decl = "struct P { x: i64 }\n";
    try std.testing.expectError(error.StructLiteralBadContext, expandForTest(a,
        decl ++ "if P {\n    return 0\n}\n"));
    try std.testing.expectError(error.StructLiteralBadContext, expandForTest(a,
        decl ++ "    y = call @f(P { x: 1 })\n"));
    try std.testing.expectError(error.StructLiteralMalformed, expandForTest(a,
        decl ++ "    y = P { x: 1 } + 2\n"));
    try std.testing.expectError(error.StructUndeclaredType, expandForTest(a,
        "    y = Q { x: 1 }\n"));
}

test "segment24: declarations are block-scoped; outer names survive the block" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64 }\n" ++
        "if c {\n" ++
        "    struct P { y: i64, z: i64 }\n" ++
        "    p = P { y: 1 }\n" ++
        "}\n" ++
        "    q = P { x: 2 }\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    p = stack_alloc 16\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    q = stack_alloc 8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store q+0, 2 as i64\n") != null);
}

test "segment24: struct keywords in comments and strings are not syntax" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "// struct P { x: i64 }\n" ++
        "    // p = P { x: 1 }\n" ++
        "    s = \"struct P { x: 1 }\"\n";
    const got = try expandForTest(arena.allocator(), src);
    // Segment 25: a bare string RHS now lowers to the c07 slice shape. The
    // `struct` text inside the string stays inert — no struct declaration or
    // literal is parsed — and the two comment lines still pass through.
    try std.testing.expect(std.mem.startsWith(u8, got,
        "// struct P { x: i64 }\n    // p = P { x: 1 }\n"));
    try std.testing.expect(std.mem.indexOf(u8, got,
        "@const __sa2_str_0 = utf8:\"struct P { x: 1 }\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "stack_alloc 8") == null);
}

test "segment24: lowering is deterministic across repeated expansions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { x: call @f(), y: (1 + 2) }\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

test "segment25: literal lowers to the hand-written c07 slice shape" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    s = \"abcd\"\n");
    try std.testing.expectEqualStrings(
        "    @const __sa2_str_0 = utf8:\"abcd\"\n" ++
            "    s = stack_alloc Slice_SIZE\n" ++
            "    __sa2_str_0_p = &__sa2_str_0\n" ++
            "    store s+Slice_ptr, __sa2_str_0_p as ptr\n" ++
            "    store s+Slice_len, 4 as u64\n" ++
            "\n", // trailing empty line preserved by the source split
        got,
    );
}

test "segment25: let form lowers identically to the bare assignment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bare = try expandForTest(a, "    s = \"xyz\"\n");
    const let_form = try expandForTest(a, "    let s = \"xyz\"\n");
    try std.testing.expectEqualStrings(bare, let_form);
}

test "segment25: .len and .ptr lower to the exact field loads" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    s = \"abc\"\n" ++
            "    n = s.len\n" ++
            "    p = s.ptr\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    n = load s+Slice_len as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    p = load s+Slice_ptr as ptr\n") != null);
}

test "segment25: escape byte length follows the utf8: constant decoder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a, "    s = \"a\\n\\0\\x41\\\\\\\"\\t\\r\"\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    store s+Slice_len, 8 as u64\n") != null);
    const empty = try expandForTest(a, "    s = \"\"\n");
    try std.testing.expect(std.mem.indexOf(u8, empty, "    store s+Slice_len, 0 as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, empty, "@const __sa2_str_0 = utf8:\"\"") != null);
}

test "segment25: one literal bound once can be read many times" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    s = \"abcde\"\n" ++
            "    n1 = s.len\n" ++
            "    p1 = s.ptr\n" ++
            "    n2 = s.len\n" ++
            "    p2 = s.ptr\n" ++
            "    r = call @f(s)\n");
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| {
        if (std.mem.indexOf(u8, line, "@const __sa2_str_") != null) count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), count);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store s+Slice_len, 5 as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @f(s)\n") != null);
}

test "segment25: native utf8: constants and @import strings pass through" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        "@import \"sa_std/core/slice/slice.sa\"\n" ++
        "@const SLA_STR_0 = utf8:\"abcd\"\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    return 0\n";
    // The expander preserves the trailing empty line from the split, as for
    // every other passthrough file (hence src ++ "\n").
    try std.testing.expectEqualStrings(src ++ "\n", try expandForTest(arena.allocator(), src));
}

test "segment25: escapes outside the utf8: set are rejected loudly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.StringEscapeUnsupported,
        expandForTest(arena.allocator(), "    s = \"a\\q\"\n"));
    try std.testing.expectError(error.StringLiteralInvalidUtf8,
        expandForTest(arena.allocator(), "    s = \"\\xFF\"\n"));
}

test "segment25: non-literal string expressions are rejected loudly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.StringLiteralBadContext,
        expandForTest(a, "    s = \"a\" + \"b\"\n"));
    try std.testing.expectError(error.StringLiteralBadContext,
        expandForTest(a, "    r = call @f(\"abc\")\n"));
    try std.testing.expectError(error.StringLiteralBadContext,
        expandForTest(a, "    r = call @format(\"abc\")\n"));
}

test "segment25: format chain bytes are not sugar" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        "    b = \"abc\"\n" ++
        "    EXPAND FORMAT_PUSH_BYTES buf, f, b, 3\n";
    // FORMAT_PUSH_BYTES is library text; the literal on the first line is
    // still sugar, but no FORMAT_* instruction is generated by the expander.
    const got = try expandForTest(arena.allocator(), src);
    try std.testing.expect(std.mem.indexOf(u8, got, "EXPAND FORMAT_PUSH_BYTES buf, f, b, 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "FORMAT_BEGIN") == null);
}

test "segment25: .len/.ptr on an unbound or non-literal receiver is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.StringNotLiteralBound,
        expandForTest(a, "    n = x.len\n"));
    try std.testing.expectError(error.StringNotLiteralBound,
        expandForTest(a, "    x = call @f()\n    n = x.ptr\n"));
}

test "segment25: .len in a mixed expression or call arg is a bad context" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.StringLiteralBadContext,
        expandForTest(a, "    s = \"abc\"\n    n = s.len + 1\n"));
    try std.testing.expectError(error.StringLiteralBadContext,
        expandForTest(a, "    s = \"abc\"\n    r = call @f(s.len)\n"));
}

test "segment25: bindings are block-scoped; outer names survive the block" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    s = \"outer\"\n" ++
        "if c {\n" ++
        "    s = \"inside\"\n" ++
        "    n = s.len\n" ++
        "}\n" ++
        "    m = s.len\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@const __sa2_str_0 = utf8:\"outer\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "@const __sa2_str_1 = utf8:\"inside\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store s+Slice_len, 5 as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store s+Slice_len, 6 as u64\n") != null);
}

test "segment25: lowering is deterministic across repeated expansions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "    s = \"a\\nb\"\n" ++
        "    n = s.len\n" ++
        "    p = s.ptr\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

// ---- Segment 27: Vec declaration + method sugar ---------------------------

test "segment27: vec declaration emits nothing; new lowers to the c06 call" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "    vec V i64\n    v = V.new()\n");
    try std.testing.expectEqualStrings("    v = call @sa_vec_new()\n\n", got);
}

test "segment27: push lowers to the exact c06 sa_vec_push shape" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    vec V i64\n" ++
            "    v = V.new()\n" ++
            "    a = 2\n" ++
            "    v = v.push(a)\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    v = call @sa_vec_push(^v, a, 4)\n") != null);
}

test "segment27: len and ptr lower to the exact field loads" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    vec V i64\n" ++
            "    v = V.new()\n" ++
            "    n = v.len()\n" ++
            "    p = v.ptr()\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    n = load v+Vec_len as u64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    p = load v+Vec_ptr as ptr\n") != null);
}

test "segment27: get lowers to ptr_add / load / explicit release" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    vec V i64\n" ++
            "    v = V.new()\n" ++
            "    base = v.ptr()\n" ++
            "    x = v.get(base, 2)\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    p0 = ptr_add base, 8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = load p0+0 as i32\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    !p0\n") != null);
}

test "segment27: set lowers to ptr_add / store / explicit release" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    vec V i64\n" ++
            "    v = V.new()\n" ++
            "    base = v.ptr()\n" ++
            "    v.set(base, 1, 7)\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    p0 = ptr_add base, 4\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store p0+0, 7 as i32\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    !p0\n") != null);
}

test "segment27: a declared struct element uses the 8-byte pointer slot" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "    struct P { x: i64 }\n" ++
            "    vec V P\n" ++
            "    v = V.new()\n" ++
            "    v = v.push(a)\n" ++
            "    x = v.get(base, 1)\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    v = call @sa_vec_push(^v, a, 8)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    p0 = ptr_add base, 8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = load p0+0 as ptr\n") != null);
}

test "segment27: let form lowers identically to the bare form" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "    vec V i64\n    v = V.new()\n";
    const bare = try expandForTest(a, src);
    const let_form = try expandForTest(a, "    vec V i64\n    let v = V.new()\n");
    try std.testing.expectEqualStrings(bare, let_form);
}

test "segment27: c06 method rewrite expands byte-for-byte like the c06 protocol" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    vec V i64\n" ++
            "    v = V.new()\n" ++
            "    a = 2\n" ++
            "    v = v.push(a)\n" ++
            "    base = v.ptr()\n" ++
            "    x0 = v.get(base, 0)\n" ++
            "    x1 = v.get(base, 1)\n" ++
            "    !base\n" ++
            "    t = x0 + x1\n" ++
            "    return t\n");
    const want =
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = call @sa_vec_new()\n" ++
        "    a = 2\n" ++
        "    v = call @sa_vec_push(^v, a, 4)\n" ++
        "    base = load v+Vec_ptr as ptr\n" ++
        "    p0 = ptr_add base, 0\n" ++
        "    x0 = load p0+0 as i32\n" ++
        "    !p0\n" ++
        "    p1 = ptr_add base, 4\n" ++
        "    x1 = load p1+0 as i32\n" ++
        "    !p1\n" ++
        "    !base\n" ++
        "    __sa2_e_0 = add x0, x1\n" ++
        "    t = __sa2_e_0\n" ++
        "    !v\n" ++
        "    return t\n\n";
    try std.testing.expectEqualStrings(want, got);
}

test "segment27: undeclared receiver and element types are loud" {
    const cases = [_]struct { src: []const u8, err: anyerror }{
        .{ .src = "    x = call @f()\n    n = x.len()\n", .err = error.VecUndeclaredReceiver },
        .{ .src = "    vec V Nope\n", .err = error.VecElemTypeUndeclared },
        .{ .src = "    vec V i32\n", .err = error.VecElemTypeUnsupported },
        .{ .src = "    vec V i64\n    vec V i64\n", .err = error.VecRedefinition },
        .{ .src = "    x = vec V i64\n", .err = error.VecNotDecl },
        .{ .src = "    vec\n", .err = error.VecMissingName },
        .{ .src = "    vec V i64 8\n", .err = error.VecMalformed },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectError(c.err, expandForTest(arena.allocator(), c.src));
    }
}

test "segment27: bad contexts and unsupported methods are loud" {
    const cases = [_]struct { src: []const u8, err: anyerror }{
        .{ .src = "    r = call @f(v.push(a))\n", .err = error.VecMethodBadContext },
        .{ .src = "    vec V i64\n    v = V.new()\n    n = v.foo()\n", .err = error.VecMethodUnsupported },
        .{ .src = "    vec V i64\n    v = V.new()\n    x = v.get(p, 1 + 2)\n", .err = error.VecMethodMalformed },
        .{ .src = "    vec V i64\n    v = V.new()\n    z = v.set(p, 0, 1)\n", .err = error.VecMethodBadContext },
        .{ .src = "    vec V i64\n    v = V.new()\n    if v.len() {\n        return 1\n    }\n    return 0\n", .err = error.VecMethodBadContext },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectError(c.err, expandForTest(arena.allocator(), c.src));
    }
}

test "segment27: bindings are block-scoped; outer declarations stay visible" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A Vec declared in an inner block does not leak to the enclosing block.
    try std.testing.expectError(error.VecUndeclaredReceiver, expandForTest(a,
        "    c = 1\n" ++
            "    if c {\n" ++
            "        vec V i64\n" ++
            "        v = V.new()\n" ++
            "    }\n" ++
            "    n = v.len()\n"));
    // An outer declaration is visible in a nested block.
    const got = try expandForTest(a,
        "    vec V i64\n" ++
            "    v = V.new()\n" ++
            "    c = 1\n" ++
            "    if c {\n" ++
            "        n = v.len()\n" ++
            "    }\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "n = load v+Vec_len as u64") != null);
}

test "segment27: lowering is deterministic across repeated expansions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "    vec V i64\n" ++
        "    v = V.new()\n" ++
        "    base = v.ptr()\n" ++
        "    x = v.get(base, 0)\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

// ---- Segment 28: struct field dot access ---------------------------------

test "segment28: field read lowers to the exact handwritten load" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64 }\n" ++
        "    p = P { x: 1 }\n" ++
        "    y = p.x\n");
    try std.testing.expectEqualStrings(
        "    p = stack_alloc 8\n" ++
        "    store p+0, 1 as i64\n" ++
        "    y = load p+0 as i64\n" ++
        "\n", got);
}

test "segment28: field write lowers to the exact handwritten store" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { x: 3, y: 4 }\n" ++
        "    p.y = 9\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    store p+8, 9 as i64\n") != null);
}

test "segment28: user rewrite expands byte-for-byte like the hand-written c05" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "// C05-SA2: stack-record construction plus field read and write-back.\n" ++
        "// Expected exit code: 7.\n" ++
        "struct P { x: i64, y: i64 }\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    let p = P { x: 3, y: 4 }\n" ++
        "    x = p.x\n" ++
        "    y = p.y\n" ++
        "    x2 = x + y\n" ++
        "    p.x = x2\n" ++
        "    r = p.x\n" ++
        "    return r\n");
    const want =
        "// C05-SA2: stack-record construction plus field read and write-back.\n" ++
        "// Expected exit code: 7.\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    p = stack_alloc 16\n" ++
        "    store p+0, 3 as i64\n" ++
        "    store p+8, 4 as i64\n" ++
        "    x = load p+0 as i64\n" ++
        "    y = load p+8 as i64\n" ++
        "    __sa2_e_0 = add x, y\n" ++
        "    x2 = __sa2_e_0\n" ++
        "    store p+0, x2 as i64\n" ++
        "    r = load p+0 as i64\n" ++
        "    return r\n" ++
        "\n";
    try std.testing.expectEqualStrings(want, got);
}

test "segment28: explicit let binding lowers identically to the bare form" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const decl = "struct P { x: i64 }\n";
    const bare = try expandForTest(a, decl ++ "    p = P { x: 1 }\n    y = p.x\n");
    const let_ = try expandForTest(a, decl ++ "    let p = P { x: 1 }\n    y = p.x\n");
    try std.testing.expectEqualStrings(bare, let_);
}

test "segment28: offsets come from declaration order, not field spelling" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { a: i64, b: i64, c: i64 }\n" ++
        "    p = P { b: 2 }\n" ++
        "    x = p.b\n" ++
        "    y = p.c\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = load p+8 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    y = load p+16 as i64\n") != null);
}

test "segment28: field write RHS reuses the expression layer and erases as i64" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64 }\n" ++
        "    p = P { x: 1 }\n" ++
        "    p.x = 1 + 2\n" ++
        "    p.x = 7 as i64\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = add 1, 2\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store p+0, __sa2_e_0 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store p+0, 7 as i64\n") != null);
}

test "segment28: one binding can be read and written repeatedly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P { x: i64 }\n" ++
        "    p = P { x: 1 }\n" ++
        "    a = p.x\n" ++
        "    b = p.x\n" ++
        "    p.x = a\n" ++
        "    c = p.x\n");
    try std.testing.expectEqual(std.mem.count(u8, got, "load p+0 as i64"), 3);
    try std.testing.expectEqual(std.mem.count(u8, got, "store p+0, a as i64"), 1);
}

test "segment28: undeclared receiver and unknown field are loud" {
    const cases = [_]struct { src: []const u8, err: anyerror }{
        .{ .src = "struct P { x: i64 }\n    q = call @f()\n    y = q.x\n", .err = error.StructFieldReceiverNotDeclared },
        .{ .src = "struct P { x: i64 }\n    q = call @f()\n    q.x = 3\n", .err = error.StructFieldReceiverNotDeclared },
        .{ .src = "struct P { x: i64 }\n    p = P { x: 1 }\n    y = p.z\n", .err = error.StructFieldUnknown },
        .{ .src = "struct P { x: i64 }\n    p = P { x: 1 }\n    p.z = 3\n", .err = error.StructFieldUnknown },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        try std.testing.expectError(c.err, expandForTest(arena.allocator(), c.src));
    }
}

test "segment28: chains and struct-typed fields are loud" {
    const a = std.heap.page_allocator;
    const chain_src =
        "struct I { a: i64 }\n" ++
        "struct O { h: I }\n" ++
        "    o = O { h: I { a: 1 } }\n";
    try std.testing.expectError(error.StructFieldChainUnsupported, expandForTest(a,
        chain_src ++ "    y = o.h.a\n"));
    try std.testing.expectError(error.StructFieldChainUnsupported, expandForTest(a,
        chain_src ++ "    o.h.a = 3\n"));
    try std.testing.expectError(error.StructFieldTypeNotReleased, expandForTest(a,
        chain_src ++ "    y = o.h\n"));
    try std.testing.expectError(error.StructFieldTypeNotReleased, expandForTest(a,
        chain_src ++ "    o.h = o.h\n"));
}

test "segment28: bad contexts are loud, never raw pass-through" {
    const a = std.heap.page_allocator;
    const decl =
        "struct P { x: i64 }\n" ++
        "    p = P { x: 1 }\n";
    try std.testing.expectError(error.StructFieldBadContext, expandForTest(a, decl ++ "    y = p.x + 1\n"));
    try std.testing.expectError(error.StructFieldBadContext, expandForTest(a, decl ++ "    y = call @f(p.x)\n"));
    try std.testing.expectError(error.StructFieldBadContext, expandForTest(a, decl ++ "    p.x += 1\n"));
    try std.testing.expectError(error.StructFieldBadContext, expandForTest(a,
        decl ++ "    if p.x {\n        return 1\n    }\n    return 0\n"));
}

test "segment28: bindings are block-scoped; outer bindings stay visible" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.StructFieldReceiverNotDeclared, expandForTest(a,
        "    c = 1\n" ++
        "    if c {\n" ++
        "        struct P { x: i64 }\n" ++
        "        p = P { x: 1 }\n" ++
        "    }\n" ++
        "    y = p.x\n"));
    const got = try expandForTest(a,
        "    struct P { x: i64 }\n" ++
        "    p = P { x: 1 }\n" ++
        "    c = 1\n" ++
        "    if c {\n" ++
        "        y = p.x\n" ++
        "    }\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "y = load p+0 as i64") != null);
}

test "segment28: string .len kept its own diagnostic beside struct sugar" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // An unbound `.len` still belongs to segment 25, not to struct fields.
    try std.testing.expectError(error.StringNotLiteralBound, expandForTest(a, "    y = q.len\n"));
    // A bound string receiver is still consumed by segment 25 even when a
    // struct declaration is present in the same file.
    const got = try expandForTest(a,
        "struct P { x: i64 }\n" ++
        "    s = \"abcd\"\n" ++
        "    n = s.len\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "n = load s+Slice_len as u64") != null);
}

test "segment28: lowering is deterministic across repeated expansions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "struct P { x: i64, y: i64 }\n" ++
        "    p = P { x: 1 + 2, y: 4 }\n" ++
        "    a = p.y\n" ++
        "    p.x = a\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

test "segment29: parameter annotation erases to ptr and lowers the loads" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const hand = try expandForTest(arena.allocator(),
        "@take(sl: ptr) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    n = load sl+Slice_len as u64\n" ++
            "    p = load sl+Slice_ptr as ptr\n" ++
            "    r0 = n as i64\n" ++
            "    r = r0 + 1\n" ++
            "    !sl\n" ++
            "    return r\n");
    const sugar = try expandForTest(arena.allocator(),
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    n = sl.len\n" ++
            "    p = sl.ptr\n" ++
            "    r0 = n as i64\n" ++
            "    r = r0 + 1\n" ++
            "    !sl\n" ++
            "    return r\n");
    try std.testing.expectEqualStrings(hand, sugar);
    try std.testing.expect(std.mem.indexOf(u8, sugar, "@take(sl: ptr) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, sugar, "@take(sl: string)") == null);
}

test "segment29: user block two equals the hand-written equivalent byte-for-byte" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // The hand-written oracle has the exact bytes of the committed c07
    // expansion (the generated `__sa2_` names cannot appear in .sa2 input).
    const hand =
        "@import \"sa_std/core/slice/slice.sa\"\n" ++
        "\n" ++
        "@take(sl: ptr) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    n = load sl+Slice_len as u64\n" ++
        "    p = load sl+Slice_ptr as ptr\n" ++
        "    r0 = n as i64\n" ++
        "    __sa2_e_0 = add r0, 1\n" ++
        "    r = __sa2_e_0\n" ++
        "    !sl\n" ++
        "    return r\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    @const __sa2_str_0 = utf8:\"abcd\"\n" ++
        "    sl = stack_alloc Slice_SIZE\n" ++
        "    __sa2_str_0_p = &__sa2_str_0\n" ++
        "    store sl+Slice_ptr, __sa2_str_0_p as ptr\n" ++
        "    store sl+Slice_len, 4 as u64\n" ++
        "    n = load sl+Slice_len as u64\n" ++
        "    ptr = load sl+Slice_ptr as ptr\n" ++
        "    r = call @take(sl)\n" ++
        "    return r\n" ++
        "\n";
    const sugar = try expandForTest(a,
        "@import \"sa_std/core/slice/slice.sa\"\n" ++
            "\n" ++
            "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    n = sl.len\n" ++
            "    p = sl.ptr\n" ++
            "    r0 = n as i64\n" ++
            "    r = r0 + 1\n" ++
            "    !sl\n" ++
            "    return r\n" ++
            "\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    sl = \"abcd\"\n" ++
            "    n = sl.len\n" ++
            "    ptr = sl.ptr\n" ++
            "    r = call @take(sl)\n" ++
            "    return r\n");
    try std.testing.expectEqualStrings(hand, sugar);
    try std.testing.expect(std.mem.indexOf(u8, sugar, "@const __sa2_str_0 = utf8:\"abcd\"\n") != null);
}

test "segment29: a whole-RHS copy stays provable, let and bare match" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bare = try expandForTest(a,
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    t = sl\n" ++
            "    n = t.len\n" ++
            "    return n\n");
    const let_form = try expandForTest(a,
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    let t = sl\n" ++
            "    n = t.len\n" ++
            "    return n\n");
    try std.testing.expectEqualStrings(bare, let_form);
    try std.testing.expect(std.mem.indexOf(u8, bare, "    t = sl\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, bare, "    n = load t+Slice_len as u64\n") != null);
}

test "segment29: chained copies and nested-block copies keep provability" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    t = sl\n" ++
            "    u = t\n" ++
            "    if c {\n" ++
            "        v = u\n" ++
            "        n = v.len\n" ++
            "    }\n" ++
            "    m = u.ptr\n" ++
            "    return m\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "n = load v+Slice_len as u64") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "m = load u+Slice_ptr as ptr") != null);
}

test "segment29: multiple annotations erase in place; & prefix binds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@take(sl: string, x: ptr, &other: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    t = sl\n" ++
            "    n = t.len\n" ++
            "    p = other.ptr\n" ++
            "    return n\n");
    try std.testing.expect(std.mem.indexOf(u8, got,
        "@take(sl: ptr, x: ptr, &other: ptr) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "n = load t+Slice_len as u64") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "p = load other+Slice_ptr as ptr") != null);
}

test "segment29: unannotated ptr parameter .len stays loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.StringNotLiteralBound, expandForTest(arena.allocator(),
        "@take(sl: ptr) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    n = sl.len\n" ++
            "    return n\n"));
}

test "segment29: unprovable binding .ptr stays loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.StringNotLiteralBound, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = call @f()\n" ++
            "    p = x.ptr\n" ++
            "    return 0\n"));
}

test "segment29: unknown string dot member is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.StringFieldUnknown, expandForTest(arena.allocator(),
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    n = sl.bytes\n" ++
            "    return n\n"));
}

test "segment29: writing a string dot member is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.StringFieldUnknown, expandForTest(arena.allocator(),
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    sl.bytes = 3\n" ++
            "    return 0\n"));
}

test "segment29: parameter bindings never leak into the next function" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.StringNotLiteralBound, expandForTest(arena.allocator(),
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    n = sl.len\n" ++
            "    return n\n" ++
            "\n" ++
            "@other(sl: ptr) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    n = sl.len\n" ++
            "    return n\n"));
}

test "segment29: literal bindings keep their segment-25 behavior" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    sl = \"abcd\"\n" ++
            "    n = sl.len\n" ++
            "    p = sl.ptr\n" ++
            "    r = call @take(sl)\n" ++
            "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "store sl+Slice_len, 4 as u64") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "n = load sl+Slice_len as u64") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "p = load sl+Slice_ptr as ptr") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "r = call @take(sl)") != null);
}

test "segment29: bad contexts on propagated receivers stay loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.StringLiteralBadContext, expandForTest(arena.allocator(),
        "@take(sl: string) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    t = sl\n" ++
            "    r = call @f(t.len)\n" ++
            "    return r\n"));
}

test "segment29: lowering is deterministic across repeated expansions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "@take(sl: string) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    t = sl\n" ++
        "    n = t.len\n" ++
        "    p = t.ptr\n" ++
        "    return n\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

// ---- Segment 30: function entry label default ----------------------------

test "segment30: missing entry label is inserted" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "    r = 5\n" ++
        "    return r\n");
    try std.testing.expectEqualStrings(
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    r = 5\n" ++
        "    return r\n" ++
        "\n", got);
}

test "segment30: no-label expansion equals hand-written L_ENTRY byte-for-byte" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const hand = try expandForTest(a,
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1 + 2\n" ++
        "    return x\n");
    const auto = try expandForTest(a,
        "@main() -> i32:\n" ++
        "    x = 1 + 2\n" ++
        "    return x\n");
    try std.testing.expectEqualStrings(hand, auto);
}

test "segment30: explicit L_ENTRY is not duplicated" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    r = 1\n" ++
        "    return r\n");
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, "L_ENTRY:")) { count += 1; };
    try std.testing.expectEqual(@as(usize, 1), count);
}

test "segment30: explicit other-name label is preserved, not duplicated" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_START:\n" ++
        "    r = 1\n" ++
        "    return r\n");
    try std.testing.expectEqualStrings(
        "@main() -> i32:\n" ++
        "L_START:\n" ++
        "    r = 1\n" ++
        "    return r\n" ++
        "\n", got);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_ENTRY") == null);
}

test "segment30: explicit label survives structured control flow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_BODY:\n" ++
        "    c = 1\n" ++
        "    if c {\n" ++
        "        return 1\n" ++
        "    }\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "L_BODY:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_ENTRY") == null);
}

test "segment30: each function is decided independently" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@a() -> i32:\n" ++
        "    x = 1\n" ++
        "    return x\n" ++
        "\n" ++
        "@b() -> i32:\n" ++
        "L_B:\n" ++
        "    y = 2\n" ++
        "    return y\n" ++
        "\n" ++
        "@c() -> i32:\n" ++
        "    z = 3\n" ++
        "    return z\n");
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, "L_ENTRY:")) { count += 1; };
    try std.testing.expectEqual(@as(usize, 2), count);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_B:") != null);
}

test "segment30: blanks and comments before an explicit label do not duplicate" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "\n" ++
        "// the entry\n" ++
        "L_ENTRY:\n" ++
        "    r = 1\n" ++
        "    return r\n");
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, "L_ENTRY:")) { count += 1; };
    try std.testing.expectEqual(@as(usize, 1), count);
}

test "segment30: label is placed before the first real body line" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "// leading note\n" ++
        "    r = 1\n" ++
        "    return r\n");
    const p_note = std.mem.indexOf(u8, got, "// leading note").?;
    const p_label = std.mem.indexOf(u8, got, "L_ENTRY:").?;
    const p_instr = std.mem.indexOf(u8, got, "r = 1").?;
    try std.testing.expect(p_note < p_label and p_label < p_instr);
}

test "segment30: empty body at EOF gets the entry label" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(), "@main() -> i32:\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "L_ENTRY:") != null);
}

test "segment30: empty body before another header is labelled too" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@a() -> i32:\n" ++
        "@b() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    r = 2\n" ++
        "    return r\n");
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, got, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, "L_ENTRY:")) { count += 1; };
    try std.testing.expectEqual(@as(usize, 2), count);
}

test "segment30: P-example shape without label matches hand-written" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const common =
        "struct P { x: i64, y: i64 }\n" ++
        "@main() -> i32:\n";
    const body =
        "    let p = P { x: 3, y: 4 }\n" ++
        "    x = p.x\n" ++
        "    p.x = x\n" ++
        "    return x\n";
    const hand = try expandForTest(a, common ++ "L_ENTRY:\n" ++ body);
    const auto = try expandForTest(a, common ++ body);
    try std.testing.expectEqualStrings(hand, auto);
}

test "segment30: string-parameter shape without label matches hand-written" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head =
        "@take(sl: string) -> i64:\n";
    const body =
        "    n = sl.len\n" ++
        "    p = sl.ptr\n" ++
        "    r0 = n as i64\n" ++
        "    r = r0 + 1\n" ++
        "    !sl\n" ++
        "    return r\n";
    const hand = try expandForTest(a, head ++ "L_ENTRY:\n" ++ body);
    const auto = try expandForTest(a, head ++ body);
    try std.testing.expectEqualStrings(hand, auto);
    try std.testing.expect(std.mem.indexOf(u8, auto, "@take(sl: ptr) -> i64:") != null);
}

test "segment30: expansion remains deterministic without a label" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "@main() -> i32:\n" ++
        "    t = 1 + 2 * 3\n" ++
        "    return t\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

test "segment30: reserved-prefix boundary is unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.ReservedPrefix, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    y = __sa2_e_0\n" ++
        "    return x\n"));
}

// ---- Segment 31: de-assembled calls and definitions ----------------------

test "segment31: expression call lowers to call @" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = f(x)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @f(x)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = f(x)\n") == null);
}

test "segment31: expression call equals hand-written call byte-for-byte" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head =
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    y = x + 2\n";
    const hand = try expandForTest(a, head ++ "    r = call @f(y)\n    return r\n");
    const sugar = try expandForTest(a, head ++ "    r = f(y)\n    return r\n");
    try std.testing.expectEqualStrings(hand, sugar);
}

test "segment31: callee declared after the call site still resolves" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = later(x)\n" ++
        "    return r\n" ++
        "\n" ++
        "@later(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @later(x)\n") != null);
}

test "segment31: bare call to a void function lowers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@log(x: i64) -> void:\n" ++
        "L_ENTRY:\n" ++
        "    return\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    log(x)\n" ++
        "    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    call @log(x)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    log(x)\n") == null);
}

test "segment31: unit return type also permits a bare call" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@log(x: i64) -> unit:\n" ++
        "L_ENTRY:\n" ++
        "    return\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    log(x)\n" ++
        "    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    call @log(x)\n") != null);
}

test "segment31: undeclared callee is a loud boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.CallTargetUndeclared, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = nosuch(x)\n" ++
        "    return r\n"));
}

test "segment31: bare call to a non-void function is a loud boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.CallResultDiscarded, expandForTest(arena.allocator(),
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    f(x)\n" ++
        "    return x\n"));
}

test "segment31: callee colliding with a variable name is a loud boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.CallNameAmbiguous, expandForTest(arena.allocator(),
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    f = 1\n" ++
        "    r = f(f)\n" ++
        "    return r\n"));
}

test "segment31: bare definition gets its @ restored" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "main() -> i32:\n" ++
        "    r = 5\n" ++
        "    return r\n");
    try std.testing.expectEqualStrings(
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    r = 5\n" ++
        "    return r\n" ++
        "\n", got);
}

test "segment31: bare definition equals hand-written @ definition byte-for-byte" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const body =
        "    x = 1 + 2\n" ++
        "    return x\n";
    const hand = try expandForTest(a, "@main() -> i32:\nL_ENTRY:\n" ++ body);
    const bare = try expandForTest(a, "main() -> i32:\n" ++ body);
    try std.testing.expectEqualStrings(hand, bare);
}

test "segment31: explicit @ and bare headers mix in one source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "g(x: i64) -> i64:\n" ++
        "L_BODY:\n" ++
        "    return x\n" ++
        "\n" ++
        "main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = g(x)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@f(x: i64) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "@g(x: i64) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "@main() -> i32:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_BODY:\n") != null);
}

test "segment31: string parameters in a bare header are erased" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "take(sl: string) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    n = sl.len\n" ++
        "    return n\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@take(sl: ptr) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    n = load sl+Slice_len as u64\n") != null);
}

test "segment31: explicit call @ and panic instruction pass through untouched" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = call @f(x)\n" ++
        "    panic(1301)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @f(x)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    panic(1301)\n") != null);
}

test "segment31: multi-argument call copies arguments verbatim" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@f(a: i64, b: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return a\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    a = 1\n" ++
        "    b = 2\n" ++
        "    r = f(a, b)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @f(a, b)\n") != null);
}

test "segment31: a declared function named like an SA instruction still lowers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@take(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = take(x)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @take(x)\n") != null);
}

test "segment31: user string example shape lowers every line" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@take(sl: string) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    n = sl.len\n" ++
        "    p = sl.ptr\n" ++
        "    r0 = n as i64\n" ++
        "    r = r0 + 1\n" ++
        "    !sl\n" ++
        "    return r\n" ++
        "\n" ++
        "main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    sl = \"abcd\"\n" ++
        "    n = sl.len\n" ++
        "    ptr = sl.ptr\n" ++
        "    r = take(sl)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@main() -> i32:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @take(sl)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "store sl+Slice_len, 4 as u64\n") != null);
}

test "segment31: call inside a structured block lowers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    c = 1\n" ++
        "    if c {\n" ++
        "        r = f(c)\n" ++
        "        return r\n" ++
        "    }\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "        r = call @f(c)\n") != null);
}

test "segment31: expansion is deterministic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "@f(x: i64) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    return x\n" ++
        "\n" ++
        "main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = f(x)\n" ++
        "    return r\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

// ---- segment 32 tests: embedded SA escape hatch --------------------------

test "segment32: @sa: body expands byte-for-byte to hand-written SA" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "@take(sl: string) -> i64:\n" ++
        "    @sa:\n" ++
        "        n = load sl+Slice_len as u64\n" ++
        "        p = load sl+Slice_ptr as ptr\n" ++
        "        r0 = n as i64\n" ++
        "        tmp = add r0, 1\n" ++
        "        r = tmp\n" ++
        "        !sl\n" ++
        "        return r\n";
    const expected =
        "@take(sl: ptr) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    n = load sl+Slice_len as u64\n" ++
        "    p = load sl+Slice_ptr as ptr\n" ++
        "    r0 = n as i64\n" ++
        "    tmp = add r0, 1\n" ++
        "    r = tmp\n" ++
        "    !sl\n" ++
        "    return r\n" ++
        "\n";
    try std.testing.expectEqualStrings(expected, try expandForTest(a, src));
}

test "segment32: block content is not parsed, substituted or lowered" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "const K = 7\n" ++
        "\n" ++
        "@f(x: i64) -> i64:\n" ++
        "    @sa:\n" ++
        "        r = x + K\n" ++
        "        return r\n");
    // infix `+` and the const name survive verbatim; phase-3 lowering and
    // const substitution never see these lines.
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = x + K\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, " = add ") == null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = x + 7\n") == null);
}

test "segment32: dedent preserves relative indentation inside the block" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@f(x: i64) -> i64:\n" ++
        "    @sa:\n" ++
        "        L_BODY:\n" ++
        "            r = x\n" ++
        "            return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "L_ENTRY:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    L_BODY:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "        r = x\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "        r = x\n        return r\n") != null);
}

test "segment32: a @sa: token inside a block is ordinary SA text" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@f(x: i64) -> i64:\n" ++
        "    @sa:\n" ++
        "        @sa:\n" ++
        "        return x\n");
    // Nesting is excluded by construction: the inner line is never parsed as
    // a second header, it is emitted verbatim for the SA checker to judge.
    try std.testing.expect(std.mem.indexOf(u8, got, "    @sa:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    return x\n") != null);
}

test "segment32: empty @sa: block is rejected loudly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.EmptySaBlock, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    @sa:\n" ++
        "    return x\n"));
}

test "segment32: @sa: in expression position is rejected loudly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.SaBlockNotStatement, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = @sa:\n" ++
        "        n = 2\n" ++
        "    return x\n"));
}

test "segment32: @sa: in a comment or string is not a boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    // @sa: mentioned in prose\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    // @sa: mentioned in prose\n") != null);
}

test "segment32: block at statement position inside an if arm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    c = 1\n" ++
        "    if c {\n" ++
        "        @sa:\n" ++
        "            n = 1\n" ++
        "            return n\n" ++
        "    }\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    n = 1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    return n\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "        n = 1\n") == null);
}

test "segment32: block content gets no phase-2 auto-! tracking" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main() -> i32:\n" ++
        "    @sa:\n" ++
        "        x = alloc 8\n" ++
        "        return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = alloc 8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "!x") == null);
}

// N3: `@sa:` auto-! suspension. `@sa:` is verbatim; phase-2 scope tracking
// does not enter it; names bound inside `@sa:` are NOT scope-tracked.
// Re-binding a name scope-tracked outside the block inside raw SA silently
// shadows it -> loud named `SaBlockNameNotTracked`. No semantic change;
// verbatim bytes unchanged; not fired when outer name `!`-consumed or inner
// name `!`-released inside. (R-2.)
test "N3 on-disk heredoc negative corpus" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = "src/sa2/test_corpus/n3";

    var buf: [256]u8 = undefined;

    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/empty_sa_block.sa2", .{root}), error.EmptySaBlock, "");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/sa_block_not_statement.sa2", .{root}), error.SaBlockNotStatement, "");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/sa_block_name_not_tracked.sa2", .{root}), error.SaBlockNameNotTracked, "");
}

test "N3: name bound inside @sa: is not scope-tracked (shadow) -> named" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diag = Diag{};
    const src =
        "@main() -> i32:\n" ++
        "    x = alloc 8\n" ++
        "    @sa:\n" ++
        "        x = alloc 8\n" ++
        "        store x+0, 1 as i64\n" ++
        "    return 0\n";
    _ = expandSource(a, src, &diag) catch |e| {
        try std.testing.expectEqual(error.SaBlockNameNotTracked, e);
        try std.testing.expect(diag.line_no > 0);
        return;
    };
    return error.TestExpectedError;
}

test "N3: @sa: content stays byte-verbatim; no auto-! inside" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main() -> i32:\n" ++
        "    @sa:\n" ++
        "        x = alloc 8\n" ++
        "        return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = alloc 8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "!x") == null);
}

test "N3: distinct inner name inside @sa: is not flagged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main() -> i32:\n" ++
        "    x = alloc 8\n" ++
        "    @sa:\n" ++
        "        y = alloc 8\n" ++
        "        !y\n" ++
        "    !x\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "y = alloc 8") != null);
}

test "N3: shadow not flagged when outer name !-consumed or inner !-released" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    _ = try expandForTest(a,
        "@main() -> i32:\n" ++
        "    x = alloc 8\n" ++
        "    !x\n" ++
        "    @sa:\n" ++
        "        x = alloc 8\n" ++
        "        !x\n" ++
        "    return 0\n");
    _ = try expandForTest(a,
        "@main() -> i32:\n" ++
        "    x = alloc 8\n" ++
        "    @sa:\n" ++
        "        x = alloc 8\n" ++
        "        !x\n" ++
        "    return 0\n");
}

test "segment32: mixed file lowers sugar while the block stays verbatim" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@take(sl: string) -> i64:\n" ++
        "    @sa:\n" ++
        "        n = load sl+Slice_len as u64\n" ++
        "        r0 = n as i64\n" ++
        "        tmp = add r0, 1\n" ++
        "        r = tmp\n" ++
        "        !sl\n" ++
        "        return r\n" ++
        "\n" ++
        "main() -> i32:\n" ++
        "    sl = \"abcd\"\n" ++
        "    n = sl.len\n" ++
        "    r = take(sl)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@take(sl: ptr) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    tmp = add r0, 1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "@main() -> i32:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @take(sl)\n") != null);
}

test "segment32: header at column zero needs no dedent" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@take(x: i64) -> i64:\n" ++
        "@sa:\n" ++
        "    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@take(x: i64) -> i64:\nL_ENTRY:\n    return x\n") != null);
}

test "segment32: expansion is deterministic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "@f(x: i64) -> i64:\n" ++
        "    @sa:\n" ++
        "        return x\n" ++
        "\n" ++
        "main() -> i32:\n" ++
        "    x = 1\n" ++
        "    r = f(x)\n" ++
        "    return r\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
}

// ---- Segment 34: inline condition expressions in while / for headers -----
//
// The condition class is shared with `if` through expandCondition. A loop
// evaluates the expression at the entry (the cond label) and the back-edge
// jumps back to that same label, so the expression is re-evaluated once per
// iteration exactly where the old hand-written `more = <expr>` recomputation
// sat. The legacy single-identifier header takes the zero-prelude path and is
// byte-for-byte unchanged.

test "segment34: for header accepts the same inline expression class as if" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "L_ENTRY:\n" ++
        "    for a > 5 {\n" ++
        "        return 1\n" ++
        "    }\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    __sa2_e_0 = sgt a, 5\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    br __sa2_e_0 -> L_SA2_loop_0_body, L_SA2_loop_0_end") != null);
}

test "segment34: inline loop condition is lowered at entry and re-evaluated at the back-edge" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "L_ENTRY:\n" ++
        "    while i < 5 {\n" ++
        "        i = i + 1\n" ++
        "    }\n" ++
        "    return 0\n");
    const cmp_line = "    __sa2_e_0 = slt i, 5\n";
    const p_label = std.mem.indexOf(u8, got, "L_SA2_loop_0_cond:\n").?;
    const p_cmp = std.mem.indexOf(u8, got, cmp_line).?;
    const p_br = std.mem.indexOf(u8, got, "    br __sa2_e_0 -> L_SA2_loop_0_body, L_SA2_loop_0_end\n").?;
    const p_jmp = std.mem.indexOf(u8, got, "    jmp L_SA2_loop_0_cond\n").?;
    try std.testing.expect(p_label < p_cmp and p_cmp < p_br and p_br < p_jmp);
    // The expression instruction is emitted once; each back-edge reaches it
    // through the jump to the cond label (matching the manual `more` pattern).
    try std.testing.expect(std.mem.indexOf(u8, got[p_cmp + cmp_line.len ..], cmp_line) == null);
}

test "segment34: a form the if header rejects is rejected by while and for too" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const forms = [_][]const u8{
        "L_ENTRY:\n    if sle i, 5 {\n        return 1\n    }\n",
        "L_ENTRY:\n    while sle i, 5 {\n        return 1\n    }\n",
        "L_ENTRY:\n    for sle i, 5 {\n        return 1\n    }\n",
    };
    for (forms) |src| {
        var lines_list = std.array_list.Managed([]const u8).init(a);
        var split = std.mem.splitScalar(u8, src, '\n');
        while (split.next()) |line| try lines_list.append(line);
        var ctx = Ctx{};
        var idx: usize = 0;
        try std.testing.expectError(error.BadCondition, parseBlock(a, lines_list.items, &idx, &ctx, false));
    }
}

test "segment34: legacy single-identifier loop condition keeps its exact expansion" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "L_ENTRY:\n" ++
        "    while more {\n" ++
        "        return 1\n" ++
        "    }\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_loop_0_cond:\n    br more -> L_SA2_loop_0_body, L_SA2_loop_0_end\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "__sa2_e_") == null);
}

// ---- Segment 33: fixed-length buffer + index access ----------------------

test "segment33: declaration emits allocation plus per-slot zero stores" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data u8 3\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got,
        "    data = stack_alloc 3\n" ++
        "    store data+0, 0 as u8\n" ++
        "    store data+1, 0 as u8\n" ++
        "    store data+2, 0 as u8\n") != null);
}

test "segment33: raw declaration emits only the allocation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 5 raw\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    data = stack_alloc 40\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "store data+") == null);
}

test "segment33: literal index read and write use direct offsets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 3 raw\n" ++
        "    data[1] = 7\n" ++
        "    x = data[2]\n" ++
        "    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    store data+8, 7 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = load data+16 as i64\n") != null);
}

test "segment33: c03 sugar expands byte-for-byte like the hand-written file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "// C03-SA2: for-loop accumulation over an in-memory array (sum 1..5 = 15).\n" ++
        "// Expected exit code: 15.\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 5 raw\n" ++
        "    data[0] = 1\n" ++
        "    data[1] = 2\n" ++
        "    data[2] = 3\n" ++
        "    data[3] = 4\n" ++
        "    data[4] = 5\n" ++
        "    sum = 0\n" ++
        "    i = 0\n" ++
        "    more = i < 5\n" ++
        "    for more {\n" ++
        "        v = data[i]\n" ++
        "        sum = sum + v\n" ++
        "        i = i + 1\n" ++
        "        more = i < 5\n" ++
        "    }\n" ++
        "    return sum\n");
    const want =
        "// C03-SA2: for-loop accumulation over an in-memory array (sum 1..5 = 15).\n" ++
        "// Expected exit code: 15.\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    data = stack_alloc 40\n" ++
        "    store data+0, 1 as i64\n" ++
        "    store data+8, 2 as i64\n" ++
        "    store data+16, 3 as i64\n" ++
        "    store data+24, 4 as i64\n" ++
        "    store data+32, 5 as i64\n" ++
        "    sum = 0\n" ++
        "    i = 0\n" ++
        "    __sa2_e_0 = slt i, 5\n" ++
        "    more = __sa2_e_0\n" ++
        "L_SA2_loop_0_cond:\n" ++
        "    br more -> L_SA2_loop_0_body, L_SA2_loop_0_end\n" ++
        "L_SA2_loop_0_body:\n" ++
        "        __sa2_e_1 = mul i, 8\n" ++
        "        off = __sa2_e_1\n" ++
        "        addr = ptr_add data, off\n" ++
        "        v = load addr+0 as i64\n" ++
        "        __sa2_e_2 = add sum, v\n" ++
        "        sum = __sa2_e_2\n" ++
        "        __sa2_e_3 = add i, 1\n" ++
        "        i = __sa2_e_3\n" ++
        "        __sa2_e_4 = slt i, 5\n" ++
        "        more = __sa2_e_4\n" ++
        "    jmp L_SA2_loop_0_cond\n" ++
        "L_SA2_loop_0_end:\n" ++
        "    return sum\n\n";
    try std.testing.expectEqualStrings(want, got);
}

test "segment33: c09 sugar expands byte-for-byte like the hand-written file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "// C09-SA2: buffer pointer arithmetic, element-by-element sum (1+2+3+4 = 10).\n" ++
        "// Expected exit code: 10.\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data u8 4 raw\n" ++
        "    data[0] = 1\n" ++
        "    data[1] = 2\n" ++
        "    data[2] = 3\n" ++
        "    data[3] = 4\n" ++
        "    s = 0\n" ++
        "    i = 0\n" ++
        "    more = i < 4\n" ++
        "    while more {\n" ++
        "        v = data[i]\n" ++
        "        s = s + v\n" ++
        "        i = i + 1\n" ++
        "        more = i < 4\n" ++
        "    }\n" ++
        "    return s\n");
    const want =
        "// C09-SA2: buffer pointer arithmetic, element-by-element sum (1+2+3+4 = 10).\n" ++
        "// Expected exit code: 10.\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    data = stack_alloc 4\n" ++
        "    store data+0, 1 as u8\n" ++
        "    store data+1, 2 as u8\n" ++
        "    store data+2, 3 as u8\n" ++
        "    store data+3, 4 as u8\n" ++
        "    s = 0\n" ++
        "    i = 0\n" ++
        "    __sa2_e_0 = slt i, 4\n" ++
        "    more = __sa2_e_0\n" ++
        "L_SA2_loop_0_cond:\n" ++
        "    br more -> L_SA2_loop_0_body, L_SA2_loop_0_end\n" ++
        "L_SA2_loop_0_body:\n" ++
        "        addr = ptr_add data, i\n" ++
        "        v = load addr+0 as u8\n" ++
        "        __sa2_e_1 = add s, v\n" ++
        "        s = __sa2_e_1\n" ++
        "        __sa2_e_2 = add i, 1\n" ++
        "        i = __sa2_e_2\n" ++
        "        __sa2_e_3 = slt i, 4\n" ++
        "        more = __sa2_e_3\n" ++
        "    jmp L_SA2_loop_0_cond\n" ++
        "L_SA2_loop_0_end:\n" ++
        "    return s\n\n";
    try std.testing.expectEqualStrings(want, got);
}

test "segment33: variable index write uses off/addr/store and raw expression value" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 2 raw\n" ++
        "    i = 1\n" ++
        "    v = 3\n" ++
        "    data[i] = v + 1\n" ++
        "    return v\n");
    try std.testing.expect(std.mem.indexOf(u8, got,
        "    __sa2_e_0 = mul i, 8\n" ++
        "    off = __sa2_e_0\n" ++
        "    addr = ptr_add data, off\n" ++
        "    __sa2_e_1 = add v, 1\n" ++
        "    store addr+0, __sa2_e_1 as i64\n") != null);
}

test "segment33: width-1 variable index skips the off line" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data u8 2 raw\n" ++
        "    i = 1\n" ++
        "    data[i] = 9\n" ++
        "    x = data[i]\n" ++
        "    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    addr = ptr_add data, i\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store addr+0, 9 as u8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = load addr+0 as u8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "off =") == null);
}

test "segment33: bindings are block-scoped and shadow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 2 raw\n" ++
        "    data[0] = 1\n" ++
        "    c = 1\n" ++
        "    if c {\n" ++
        "        buf data u8 2 raw\n" ++
        "        x = data[0]\n" ++
        "        return x\n" ++
        "    }\n" ++
        "    y = data[0]\n" ++
        "    return y\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "        x = load data+0 as u8\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    y = load data+0 as i64\n") != null);
}

test "segment33: undeclared index receiver is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.BufUndeclaredReceiver, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    i = 0\n" ++
        "    x = data[i]\n" ++
        "    return x\n"));
}

test "segment33: non-buffer binding index is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.BufNotBufferBinding, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    data = stack_alloc 40\n" ++
        "    i = 0\n" ++
        "    x = data[i]\n" ++
        "    return x\n"));
}

test "segment33: missing type and length are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.BufMissingType, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data\n" ++
        "    return 0\n"));
    try std.testing.expectError(error.BufMissingLen, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64\n" ++
        "    return 0\n"));
}

test "segment33: mixed and malformed index contexts are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.BufIndexBadContext, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 2 raw\n" ++
        "    i = 0\n" ++
        "    x = 1 + data[i]\n" ++
        "    return x\n"));
    try std.testing.expectError(error.BufIndexMalformed, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 2 raw\n" ++
        "    x = data[i + 1]\n" ++
        "    return x\n"));
}

test "segment33: redefinition and unsupported element types are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.BufRedefinition, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 2\n" ++
        "    buf data u8 2\n" ++
        "    return 0\n"));
    try std.testing.expectError(error.BufElemTypeUnsupported, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data ptr 2\n" ++
        "    return 0\n"));
}

test "segment33: protocol-name collision is loud, no silent clobber" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.BufIndexTempCollision, expandForTest(arena.allocator(),
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf data i64 2 raw\n" ++
        "    i = 0\n" ++
        "    off = 0\n" ++
        "    x = data[i]\n" ++
        "    return x\n"));
}

test "segment33: buf register and macro directive lines stay verbatim" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "[MACRO] MAP_NEW %out\n" ++
        "[END_MACRO]\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    buf = alloc 8\n" ++
        "    ^buf\n" ++
        "    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "[MACRO] MAP_NEW %out\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    buf = alloc 8\n") != null);
}

test "segment33: expansion is deterministic and keeps scope-exit auto-!" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "@main() -> i32:\n" ++
        "    buf data u8 1\n" ++
        "    data[0] = 4\n" ++
        "    x = data[0]\n" ++
        "    return x\n";
    const one = try expandForTest(a, src);
    const two = try expandForTest(a, src);
    try std.testing.expectEqualStrings(one, two);
    try std.testing.expect(std.mem.indexOf(u8, one, "    !data") == null);
}

// ---- Segment 36: imported + provable-fnptr call sugar --------------------

fn expandForTestWithImports(allocator: std.mem.Allocator, source: []const u8, sai: []const []const u8) ![]const u8 {
    return (try expandSourceWithImports(allocator, source, null, .{ .sai = sai })).text;
}

test "segment36: imported complete signature lowers to the byte-identical call @" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{"@extern add_one(x: i64) -> i64\n"};
    const sugar =
        "@import \"sig.sai\"\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = add_one(x)\n" ++
        "    return r\n";
    const hand =
        "@import \"sig.sai\"\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    x = 1\n" ++
        "    r = call @add_one(x)\n" ++
        "    return r\n";
    const got = try expandForTestWithImports(a, sugar, &sai);
    const want = try expandForTestWithImports(a, hand, &sai);
    try std.testing.expectEqualStrings(want, got);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @add_one(x)\n") != null);
}

test "segment36: imported void signature allows a bare call" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{"@extern emit(msg: ptr, len: u64) -> void\n"};
    const got = try expandForTestWithImports(a,
        "@import \"sig.sai\"\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    emit(x, 1)\n" ++
            "    return x\n", &sai);
    try std.testing.expect(std.mem.indexOf(u8, got, "    call @emit(x, 1)\n") != null);
}

test "segment36: an incomplete imported signature is a loud, named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{"@extern half(x)\n"};
    var diag = Diag{};
    _ = expandSourceWithImports(a,
        "@import \"sig.sai\"\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    r = half(x)\n" ++
            "    return r\n", &diag, .{ .sai = &sai }) catch |err| {
        try std.testing.expect(err == error.ImportSignatureIncomplete);
        try std.testing.expectEqualStrings("half", diag.name());
        try std.testing.expectEqual(@as(usize, 5), diag.line_no);
        return;
    };
    return error.TestExpectedError;
}

test "segment36: a call to an unimported name is loud and names it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{"@extern add_one(x: i64) -> i64\n"};
    var diag = Diag{};
    _ = expandSourceWithImports(a,
        "@import \"sig.sai\"\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    r = nosuch(x)\n" ++
            "    return r\n", &diag, .{ .sai = &sai }) catch |err| {
        try std.testing.expect(err == error.CallTargetUndeclared);
        try std.testing.expectEqualStrings("nosuch", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment36: fnptr parameter annotation erases to ptr and lowers to call_indirect" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main(cb: fnptr) -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    r = cb(x)\n" ++
            "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@main(cb: ptr) -> i32:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call_indirect cb(x)\n") != null);
}

test "segment36: a whole-RHS copy of a fnptr stays provable" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main(cb: fnptr) -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    let g = cb\n" ++
            "    x = 1\n" ++
            "    r = g(x)\n" ++
            "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    g = cb\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call_indirect g(x)\n") != null);
}

test "segment36: a vtable slot load is a provable fnptr binding" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@const VT = vtable { call = @impl }\n" ++
            "\n" ++
            "@impl(x: i64) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    return x\n" ++
            "\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    t = &VT\n" ++
            "    fp = load t+0 as ptr\n" ++
            "    r = fp(1 as i64)\n" ++
            "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    t = &VT\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    fp = load t+0 as ptr\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call_indirect fp(1 as i64)\n") != null);
}

test "segment36: an unprovable binding is rejected without guessing" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diag = Diag{};
    _ = expandSource(a,
        "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    let f = 1\n" ++
            "    r = f(1)\n" ++
            "    return r\n", &diag) catch |err| {
        try std.testing.expect(err == error.FnptrNotProvable);
        try std.testing.expectEqualStrings("f", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment36: a bare fnptr call is rejected (return type is unprovable)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.FnptrResultDiscarded, expandForTest(a,
        "@main(cb: fnptr) -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    cb(x)\n" ++
            "    return x\n"));
}

test "segment36: @sa: verbatim block keeps call_indirect byte-for-byte" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "@main(cb: fnptr) -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    @sa:\n" ++
            "        r = call_indirect cb(x)\n" ++
            "        call @emit(x, 1)\n" ++
            "    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call_indirect cb(x)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    call @emit(x, 1)\n") != null);
}

test "segment36: explicit call forms pass through untouched" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{"@extern add_one(x: i64) -> i64\n"};
    const got = try expandForTestWithImports(a,
        "@import \"sig.sai\"\n" ++
            "@main(cb: fnptr) -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    r = call @add_one(x)\n" ++
            "    call_indirect cb(x)\n" ++
            "    return r\n", &sai);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @add_one(x)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    call_indirect cb(x)\n") != null);
}

test "segment36: a forwarder's incomplete extern is upgraded by the complete one" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{
        "@extern add_one(x)\n",
        "@extern add_one(x: i64) -> i64\n",
    };
    const got = try expandForTestWithImports(a,
        "@import \"sig.sai\"\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    r = add_one(x)\n" ++
            "    return r\n", &sai);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @add_one(x)\n") != null);
}

test "segment36: a source-declared function wins over an imported same name" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{"@extern add_one(x: i64) -> i64\n"};
    const got = try expandForTestWithImports(a,
        "@import \"sig.sai\"\n" ++
            "@add_one(x: i64) -> i64:\n" ++
            "L_ENTRY:\n" ++
            "    return x\n" ++
            "\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    r = add_one(x)\n" ++
            "    return r\n", &sai);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @add_one(x)\n") != null);
}

test "segment36: expansion is deterministic with imports and fnptr bindings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sai = [_][]const u8{"@extern add_one(x: i64) -> i64\n"};
    const src =
        "@import \"sig.sai\"\n" ++
            "@main(cb: fnptr) -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    x = 1\n" ++
            "    r = add_one(x)\n" ++
            "    v = cb(x)\n" ++
            "    return r\n";
    const one = try expandForTestWithImports(a, src, &sai);
    const two = try expandForTestWithImports(a, src, &sai);
    try std.testing.expectEqualStrings(one, two);
}

test "segment36: a non-vtable borrow does not make a provable fnptr" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.FnptrNotProvable, expandForTest(a,
        "@const DATA = utf8:\"abcd\"\n" ++
            "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    t = &DATA\n" ++
            "    fp = load t+0 as ptr\n" ++
            "    r = fp(1 as i64)\n" ++
            "    return r\n"));
}

test "segment38: enum declaration emits nothing and one-payload construction matches hand-written" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum Shape {\n" ++
        "    Circle(r: i64),\n" ++
        "    Square(s: i64),\n" ++
        "}\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = Shape.Square(6)\n" ++
        "    return v\n");
    try std.testing.expectEqualStrings(
        "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    v = stack_alloc 16\n" ++
            "    store v+0, 1 as i64\n" ++
            "    store v+8, 6 as i64\n" ++
            "    return v\n" ++ "\n",
        got,
    );
}

test "segment38: tag is the declaration index of the variant" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum E {\n" ++
        "    A(x: i64),\n" ++
        "    B(x: i64),\n" ++
        "}\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.B(3)\n" ++
        "    return v\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "store v+0, 1 as i64\n") != null);
}

test "segment38: unused wide slots get a deterministic zero store" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum E {\n" ++
        "    A(x: i64),\n" ++
        "    B(x: i64, p: ptr),\n" ++
        "}\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.A(5)\n" ++
        "    return v\n");
    try std.testing.expectEqualStrings(
        "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    v = stack_alloc 24\n" ++
            "    store v+0, 0 as i64\n" ++
            "    store v+8, 5 as i64\n" ++
            "    store v+16, 0 as i64\n" ++
            "    return v\n" ++ "\n",
        got,
    );
}

test "segment38: tag and payload reads go through struct dot-access lowering" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum E {\n" ++
        "    A(x: i64),\n" ++
        "    B(x: i64, p: ptr),\n" ++
        "}\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.B(6, mem)\n" ++
        "    t = v.tag\n" ++
        "    x = v.x\n" ++
        "    p = v.p\n" ++
        "    return t\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    v = stack_alloc 24\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store v+16, mem as ptr\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    t = load v+0 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    x = load v+8 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    p = load v+16 as ptr\n") != null);
}

test "segment38: never declared enum is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diag = Diag{};
    _ = expandSource(a,
        "@main() -> i32:\nL_ENTRY:\n    v = Nope.A(1)\n    return v\n", &diag) catch |err| {
        try std.testing.expectEqual(error.EnumUndeclared, err);
        try std.testing.expectEqualStrings("Nope", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment38: unknown variant is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diag = Diag{};
    _ = expandSource(a,
        "enum E { A(x: i64) }\n@main() -> i32:\nL_ENTRY:\n    v = E.B(1)\n    return v\n", &diag) catch |err| {
        try std.testing.expectEqual(error.EnumVariantUnknown, err);
        try std.testing.expectEqualStrings("B", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment38: wrong payload arity is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diag = Diag{};
    _ = expandSource(a,
        "enum E { A(x: i64, p: ptr) }\n@main() -> i32:\nL_ENTRY:\n    v = E.A(1)\n    return v\n", &diag) catch |err| {
        try std.testing.expectEqual(error.EnumPayloadArity, err);
        try std.testing.expectEqualStrings("A", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment38: a declared-but-not-visible enum is refused as unprovable" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diag = Diag{};
    _ = expandSource(a,
        "@main() -> i32:\nL_ENTRY:\n    v = E.A(1)\n    return v\nenum E { A(x: i64) }\n", &diag) catch |err| {
        try std.testing.expectEqual(error.EnumNotProvable, err);
        try std.testing.expectEqualStrings("E", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment38: duplicate variant and unsupported payload type are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.EnumDuplicateVariant, expandForTest(a,
        "enum E { A(x: i64), A(y: i64) }\n@main() -> i32:\nL_ENTRY:\n    return 0\n"));
    try std.testing.expectError(error.EnumPayloadTypeUnsupported, expandForTest(a,
        "enum E { A(x: i32) }\n@main() -> i32:\nL_ENTRY:\n    return 0\n"));
}

test "segment38: construction is only released as a whole assignment RHS" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.EnumConstructionBadContext, expandForTest(a,
        "enum E { A(x: i64) }\n@main() -> i32:\nL_ENTRY:\n    v = call @f(E.A(1))\n    return v\n"));
}

test "segment38: ordinary struct ptr field read stays unreleased" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.StructFieldTypeUnsupported, expandForTest(a,
        "struct P { p: ptr }\n@main() -> i32:\nL_ENTRY:\n    s = P { p: 0 }\n    q = s.p\n    return q\n"));
}

test "segment38: expansion is deterministic and version is v16" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "enum E { A(x: i64), B(x: i64, p: ptr) }\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.B(3, mem)\n" ++
        "    t = v.tag\n" ++
        "    return t\n";
    try std.testing.expectEqualStrings(try expandForTest(a, src), try expandForTest(a, src));
    try std.testing.expectEqualStrings("sa2-expand-v25", expander_version);
}

// ---- Segment 39: match on declared enums ---------------------------------

test "segment39: two-variant match lowers byte-identically to hand-written SA" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum E { A(x: i64), B(y: i64) }\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.B(6)\n" ++
        "    match v {\n" ++
        "        A(a) {\n" ++
        "            return a\n" ++
        "        }\n" ++
        "        B(b) {\n" ++
        "            return b\n" ++
        "        }\n" ++
        "    }\n");
    try std.testing.expectEqualStrings(
        "@main() -> i32:\n" ++
            "L_ENTRY:\n" ++
            "    v = stack_alloc 16\n" ++
            "    store v+0, 1 as i64\n" ++
            "    store v+8, 6 as i64\n" ++
            "    __sa2_m_0_tag = load v+0 as i64\n" ++
            "    __sa2_m_0_c0 = eq __sa2_m_0_tag, 0\n" ++
            "    br __sa2_m_0_c0 -> L_SA2_then_0, L_SA2_else_0\n" ++
            "L_SA2_then_0:\n" ++
            "            a = load v+8 as i64\n" ++
            "            return a\n" ++
            "L_SA2_else_0:\n" ++
            "    __sa2_m_0_c1 = eq __sa2_m_0_tag, 1\n" ++
            "    br __sa2_m_0_c1 -> L_SA2_then_1, L_SA2_else_1\n" ++
            "L_SA2_then_1:\n" ++
            "            b = load v+8 as i64\n" ++
            "            return b\n" ++
            "L_SA2_else_1:\n" ++
            "            panic(32)\n" ++ "\n",
        got,
    );
}

test "segment39: a wildcard arm replaces the unreachable panic else" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum E { A(x: i64), B(y: i64) }\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.A(1)\n" ++
        "    match v {\n" ++
        "        A(x) {\n" ++
        "            return x\n" ++
        "        }\n" ++
        "        _ {\n" ++
        "            return 42\n" ++
        "        }\n" ++
        "    }\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_else_0:\n            return 42\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "panic") == null);
    try std.testing.expect(std.mem.indexOf(u8, got, "__sa2_m_0_c1") == null);
}

test "segment39: nested if and early return inside an arm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum E { A(x: i64), B(y: i64) }\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.A(5)\n" ++
        "    match v {\n" ++
        "        A(x) {\n" ++
        "            if x > 3 {\n" ++
        "                return x\n" ++
        "            }\n" ++
        "            return 0\n" ++
        "        }\n" ++
        "        B(y) {\n" ++
        "            return y\n" ++
        "        }\n" ++
        "    }\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "br __sa2_e_0 -> L_SA2_then_1, L_SA2_end_1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_end_1:\n") != null);
}

test "segment39: a Vec binding in an arm is auto-! at scope exit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try expandForTest(a,
        "enum E { A(x: i64), B(y: i64) }\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.A(1)\n" ++
        "    vec V i64\n" ++
        "    match v {\n" ++
        "        A(x) {\n" ++
        "            xs = V.new()\n" ++
        "            return x\n" ++
        "        }\n" ++
        "        B(y) {\n" ++
        "            return y\n" ++
        "        }\n" ++
        "    }\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "            xs = call @sa_vec_new()\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "            !xs\n            return x\n") != null);
}

fn expectMatchErr(a: std.mem.Allocator, src: []const u8, err: anyerror, name: []const u8) !void {
    var diag = Diag{};
    _ = expandSource(a, src, &diag) catch |e| {
        try std.testing.expectEqual(err, e);
        try std.testing.expectEqualStrings(name, diag.name());
        try std.testing.expect(diag.line_no > 0);
        return;
    };
    return error.TestExpectedError;
}

test "segment39: unknown variant is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectMatchErr(arena.allocator(),
        "enum E { A(x: i64), B(y: i64) }\n@main() -> i32:\nL_ENTRY:\n" ++
        "    v = E.A(1)\n    match v {\n        C(c) {\n            return c\n        }\n    }\n",
        error.MatchVariantUnknown, "C");
}

test "segment39: duplicate variant is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectMatchErr(arena.allocator(),
        "enum E { A(x: i64), B(y: i64) }\n@main() -> i32:\nL_ENTRY:\n" ++
        "    v = E.A(1)\n    match v {\n" ++
        "        A(a) {\n            return a\n        }\n" ++
        "        A(a2) {\n            return a2\n        }\n    }\n",
        error.MatchDuplicateVariant, "A");
}

test "segment39: wrong binding count is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectMatchErr(arena.allocator(),
        "enum E { A(x: i64), B(y: i64) }\n@main() -> i32:\nL_ENTRY:\n" ++
        "    v = E.A(1)\n    match v {\n        A(a, b) {\n            return a\n        }\n    }\n",
        error.MatchBindingArity, "A");
}

test "segment39: an ordinary integer subject is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectMatchErr(arena.allocator(),
        "enum E { A(x: i64) }\n@main() -> i32:\nL_ENTRY:\n" ++
        "    n = add 1, 2\n    match n {\n        A(a) {\n            return a\n        }\n    }\n",
        error.MatchSubjectNotEnum, "n");
}

test "segment39: an undeclared subject is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectMatchErr(arena.allocator(),
        "@main() -> i32:\nL_ENTRY:\n" ++
        "    match q {\n        A(a) {\n            return a\n        }\n    }\n",
        error.MatchSubjectNotEnum, "q");
}

test "segment39: a non-exhaustive match names every missing variant" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectMatchErr(arena.allocator(),
        "enum E { A(x: i64), B(y: i64), C(z: i64) }\n@main() -> i32:\nL_ENTRY:\n" ++
        "    v = E.A(1)\n    match v {\n        A(a) {\n            return a\n        }\n    }\n",
        error.MatchIncomplete, "B,C");
}

test "segment39: expansion is deterministic and version is v16" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        "enum E { A(x: i64), B(x: i64, p: ptr) }\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    v = E.B(3, mem)\n" ++
        "    match v {\n" ++
        "        B(x, p) {\n" ++
        "            !p\n" ++
        "            return x\n" ++
        "        }\n" ++
        "        _ {\n" ++
        "            return 0\n" ++
        "        }\n" ++
        "    }\n";
    try std.testing.expectEqualStrings(try expandForTest(a, src), try expandForTest(a, src));
    try std.testing.expectEqualStrings("sa2-expand-v25", expander_version);
}

// ---- Segment 40: Result and ? sugar ---------------------------------------

fn expectResultErr(a: std.mem.Allocator, src: []const u8, err: anyerror, name: []const u8) !void {
    var diag = Diag{};
    _ = expandSource(a, src, &diag) catch |e| {
        try std.testing.expectEqual(err, e);
        try std.testing.expectEqualStrings(name, diag.name());
        try std.testing.expect(diag.line_no > 0);
        return;
    };
    return error.TestExpectedError;
}

test "segment40: ? lowers byte-identically to the hand-written match form" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const qsrc =
        "@helper() -> Result(i64):\nL_ENTRY:\n" ++
        "    r = Ok(7)\n" ++
        "    x = r?\n" ++
        "    return x\n";
    const msrc =
        "@helper() -> Result(i64):\nL_ENTRY:\n" ++
        "    r = Ok(7)\n" ++
        "    match r {\n" ++
        "        Ok(x) {\n" ++
        "        }\n" ++
        "        Err(sa2_rq_0_err) {\n" ++
        "            return sa2_rq_0_err\n" ++
        "        }\n" ++
        "    }\n" ++
        "    return x\n";
    try std.testing.expectEqualStrings(try expandForTest(a, qsrc), try expandForTest(a, msrc));
}

test "segment40: Result uses the segment-38 two-slot layout and annotation is erased" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@helper() -> Result(i64):\nL_ENTRY:\n" ++
        "    r = Ok(7)\n    x = r?\n    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@helper() -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = stack_alloc 16\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store r+0, 0 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store r+8, 7 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "            x = load r+8 as i64\n") != null);
}

test "segment40: Err returns its payload early" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@helper() -> Result(i64):\nL_ENTRY:\n" ++
        "    r = Err(36)\n    x = r?\n    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    store r+0, 1 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "            return sa2_rq_0_err\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "L_SA2_end_0:\n") != null);
}

test "segment40: ? outside a Result function is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> i32:\nL_ENTRY:\n    n = 5\n    x = n?\n    return x\n",
        error.QuestionOutsideResultFn, "x");
}

test "segment40: ? on a non-Result binding is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    n = 5\n    x = n?\n    return x\n",
        error.QuestionSubjectNotResult, "n");
}

test "segment40: mismatched Ok payload is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    r = Ok(5 as ptr)\n    return r\n",
        error.ResultPayloadTypeMismatch, "Ok");
}

fn expectDiskNamedErr(a: std.mem.Allocator, rel_path: []const u8, err: anyerror, name: []const u8) !void {
    const source = try readFile(a, rel_path);
    var diag = Diag{};
    _ = expandSource(a, source, &diag) catch |e| {
        try std.testing.expectEqual(err, e);
        try std.testing.expectEqualStrings(name, diag.name());
        try std.testing.expect(diag.line_no > 0);
        try std.testing.expect(diag.msg.len != 0);
        return;
    };
    return error.TestExpectedError;
}

test "N2a on-disk heredoc negative corpus" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = "src/sa2/test_corpus/n2a";

    var buf: [256]u8 = undefined;

    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/return_ok.sa2", .{root}), error.ResultReturnNotPayload, "Ok");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/return_err.sa2", .{root}), error.ResultReturnNotPayload, "Err");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/return_result_ok.sa2", .{root}), error.ResultReturnNotPayload, "Ok");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/return_result_err.sa2", .{root}), error.ResultReturnNotPayload, "Err");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/return_result_record.sa2", .{root}), error.ResultReturnNotPayload, "r");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/question_outside_result_fn.sa2", .{root}), error.QuestionOutsideResultFn, "x");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/question_subject_not_result.sa2", .{root}), error.QuestionSubjectNotResult, "n");
    try expectDiskNamedErr(a, try std.fmt.bufPrint(&buf, "{s}/result_payload_type_mismatch.sa2", .{root}), error.ResultPayloadTypeMismatch, "Ok");
}

// N2(a): payload-return semantic is unchanged; `return Ok(...)`, `return
// Err(...)`, `return Result.Ok(...)`/`return Result.Err(...)`, and returning
// a Result record inside `-> Result(<ty>):` are loud named `ResultReturnNotPayload`
// instead of falling through to a confusing `sa check`.
test "N2a: return Ok(...) inside ->Result is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    return Ok(1)\n",
        error.ResultReturnNotPayload, "Ok");
}

test "N2a: return Err(...) inside ->Result is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    return Err(1)\n",
        error.ResultReturnNotPayload, "Err");
}

test "N2a: return Result.Ok / Result.Err inside ->Result is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    return Result.Ok(1)\n",
        error.ResultReturnNotPayload, "Ok");
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    return Result.Err(1)\n",
        error.ResultReturnNotPayload, "Err");
}

test "N2a: returning a Result record inside ->Result is a loud named boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    r = Ok(1)\n    return r\n",
        error.ResultReturnNotPayload, "r");
}

test "N2a: bare-payload return inside ->Result is unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "@main() -> Result(i64):\nL_ENTRY:\n    r = Ok(1)\n    x = r?\n    return x\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "return x") != null);
}

test "segment40: malformed annotation and declared enum Result are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectResultErr(arena.allocator(),
        "@main() -> Result(i32):\nL_ENTRY:\n    return 0\n",
        error.ResultPayloadTypeUnsupported, "Result(i32)");
    try expectResultErr(arena.allocator(),
        "enum Result { Ok(x: i64) }\n@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.ResultReserved, "Result");
}

test "segment40: expansion is deterministic and version is v17" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        "@helper() -> Result(ptr):\nL_ENTRY:\n" ++
        "    r = Ok(mem)\n" ++
        "    x = r?\n" ++
        "    !x\n" ++
        "    return 0\n";
    try std.testing.expectEqualStrings(try expandForTest(arena.allocator(), src), try expandForTest(arena.allocator(), src));
    try std.testing.expectEqualStrings("sa2-expand-v25", expander_version);
}

// ---- Segment 41: struct methods (C-style) -------------------------------

fn expectStructMethodErr(a: std.mem.Allocator, src: []const u8, err: anyerror) !void {
    var diag = Diag{};
    _ = expandSource(a, src, &diag) catch |e| {
        try std.testing.expectEqual(err, e);
        try std.testing.expect(diag.line_no > 0);
        return;
    };
    return error.TestExpectedError;
}

test "segment41: method sugar expands byte-identically to hand-written function + call" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sugar =
        "struct P {\n" ++
        "    x: i64,\n" ++
        "    y: i64,\n" ++
        "    fn sum(self: P) -> i64:\n" ++
        "        a = self.x\n" ++
        "        b = self.y\n" ++
        "        t = a + b\n" ++
        "        !self\n" ++
        "        return t\n" ++
        "}\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    let p = P { x: 3, y: 4 }\n" ++
        "    r = p.sum()\n" ++
        "    return r\n";
    const hand =
        "@sa_P_sum(self: ptr) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    a = load self+0 as i64\n" ++
        "    b = load self+8 as i64\n" ++
        "    t = a + b\n" ++
        "    !self\n" ++
        "    return t\n" ++
        "\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    p = stack_alloc 16\n" ++
        "    store p+0, 3 as i64\n" ++
        "    store p+8, 4 as i64\n" ++
        "    r = call @sa_P_sum(p)\n" ++
        "    return r\n";
    try std.testing.expectEqualStrings(try expandForTest(a, hand), try expandForTest(a, sugar));
}

test "segment41: field reads and writes in a method reuse dot-access lowering" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P {\n" ++
        "    x: i64,\n" ++
        "    fn set(self: P, v: i64) -> i64:\n" ++
        "        self.x = v\n" ++
        "        r = self.x\n" ++
        "        !self\n" ++
        "        return r\n" ++
        "}\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    let p = P { x: 1 }\n" ++
        "    r = p.set(9)\n" ++
        "    return r\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@sa_P_set(self: ptr, v: i64) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    store self+0, v as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = load self+0 as i64\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    r = call @sa_P_set(p, 9)\n") != null);
}

test "segment41: a method call on an undeclared receiver is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectStructMethodErr(arena.allocator(),
        "struct P {\n" ++
        "    x: i64,\n" ++
        "    fn sum(self: P) -> i64:\n" ++
        "        r = self.x\n" ++
        "        !self\n" ++
        "        return r\n" ++
        "}\n" ++
        "@main() -> i32:\nL_ENTRY:\n    q = 7\n    r = q.sum()\n    return r\n",
        error.StructMethodReceiverNotDeclared);
}

test "segment41: a method name colliding with a top-level function is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectStructMethodErr(arena.allocator(),
        "@sa_P_sum(self: ptr) -> i64:\nL_ENTRY:\n    !self\n    return 1\n" ++
        "struct P {\n    x: i64,\n    fn sum(self: P) -> i64:\n        r = self.x\n        return r\n}\n" ++
        "@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.StructMethodNameCollision);
}

test "segment41: a self type that does not match the declaration is loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectStructMethodErr(arena.allocator(),
        "struct P {\n    x: i64,\n    fn get(self: Q) -> i64:\n        r = self.x\n        return r\n}\n" ++
        "@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.StructMethodReceiverMismatch);
}

test "segment41: unknown method and wrong arity are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const base =
        "struct P {\n    x: i64,\n    fn sum(self: P) -> i64:\n        r = self.x\n        return r\n}\n" ++
        "@main() -> i32:\nL_ENTRY:\n    let p = P { x: 1 }\n";
    try expectStructMethodErr(arena.allocator(), base ++ "    r = p.nope()\n    return r\n", error.StructMethodUnknown);
    try expectStructMethodErr(arena.allocator(), base ++ "    r = p.sum(1)\n    return r\n", error.StructMethodArity);
}

test "segment41: bad call context and duplicate method name are loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const decl =
        "struct P {\n    x: i64,\n    fn sum(self: P) -> i64:\n        r = self.x\n        return r\n}\n";
    try expectStructMethodErr(arena.allocator(),
        decl ++ "@main() -> i32:\nL_ENTRY:\n    let p = P { x: 1 }\n    r = p.sum() + 1\n    return r\n",
        error.StructMethodBadContext);
    try expectStructMethodErr(arena.allocator(),
        "struct P {\n    x: i64,\n    fn sum(self: P) -> i64:\n        r = self.x\n        return r\n    fn sum(self: P) -> i64:\n        r = self.x\n        return r\n}\n" ++
        "@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.StructMethodDuplicate);
}

test "segment41: Vec method sugar is unchanged beside struct methods" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "struct P {\n    x: i64,\n    fn sum(self: P) -> i64:\n        r = self.x\n        return r\n}\n" ++
        "vec V i64\n" ++
        "@main() -> i32:\nL_ENTRY:\n    v = V.new()\n    n = v.len()\n    return n\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "    v = call @sa_vec_new()\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "    n = load v+Vec_len as u64\n") != null);
}

test "segment41: expansion is deterministic and version is v18" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        "struct P {\n    x: i64,\n    fn sum(self: P) -> i64:\n        r = self.x\n        return r\n}\n" ++
        "@main() -> i32:\nL_ENTRY:\n    let p = P { x: 1 }\n    r = p.sum()\n    return r\n";
    try std.testing.expectEqualStrings(try expandForTest(arena.allocator(), src), try expandForTest(arena.allocator(), src));
    try std.testing.expectEqualStrings("sa2-expand-v25", expander_version);
}

// ---- Segment 42: trait contracts (checked, zero-footprint) ---------------

fn expectTraitErr(a: std.mem.Allocator, src: []const u8, err: anyerror) !void {
    var diag = Diag{};
    _ = expandSource(a, src, &diag) catch |e| {
        try std.testing.expectEqual(err, e);
        try std.testing.expect(diag.line_no > 0);
        const needs_name = switch (err) {
            error.TraitUndeclared, error.ImplTypeUndeclared, error.ImplMissingMethod,
            error.ImplSignatureMismatch, error.ImplDuplicate => true,
            else => false,
        };
        if (needs_name) try std.testing.expect(diag.name().len > 0);
        return;
    };
    return error.TestExpectedError;
}

test "segment42: trait+impl expands byte-identically to the contract-free source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const methods =
        "struct P {\n" ++
        "    x: i64,\n" ++
        "    fn area(self: P, k: i64) -> i64:\n" ++
        "        v = self.x\n" ++
        "        t = v * k\n" ++
        "        !self\n" ++
        "        return t\n" ++
        "}\n" ++
        "@sa_P_tag(self: ptr) -> i64:\n" ++
        "L_ENTRY:\n" ++
        "    r = load self+0 as i64\n" ++
        "    !self\n" ++
        "    return r\n" ++
        "@main() -> i32:\n" ++
        "L_ENTRY:\n" ++
        "    let p = P { x: 6 }\n" ++
        "    a = p.area(7)\n" ++
        "    return a\n";
    const contract =
        "trait Shape {\n" ++
        "    fn area(self, k: i64) -> i64\n" ++
        "    fn tag(self) -> i64\n" ++
        "}\n" ++
        "impl Shape for P\n";
    try std.testing.expectEqualStrings(
        try expandForTest(a, methods),
        try expandForTest(a, contract ++ methods),
    );
}

test "segment42: an impl may precede the trait and the type it names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try expandForTest(arena.allocator(),
        "impl Shape for P\n" ++
        "struct P {\n    x: i64,\n" ++
        "    fn tag(self: P) -> i64:\n        r = self.x\n        !self\n        return r\n}\n" ++
        "trait Shape {\n    fn tag(self) -> i64\n}\n" ++
        "@main() -> i32:\nL_ENTRY:\n    return 0\n");
    try std.testing.expect(std.mem.indexOf(u8, got, "@sa_P_tag(self: ptr) -> i64:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got, "impl") == null);
}

test "segment42: an enum is a legal impl target via a top-level function" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    _ = try expandForTest(arena.allocator(),
        "enum E { A(v: i64), B }\n" ++
        "@sa_E_tag(self: ptr) -> i64:\nL_ENTRY:\n    !self\n    return 1\n" ++
        "trait Tagged {\n    fn tag(self) -> i64\n}\n" ++
        "impl Tagged for E\n" ++
        "@main() -> i32:\nL_ENTRY:\n    return 0\n");
}

test "segment42: an undeclared trait is loud and named" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectTraitErr(arena.allocator(),
        "struct P { x: i64 }\nimpl Ghost for P\n@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.TraitUndeclared);
}

test "segment42: an undeclared impl type is loud and named" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectTraitErr(arena.allocator(),
        "trait T {\n    fn f(self) -> i64\n}\nimpl T for Q\n@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.ImplTypeUndeclared);
}

test "segment42: a missing method is loud and names the method" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diag = Diag{};
    _ = expandSource(arena.allocator(),
        "trait T {\n    fn f(self) -> i64\n    fn g(self) -> i64\n}\n" ++
        "struct P {\n    x: i64,\n    fn f(self: P) -> i64:\n        r = self.x\n        !self\n        return r\n}\n" ++
        "impl T for P\n@main() -> i32:\nL_ENTRY:\n    return 0\n", &diag) catch |e| {
        try std.testing.expectEqual(error.ImplMissingMethod, e);
        try std.testing.expectEqualStrings("g", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment42: a signature mismatch is loud and names the method" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diag = Diag{};
    _ = expandSource(arena.allocator(),
        "trait T {\n    fn f(self, k: i64) -> i64\n}\n" ++
        "struct P {\n    x: i64,\n    fn f(self: P, k: ptr) -> i64:\n        r = self.x\n        !self\n        return r\n}\n" ++
        "impl T for P\n@main() -> i32:\nL_ENTRY:\n    return 0\n", &diag) catch |e| {
        try std.testing.expectEqual(error.ImplSignatureMismatch, e);
        try std.testing.expectEqualStrings("f", diag.name());
        return;
    };
    return error.TestExpectedError;
}

test "segment42: a duplicate impl is loud and named" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectTraitErr(arena.allocator(),
        "trait T {\n    fn f(self) -> i64\n}\n" ++
        "struct P {\n    x: i64,\n    fn f(self: P) -> i64:\n        r = self.x\n        !self\n        return r\n}\n" ++
        "impl T for P\nimpl T for P\n@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.ImplDuplicate);
}

test "segment42: a typed receiver in a trait signature is a loud boundary" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectTraitErr(arena.allocator(),
        "trait T {\n    fn f(self: P) -> i64\n}\n@main() -> i32:\nL_ENTRY:\n    return 0\n",
        error.TraitSigSelfTyped);
}

test "segment42: expansion is deterministic and version is v25" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        "trait T {\n    fn f(self) -> i64\n}\n" ++
        "struct P {\n    x: i64,\n    fn f(self: P) -> i64:\n        r = self.x\n        !self\n        return r\n}\n" ++
        "impl T for P\n@main() -> i32:\nL_ENTRY:\n    return 0\n";
    try std.testing.expectEqualStrings(try expandForTest(arena.allocator(), src), try expandForTest(arena.allocator(), src));
    try std.testing.expectEqualStrings("sa2-expand-v25", expander_version);
}

test "scope exits: ownership and moves start fresh in each function" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try expandForTest(arena.allocator(),
        "@first() -> ^ptr:\nL_ENTRY:\n    p = alloc 8\n    return p\n" ++
        "@export second() -> i32:\nL_ENTRY:\n    p = alloc 8\n    return 2\n" ++
        "@main() -> i32:\nL_ENTRY:\n    p = alloc 8\n    !p\n    return 3\n");
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, text, "    !p\n"));
    try std.testing.expect(std.mem.indexOf(u8, text, "p = alloc 8\n    return p") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "p = alloc 8\n    !p\n    return 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "p = alloc 8\n    !p\n    return 3") != null);
}

test "scope exits: real SA body headers, not declarations or labels, reset ownership" {
    for ([_][]const u8{ "@first():", "@export f() -> i32:", "@ffi_wrapper f() -> i32:", "@gpu f() -> void:", "@test \"test body\"():" }) |header|
        try std.testing.expect(startsOwnershipBody(header));
    for ([_][]const u8{ "@extern f() -> void:", "@import \"x(y):\"", "@const c: ptr = utf8:x(y):", "L_NEXT:", "@sa:" }) |line|
        try std.testing.expect(!startsOwnershipBody(line));
}

test "scope exits: explicitly moved call arguments are not released again" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try expandForTest(arena.allocator(),
        "@main() -> i32:\nL_ENTRY:\n    p = alloc 8\n    q = alloc 8\n    r = alloc 8\n" ++
        "    v = call @f(^p, &q, r)\n    call_indirect fp(^r, &q)\n    return v\n");
    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, text, "    !p\n"));
    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, text, "    !r\n"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, text, "    !q\n"));
}

test "scope exits: a move-reassign call leaves its new destination live" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try expandForTest(arena.allocator(),
        "@main() -> i32:\nL_ENTRY:\n    p = alloc 8\n    p = call @replace(^p)\n    return 3\n");
    try std.testing.expect(std.mem.indexOf(u8, text, "call @replace(^p)\n    !p\n    return 3") != null);
}

test "scope exits: a move-reassign inside an arm remains owned by its outer scope" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try expandForTest(arena.allocator(),
        "@main(flag: i32) -> ^ptr:\nL_ENTRY:\n    p = alloc 8\n" ++
        "    if flag {\n        p = call @replace(^p)\n    }\n    return p\n");
    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, text, "!p\n"));
}

test "scope exits: a declared scalar result is not an owned value at another raw label" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try expandForTest(arena.allocator(),
        "@size() -> u64:\nL_ENTRY:\n    return 5\n" ++
        "@main(flag: i32) -> i32:\nL_ENTRY:\n    br flag -> L_HIT, L_END\n" ++
        "L_HIT:\n    n = call @size()\n    jmp L_END\nL_END:\n    return 0\n");
    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, text, "!n\n"));
}

test "density: typed terminal atom is identical to explicit return" {
    var arena=std.heap.ArenaAllocator.init(std.testing.allocator); defer arena.deinit();
    const a=arena.allocator();
    try std.testing.expectEqualStrings(try expandForTest(a,"@f(n: i32) -> i32:\nL_ENTRY:\n    return n\n"),try expandForTest(a,"@f(n: i32) -> i32:\nL_ENTRY:\n    n\n"));
    try std.testing.expectEqualStrings(try expandForTest(a,"@main() -> i32:\n    return 3\n"),try expandForTest(a,"@main() -> i32:\n    3\n"));
    var d=Diag{};
    try std.testing.expectError(error.DensityTailNotFinal,expandSource(a,"@main() -> i32:\n    3\n    return 5\n",&d));
    try std.testing.expectEqual(@as(usize,2),d.line_no);
    try std.testing.expectError(error.DensityTailUnknown,expandSource(a,"@main() -> i32:\n    absent\n",&d));
    try std.testing.expectError(error.DensityTailUnit,expandSource(a,"@main() -> void:\n    7\n",&d));
}
