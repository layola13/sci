//! A bounded scalar lowering for one fully identified checked byte comparison.
//! Recognition is over the complete already-lowered leaf, not an API or function
//! name. Every instruction/operand/edge other than bijective local-label names
//! must match. A different frame, width, qualifier, return or trap declines.
const std = @import("std");
const builtin = @import("builtin");
const pattern = @embedFile("checked_byte_equal.att");
const Count = 16;
const Labels = [Count][]const u8;
pub fn requested() bool {
    if (comptime !builtin.link_libc) return false;
    const flag = std.c.getenv("SCI_ASM_CHECKED_BYTE_EQUAL") orelse return false;
    return std.mem.eql(u8, std.mem.span(flag), "1");
}
fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \r\t");
}
fn next(it: *std.mem.SplitIterator(u8, .scalar)) ?[]const u8 {
    while (it.next()) |s| {
        const line = trim(s);
        if (line.len != 0) return line;
    }
    return null;
}
fn match(body: []const u8) ?Labels {
    if (body.len < 1450 or body.len > 16384) return null;
    var names: Labels = undefined;
    var n: usize = 0;
    var input = std.mem.splitScalar(u8, body, '\n');
    while (next(&input)) |l| {
        if (l[l.len - 1] != ':') continue;
        if (n == Count or l.len <= 1) return null;
        const name = l[0 .. l.len - 1];
        for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '.' and c != '$') return null;
        for (names[0..n]) |s| if (std.mem.eql(u8, s, name)) return null;
        names[n] = name;
        n += 1;
    }
    if (n != Count) return null;
    input = std.mem.splitScalar(u8, body, '\n');
    var spec = std.mem.splitScalar(u8, pattern, '\n');
    while (next(&spec)) |s| {
        const l = next(&input) orelse return null;
        if (s[0] == '@') {
            if (s[s.len - 1] != ':' or l[l.len - 1] != ':') return null;
            const i = std.fmt.parseInt(usize, s[1 .. s.len - 1], 10) catch return null;
            if (i >= Count or !std.mem.eql(u8, names[i], l[0 .. l.len - 1])) return null;
        } else if (std.mem.indexOf(u8, s, " @")) |p| {
            const i = std.fmt.parseInt(usize, s[p + 2 ..], 10) catch return null;
            if (i >= Count or !std.mem.startsWith(u8, l, s[0 .. p + 1]) or !std.mem.eql(u8, l[p + 1 ..], names[i])) return null;
        } else if (!std.mem.eql(u8, s, l)) return null;
    }
    if (next(&input) != null) return null;
    return names;
}
fn anchor(writer: *std.Io.Writer, names: *const Labels, i: usize) !void {
    try writer.print("{s}:\n", .{names[i]});
}
fn jump(writer: *std.Io.Writer, op: []const u8, names: *const Labels, i: usize) !void {
    try writer.print("    {s} {s}\n", .{ op, names[i] });
}
pub fn emitIfMatched(writer: *std.Io.Writer, body: []const u8, fn_name: []const u8) !bool {
    const names = match(body) orelse return false;
    if (!std.mem.eql(u8, names[0], fn_name)) return false;
    // Keep the original entry, frame, argument homes, early unequal-length
    // return and zero initialization; preserve all 16 original CFG labels.
    var lines = std.mem.splitScalar(u8, body, '\n');
    while (lines.next()) |l| {
        const t = trim(l);
        if (t.len > 1 and t[t.len - 1] == ':' and std.mem.eql(u8, t[0 .. t.len - 1], names[5])) break;
        try writer.print("{s}\n", .{l});
    }
    try writer.writeAll("    movq -8(%rbp), %rdi\n    movq -16(%rbp), %rsi\n    movq -24(%rbp), %rdx\n    movq -32(%rbp), %rcx\n    movq -48(%rbp), %r8\n");
    try anchor(writer, &names, 5);
    try writer.writeAll("    cmpq %rcx, %r8\n");
    try jump(writer, "jae", &names, 15);
    try anchor(writer, &names, 6);
    // Same observable read order: left length, data pointer and single byte,
    // then unsigned modular right index, right length, data pointer and byte.
    // Neither descriptor nor pointer is hoisted; no overread or tail padding.
    try writer.writeAll("    cmpq 16(%rdi), %r8\n");
    try jump(writer, "jb", &names, 8);
    try anchor(writer, &names, 7);
    try writer.writeAll("    movq $32, %rdi\n    movq $60, %rax\n    syscall\n");
    try anchor(writer, &names, 8);
    try writer.writeAll("    movq (%rdi), %rax\n    movzbl (%rax,%r8), %r10d\n    leaq (%rdx,%r8), %r9\n    cmpq 16(%rsi), %r9\n");
    try jump(writer, "jb", &names, 10);
    try anchor(writer, &names, 9);
    try writer.writeAll("    movq $32, %rdi\n    movq $60, %rax\n    syscall\n");
    try anchor(writer, &names, 10);
    try writer.writeAll("    movq (%rsi), %rax\n    cmpb (%rax,%r9), %r10b\n");
    try jump(writer, "jne", &names, 11);
    try jump(writer, "jmp", &names, 13);
    try anchor(writer, &names, 11);
    try writer.writeAll("    movq $0, %rax\n    leave\n    ret\n");
    try anchor(writer, &names, 12);
    try anchor(writer, &names, 13);
    try writer.writeAll("    incq %r8\n");
    try jump(writer, "jmp", &names, 5);
    try anchor(writer, &names, 14);
    try anchor(writer, &names, 15);
    try writer.writeAll("    movq $1, %rax\n    leave\n    ret\n    leave\n    ret\n");
    return true;
}
fn concrete(alloc: std.mem.Allocator) ![]u8 {
    var o: std.Io.Writer.Allocating = .init(alloc);
    defer o.deinit();
    var input = std.mem.splitScalar(u8, pattern, '\n');
    while (next(&input)) |line| {
        if (std.mem.indexOfScalar(u8, line, '@')) |i| {
            try o.writer.print("{s}own_label_{s}\n", .{ line[0..i], line[i + 1 ..] });
        } else try o.writer.print("{s}\n", .{line});
    }
    return o.toOwnedSlice();
}
test "a complete closed label-renamed graph qualifies; a changed memory width, operand, loop edge, or extra effect does not" {
    const al = std.testing.allocator;
    const original = try concrete(al);
    defer al.free(original);
    try std.testing.expect(match(original) != null);
    var out: std.Io.Writer.Allocating = .init(al);
    defer out.deinit();
    try std.testing.expect(try emitIfMatched(&out.writer, original, "own_label_0"));
    try std.testing.expectEqual(@as(usize, 16), std.mem.count(u8, out.written(), ":\n"));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.written(), "    syscall\n"));
    for ([_]struct { []const u8, []const u8 }{
        .{ "movzbl (%r11), %eax", "movzwl (%r11), %eax" }, .{ "addq $16, %r10", "addq $8, %r10" },
        .{ "jb own_label_10", "jbe own_label_10" },        .{ "jmp own_label_5", "jmp own_label_15" },
        .{ "movq $32, %rdi", "movq $1, %rdi" },            .{ "addq $1, %rax", "addq $2, %rax" },
        .{ "own_label_13:", "own_label_12:" },             .{ "subq $224, %rsp", "subq $224, %rsp\ncall extra" },
    }) |case| {
        try std.testing.expect(std.mem.indexOf(u8, original, case[0]) != null);
        const updated = try std.mem.replaceOwned(u8, al, original, case[0], case[1]);
        defer al.free(updated);
        try std.testing.expect(match(updated) == null);
    }
}
