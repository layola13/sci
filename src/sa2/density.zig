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
    while (begin < lines.len) {
        const header = trim(lines[begin]);
        const h = headerOf(header) orelse {
            begin += 1;
            continue;
        };
        if (lines[begin].len != header.len) {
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
