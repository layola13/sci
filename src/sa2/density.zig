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
