//! SA2 expander prototype (phase 1 + loops + phase 2 scope-exit auto-!).
//!
//! Reads .sa2 text and writes .sa text. Everything except structured
//! `if <cond> { ... } [else { ... }]`, `while <cond> { ... }`,
//! `for <cond> { ... }`, `break` and `continue` is passed through verbatim.
//! No type inference, no closures, no string sugar, no new semantics.
//! `while` and `for` share one expansion: labels + `br` + `jmp`.
//!
//! Phase 2 adds a purely mechanical scope-exit rule: every variable declared
//! in a lexical scope (`x = ...` inside the body) is released with `!x` on
//! every exit path from that scope (block end, break, continue, return), in
//! reverse declaration order / innermost-scope-first. A name already released
//! or moved on that path is not emitted again. There is no last-use analysis:
//! scope exit is the only release point the expander knows.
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
    cond: []const u8,
    indent: []const u8,
    then_nodes: []Node,
    else_nodes: ?[]Node,
};

const LoopNode = struct {
    cond: []const u8,
    indent: []const u8,
    body_nodes: []Node,
};

const Node = union(enum) {
    raw: []const u8,
    if_node: IfNode,
    loop_node: LoopNode,
    break_node: []const u8, // indent of the `break` line
    continue_node: []const u8, // indent of the `continue` line
};

const Ctx = struct {
    line_no: usize = 0,
    msg: []const u8 = "",
    loop_depth: usize = 0,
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
) anyerror!Node {
    const line_no = idx.* + 1;
    const t = trim(lines[idx.*]);
    if (prefix_len == 0) {
        return fail(ctx, line_no, "malformed loop (expected 'while <cond> {' or 'for <cond> {')", error.BadLoopLine);
    }
    if (!std.mem.endsWith(u8, t, "{")) {
        return fail(ctx, line_no, "loop line must end with '{'", error.BadLoopLine);
    }
    const cond = trim(t[prefix_len .. t.len - 1]);
    if (!isIdentifier(cond)) {
        return fail(ctx, line_no, "condition must be a single identifier (no expressions)", error.BadCondition);
    }
    const indent = leadingWhitespace(lines[idx.*]);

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
        .cond = cond,
        .indent = indent,
        .body_nodes = body_nodes,
    } };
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
    while (idx.* < lines.len) {
        const line_no = idx.* + 1;
        const line = lines[idx.*];
        const t = trim(line);

        // End of the current block; caller decides what the closer means.
        if (std.mem.startsWith(u8, t, "}")) return nodes.toOwnedSlice();

        if (loopKeywordPrefix(t)) |prefix_len| {
            try nodes.append(try parseLoop(allocator, lines, idx, ctx, prefix_len));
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

        if (std.mem.startsWith(u8, t, "if ")) {
            if (!std.mem.endsWith(u8, t, "{")) {
                return fail(ctx, line_no, "'if' line must end with '{'", error.BadIfLine);
            }
            const cond = trim(t[3 .. t.len - 1]);
            if (!isIdentifier(cond)) {
                return fail(ctx, line_no, "condition must be a single identifier (no expressions)", error.BadCondition);
            }
            const indent = leadingWhitespace(line);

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
                    .cond = cond,
                    .indent = indent,
                    .then_nodes = then_nodes,
                    .else_nodes = else_nodes,
                },
            });
            continue;
        }

        try nodes.append(.{ .raw = line });
        idx.* += 1;
    }

    if (in_block) {
        return fail(ctx, lines.len, "unclosed block (missing '}')", error.UnclosedBlock);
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
) !void {
    for (nodes) |node| {
        switch (node) {
            .raw => |line| {
                const t = trim(line);
                const indent = leadingWhitespace(line);

                // A `name = ...` assignment declares `name` in the innermost
                // active scope (first assignment wins; reassignments do not
                // create a second declaration).
                if (declName(t)) |name| {
                    const cur = &state.scopes.items[state.scopes.items.len - 1];
                    if (!inNames(cur.decls.items, name)) {
                        try cur.decls.append(allocator, name);
                        const eq = std.mem.indexOfScalar(u8, t, '=').?;
                        const rhs = trim(t[eq + 1 ..]);
                        if (std.mem.startsWith(u8, rhs, "alloc ") or std.mem.startsWith(u8, rhs, "call ")) {
                            try cur.eligible.append(allocator, name);
                        }
                    }
                }
                // Manual `!x` consumes x on this path.
                if (t.len > 1 and t[0] == '!') try consumeName(allocator, state, trim(t[1..]));
                // SA ownership moves: `transfer c, v`, bare `^x`.
                if (transferMoveOperand(t)) |name| try consumeName(allocator, state, name);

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
                try emitNodes(&then_buf, allocator, ifn.then_nodes, counter, loop_stack, state);
                const then_term = endsWithTerminator(then_buf.items);
                if (!then_term) {
                    const top = state.scopes.items.len - 1;
                    try emitScopeExits(&then_buf, allocator, state, top, top, ifn.indent);
                    try appendLine(&then_buf, allocator, "{s}jmp L_SA2_end_{d}", .{ ifn.indent, n });
                }
                const then_scope = state.scopes.pop().?;
                try dropScopeNames(allocator, state, &then_scope);
                const then_consumed = state.consumed;

                // ---- else arm / merge ----
                if (ifn.else_nodes) |else_nodes| {
                    state.consumed = try cloneNames(allocator, consumed_before.items);
                    try state.scopes.append(allocator, .{});
                    var else_buf = std.array_list.Managed(u8).init(allocator);
                    try emitNodes(&else_buf, allocator, else_nodes, counter, loop_stack, state);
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
                try emitNodes(&body_buf, allocator, lp.body_nodes, counter, loop_stack, state);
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
    if (std.mem.indexOf(u8, source, "L_SA2_") != null) {
        std.debug.print("error: reserved prefix 'L_SA2_' found in input\n", .{});
        std.process.exit(1);
    }

    var lines_list = std.array_list.Managed([]const u8).init(allocator);
    var split = std.mem.splitScalar(u8, source, '\n');
    while (split.next()) |raw| {
        const line = if (raw.len > 0 and raw[raw.len - 1] == '\r') raw[0 .. raw.len - 1] else raw;
        lines_list.append(line) catch oom();
    }

    var ctx = Ctx{};
    var idx: usize = 0;
    const nodes = parseBlock(allocator, lines_list.items, &idx, &ctx, false) catch |err| {
        std.debug.print("error: line {d}: {s} ({s})\n", .{ ctx.line_no, ctx.msg, @errorName(err) });
        std.process.exit(1);
    };
    if (idx != lines_list.items.len) {
        std.debug.print("error: trailing content after top-level block at line {d}\n", .{idx + 1});
        std.process.exit(1);
    }

    var out = std.array_list.Managed(u8).init(allocator);
    var counter: usize = 0;
    var loop_stack = std.array_list.Managed(usize).init(allocator);
    var state = EmitState{};
    state.scopes.append(allocator, .{}) catch oom(); // function body = scope 0
    emitNodes(&out, allocator, nodes, &counter, &loop_stack, &state) catch oom();

    writeFile(output, out.items) catch |err| {
        std.debug.print("error: write {s}: {s}\n", .{ output, @errorName(err) });
        std.process.exit(1);
    };
    std.debug.print("expanded {s} -> {s}: {d} structured block(s)\n", .{ input, output, counter });
}

// ---- inline smoke tests: zig test experiments/sa2/expand.zig ----

fn expandForTest(allocator: std.mem.Allocator, source: []const u8) ![]const u8 {
    var lines_list = std.array_list.Managed([]const u8).init(allocator);
    var split = std.mem.splitScalar(u8, source, '\n');
    while (split.next()) |raw| {
        const line = if (raw.len > 0 and raw[raw.len - 1] == '\r') raw[0 .. raw.len - 1] else raw;
        try lines_list.append(line);
    }
    var ctx = Ctx{};
    var idx: usize = 0;
    const nodes = try parseBlock(allocator, lines_list.items, &idx, &ctx, false);
    var out = std.array_list.Managed(u8).init(allocator);
    var counter: usize = 0;
    var loop_stack = std.array_list.Managed(usize).init(allocator);
    var state = EmitState{};
    try state.scopes.append(allocator, .{}); // function body = scope 0
    try emitNodes(&out, allocator, nodes, &counter, &loop_stack, &state);
    return out.items;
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
