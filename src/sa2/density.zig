//! Surface-only normalization. No type, instruction, ownership or backend semantics.
const std = @import("std");
const Line = []const u8;
fn trim(s: Line) Line {
    return std.mem.trim(u8, s, " \t\r");
}
fn ident(s: Line) bool {
    if (s.len == 0 or !(std.ascii.isAlphabetic(s[0]) or s[0] == '_')) return false;
    for (s[1..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    return true;
}
fn integer(s: Line) bool {
    if (s.len == 0) return false;
    const digits = if (s[0] == '-') s[1..] else s;
    if (digits.len == 0) return false;
    for (digits) |d| if (!std.ascii.isDigit(d)) return false;
    return true;
}
fn ignored(s: Line) bool {
    return s.len == 0 or std.mem.startsWith(u8, s, "//");
}
fn standaloneInstruction(s: Line) bool {
    const ops = [_]Line{ "ret", "return", "continue", "break", "nop", "unreachable", "fence", "yield", "resume", "unwind", "cancel", "suspend", "trap", "panic", "else" };
    for (ops) |op| if (std.mem.eql(u8, s, op)) return true;
    return false;
}

/// The density surface never fills an interface. A compound parameter type
/// is left to the regular signature checker, but no parameter may lack a colon.
fn typedParams(header: Line) bool {
    const open = std.mem.indexOfScalar(u8, header, '(') orelse return false;
    const arrow = std.mem.lastIndexOf(u8, header, "->") orelse return false;
    const close = std.mem.lastIndexOfScalar(u8, header[0..arrow], ')') orelse return false;
    if (close <= open) return false;
    const list = trim(header[open + 1 .. close]);
    if (list.len == 0) return true;
    var args = std.mem.splitScalar(u8, list, ',');
    while (args.next()) |arg| {
        const k = std.mem.indexOfScalar(u8, arg, ':') orelse return false;
        if (trim(arg[0..k]).len == 0 or trim(arg[k + 1 ..]).len == 0) return false;
    }
    return true;
}

fn bound(name: Line, header: Line, previous: []const Line) bool {
    const l = std.mem.indexOfScalar(u8, header, '(') orelse return false;
    const r = std.mem.indexOfScalarPos(u8, header, l + 1, ')') orelse return false;
    var params = std.mem.splitScalar(u8, header[l + 1 .. r], ',');
    while (params.next()) |arg| {
        const colon = std.mem.indexOfScalar(u8, arg, ':') orelse continue;
        const pname = std.mem.trimStart(u8, trim(arg[0..colon]), "&^ \t");
        if (std.mem.eql(u8, name, pname)) return true;
    }
    for (previous) |raw| {
        const t = trim(raw);
        const eq = std.mem.indexOfScalar(u8, t, '=') orelse continue;
        const lhs = trim(t[0..eq]);
        if (std.mem.eql(u8, name, lhs) or (std.mem.startsWith(u8, lhs, "let ") and std.mem.eql(u8, name, trim(lhs[4..])))) return true;
    }
    return false;
}

fn fail(diag: anytype, index: usize, msg: Line, comptime err: anyerror) anyerror {
    if (diag) |d| {
        d.* = .{ .line_no = index + 1, .msg = msg };
    }
    return err;
}

/// Top-level function segments only. Opaque bodies (@sa:), macros, class/trait
/// declarations and non-typed headers do not acquire an implicit return.
pub fn tails(a: std.mem.Allocator, lines: []Line, diag: anytype, comptime headerOf: anytype) !void {
    var begin: usize = 0;
    var top = Protection{};
    while (begin < lines.len) {
        if (top.isOpaque(lines[begin])) {
            begin += 1;
            continue;
        }
        const header = trim(lines[begin]);
        const h = headerOf(header) orelse {
            begin += 1;
            continue;
        };
        if (lines[begin].len != std.mem.trimStart(u8, lines[begin], " \t").len) {
            begin += 1;
            continue;
        }
        var end = begin + 1;
        while (end < lines.len) : (end += 1) {
            const s = trim(lines[end]);
            if (ignored(s)) continue;
            if (lines[end].len == s.len and !std.mem.startsWith(u8, s, "L_") and
                (headerOf(s) != null or s[0] == '@' or s[0] == '[' or s[0] == '#' or s[0] == '$' or
                    std.mem.startsWith(u8, s, "struct ") or std.mem.startsWith(u8, s, "enum ") or
                    std.mem.startsWith(u8, s, "trait ") or std.mem.startsWith(u8, s, "impl "))) break;
        }
        var last = end;
        while (last > begin + 1 and ignored(trim(lines[last - 1]))) last -= 1;
        var opaque_indent: ?usize = null;
        var in_comment = false;
        for (lines[begin + 1 .. end], begin + 1..) |raw, i| {
            const s = trim(raw);
            if (ignored(s)) continue;
            if (in_comment) {
                if (std.mem.indexOf(u8, s, "*/") != null) in_comment = false;
                continue;
            }
            if (std.mem.startsWith(u8, s, "/*")) {
                in_comment = std.mem.indexOf(u8, s, "*/") == null;
                continue;
            }
            const indent = raw.len - std.mem.trimStart(u8, raw, " \t").len;
            if (opaque_indent) |n| {
                if (indent > n) continue;
                opaque_indent = null;
            }
            if (std.mem.eql(u8, s, "@sa:")) {
                opaque_indent = indent;
                continue;
            }
            if (indent == 0 or standaloneInstruction(s) or (!ident(s) and !integer(s))) continue;
            if (!typedParams(header)) return fail(diag, i, "DENS-007: keep explicit parameter and return types in the function signature", error.DensityInterfaceRequired);
            if (!integer(s) and !bound(s, header, lines[begin + 1 .. i]))
                return fail(diag, i, "DENS-001: unknown bare operand; use an explicit return of a declared value", error.DensityTailUnknown);
            if (i + 1 != last)
                return fail(diag, i, "DENS-002: implicit return must be the final function-body statement; use explicit return", error.DensityTailNotFinal);
            if (h.returns_unit)
                return fail(diag, i, "DENS-003: implicit value return requires an explicitly annotated value-returning function", error.DensityTailUnit);
            // Preserve all original indentation and trailing whitespace.
            lines[i] = try std.fmt.allocPrint(a, "{s}return {s}", .{ raw[0..indent], raw[indent..] });
        }
        begin = end;
    }
}

const Protection = struct {
    macro: bool = false,
    comment: bool = false,
    raw_indent: ?usize = null,
    fn isOpaque(p: *Protection, raw: Line) bool {
        const t = trim(raw);
        if (ignored(t)) return true;
        if (p.macro) {
            if (std.mem.eql(u8, t, "[END_MACRO]")) p.macro = false;
            return true;
        }
        if (std.mem.startsWith(u8, t, "[MACRO]")) {
            p.macro = true;
            return true;
        }
        if (p.comment) {
            if (std.mem.indexOf(u8, t, "*/") != null) p.comment = false;
            return true;
        }
        if (std.mem.startsWith(u8, t, "/*")) {
            p.comment = std.mem.indexOf(u8, t, "*/") == null;
            return true;
        }
        const ind = raw.len - std.mem.trimStart(u8, raw, " \t").len;
        if (p.raw_indent) |n| {
            if (ind > n) return true;
            p.raw_indent = null;
        }
        if (std.mem.eql(u8, t, "@sa:")) {
            p.raw_indent = ind;
            return true;
        }
        return t[0] == '$' or t[0] == '#' or t[0] == '[';
    }
};
fn statement(t: Line) bool {
    if (t.len == 0) return false;
    if (std.mem.startsWith(u8, t, "return ") or std.mem.eql(u8, t, "return") or
        std.mem.startsWith(u8, t, "ret ") or std.mem.eql(u8, t, "ret") or
        std.mem.startsWith(u8, t, "call ") or std.mem.startsWith(u8, t, "call_indirect ") or
        std.mem.startsWith(u8, t, "store ") or std.mem.eql(u8, t, "break") or std.mem.eql(u8, t, "continue") or
        (t[0] == '!' and ident(trim(t[1..])))) return true;
    if (std.mem.indexOfScalar(u8, t, '=')) |at| {
        const lhs = trim(t[0..at]);
        return ident(lhs) or (std.mem.startsWith(u8, lhs, "let ") and ident(trim(lhs[4..])));
    }
    return integer(t) or (ident(t) and !standaloneInstruction(t));
}

/// Only a single unquoted semicolon at a complete statement boundary is optional.
/// Never splits statements; strings, macro templates, embedded SA and comments are opaque.
pub fn semicolons(a: std.mem.Allocator, lines: []Line, diag: anytype) !void {
    var p = Protection{};
    for (lines, 0..) |line, i| {
        if (p.isOpaque(line) or std.mem.indexOfScalar(u8, line, ';') == null) continue;
        const t = trim(line);
        if (t[0] == '@' or std.mem.startsWith(u8, t, "for (")) continue;
        var quoted: u8 = 0;
        var escaped = false;
        var semi: ?usize = null;
        var end = line.len;
        for (line, 0..) |ch, k| {
            if (quoted != 0) {
                if (escaped) {
                    escaped = false;
                    continue;
                }
                if (ch == '\\') {
                    escaped = true;
                    continue;
                }
                if (ch == quoted) quoted = 0;
                continue;
            }
            if (ch == '"' or ch == '\'') {
                quoted = ch;
                continue;
            }
            if (ch == '/' and k + 1 < line.len and line[k + 1] == '/') {
                end = k;
                break;
            }
            if (ch == ';') {
                if (semi != null) return fail(diag, i, "DENS-004: one complete statement per line; remove the extra semicolon", error.DensitySemicolonBoundary);
                semi = k;
            }
        }
        if (semi) |k| {
            const body = trim(line[0..k]);
            // In C-style for headers semicolons are part of the old unsupported
            // condition. Let its original (named) diagnostic win.
            if (std.mem.startsWith(u8, body, "for (")) continue;
            if (trim(line[k + 1 .. end]).len != 0 or !statement(body))
                return fail(diag, i, "DENS-004: semicolon is optional only at the end of a complete statement", error.DensitySemicolonBoundary);
            lines[i] = try std.mem.concat(a, u8, &.{ line[0..k], line[k + 1 ..] });
        }
    }
}

fn atom(t: Line) bool {
    return integer(t) or (ident(t) and !standaloneInstruction(t));
}
fn appendOrigin(a: std.mem.Allocator, out: *std.array_list.Managed(Line), numbers: *std.ArrayListUnmanaged(usize), text: Line, n: usize) !void {
    try out.append(text);
    try numbers.append(a, n);
}
fn armOperand(t: Line) ?Line {
    if (!std.mem.startsWith(u8, t, "return ")) return null;
    const body = trim(t["return ".len..]);
    return if (atom(body)) body else null;
}

/// Replace a single-line branch / function only with its original multi-line
/// spelling, keeping a source line map for diagnostics from all older passes.
/// Arm form explicitly says return; no implicit branch-expression value.
pub fn compact(a: std.mem.Allocator, lines: *std.array_list.Managed(Line), diag: anytype, comptime headerOf: anytype) !?[]const usize {
    var out = std.array_list.Managed(Line).init(a);
    var origins: std.ArrayListUnmanaged(usize) = .empty;
    var started = false;
    var p = Protection{};
    for (lines.items, 0..) |raw, i| {
        const t = trim(raw);
        const off = raw.len - std.mem.trimStart(u8, raw, " \t").len;
        var new: [5]Line = undefined;
        var count: usize = 0;
        if (!p.isOpaque(raw)) {
            if (std.mem.startsWith(u8, t, "if ") and std.mem.indexOf(u8, t, "=>") != null) {
                const ar = std.mem.indexOf(u8, t, " => ") orelse return fail(diag, i, "DENS-005: use if condition => return atom [else => return atom]; otherwise keep braces", error.DensityCompactBranch);
                const cond = trim(t[3..ar]);
                const arms = t[ar + 4 ..];
                const sep = std.mem.indexOf(u8, arms, " else => ");
                const v = armOperand(if (sep) |s| arms[0..s] else arms) orelse return fail(diag, i, "DENS-005: each arm must be exactly return followed by one atom; use braces for a block", error.DensityCompactBranch);
                if (cond.len == 0 or std.mem.indexOfAny(u8, cond, "{};") != null) return fail(diag, i, "DENS-005: invalid compact condition; use braces", error.DensityCompactBranch);
                const indent = raw[0..off];
                new[0] = try std.fmt.allocPrint(a, "{s}if {s} {{", .{ indent, cond });
                new[1] = try std.fmt.allocPrint(a, "{s}    return {s}", .{ indent, v });
                if (sep) |s| {
                    const w = armOperand(arms[s + " else => ".len ..]) orelse return fail(diag, i, "DENS-005: else must have exactly one return atom; use braces", error.DensityCompactBranch);
                    new[2] = try std.fmt.allocPrint(a, "{s}}} else {{", .{indent});
                    new[3] = try std.fmt.allocPrint(a, "{s}    return {s}", .{ indent, w });
                    count = 5;
                } else count = 3;
                new[count - 1] = try std.fmt.allocPrint(a, "{s}}}", .{indent});
            } else if (off == 0 and std.mem.indexOf(u8, t, "->") != null and t.len != 0 and t[t.len - 1] != ':') {
                const arrow = std.mem.lastIndexOf(u8, t, "->").?;
                if (std.mem.indexOfScalarPos(u8, t, arrow + 2, ':')) |colon| {
                    if (headerOf(t[0 .. colon + 1])) |h| {
                        const expr = trim(t[colon + 1 ..]);
                        if (!typedParams(t[0 .. colon + 1])) return fail(diag, i, "DENS-007: keep explicit parameter and return types in the function signature", error.DensityInterfaceRequired);
                        if (h.returns_unit or !atom(expr)) return fail(diag, i, "DENS-006: inline body requires an annotated value return and exactly one atom; use a multi-line body", error.DensityCompactFunction);
                        // Refuse a second body rather than interpreting it as unreachable code.
                        var j = i + 1;
                        while (j < lines.items.len and ignored(trim(lines.items[j]))) j += 1;
                        if (j < lines.items.len and (lines.items[j].len != std.mem.trimStart(u8, lines.items[j], " \t").len or std.mem.startsWith(u8, trim(lines.items[j]), "L_")))
                            return fail(diag, i, "DENS-006: a one-line function cannot have a second body", error.DensityCompactFunction);
                        new[0] = t[0 .. colon + 1];
                        new[1] = try std.fmt.allocPrint(a, "    return {s}", .{expr});
                        count = 2;
                    }
                }
            }
        }
        if (count != 0) {
            if (!started) {
                started = true;
                for (lines.items[0..i], 0..) |prev, j| try appendOrigin(a, &out, &origins, prev, j + 1);
            }
            for (new[0..count]) |v| try appendOrigin(a, &out, &origins, v, i + 1);
        } else if (started) try appendOrigin(a, &out, &origins, raw, i + 1);
    }
    if (!started) return null;
    lines.* = out;
    return origins.items;
}
