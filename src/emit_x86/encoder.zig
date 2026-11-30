const std = @import("std");

pub const Buffer = std.array_list.Managed(u8);

pub fn line(writer: *std.Io.Writer, comptime fmt: []const u8, args: anytype) !void {
    try writer.print(fmt ++ "\n", args);
}

pub fn label(writer: *std.Io.Writer, name: []const u8) !void {
    try writer.print("{s}:\n", .{name});
}

pub fn asciiBytes(writer: *std.Io.Writer, bytes: []const u8) !void {
    try writer.writeAll("    .ascii \"");
    var i: usize = 0;
    while (i < bytes.len) {
        const c = bytes[i];
        if (c == '\\' and i + 1 < bytes.len) {
            const next = bytes[i + 1];
            if (next == 'n' or next == 'r' or next == 't' or next == '\\' or next == '"') {
                try writer.writeByte('\\');
                try writer.writeByte(next);
                i += 2;
                continue;
            }
        }
        switch (c) {
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            '\\' => try writer.writeAll("\\\\"),
            '"' => try writer.writeAll("\\\""),
            else => if (c >= 0x20 and c < 0x7f)
                try writer.writeByte(c)
            else
                try writer.print("\\{o:0>3}", .{c}),
        }
        i += 1;
    }
    try writer.writeAll("\"\n");
}

test "asciiBytes escapes newlines and quotes" {
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try asciiBytes(&aw.writer, "a\n\"b");
    try std.testing.expectEqualStrings("    .ascii \"a\\n\\\"b\"\n", aw.writer.buffered());
}
