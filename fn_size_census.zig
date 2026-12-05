//! 51d census driver: flattens a manifest of .sa/.sal files and emits one
//! JSON line per file with the same measurement point as the compiler guard
//! (FlattenResult instruction spans). The Python driver handles .sla sources
//! by compiling them to .sa with the SLA plugin first.

const std = @import("std");
const builtin = @import("builtin");
const sio = @import("sio");
const flattener = @import("src/flattener.zig");
const fn_size_guard = @import("src/fn_size_guard.zig");

fn jsonString(writer: anytype, text: []const u8) !void {
    try writer.writeByte('"');
    for (text) |c| switch (c) {
        '"' => try writer.writeAll("\\\""),
        '\\' => try writer.writeAll("\\\\"),
        '\n' => try writer.writeAll("\\n"),
        '\r' => try writer.writeAll("\\r"),
        '\t' => try writer.writeAll("\\t"),
        else => {
            if (c < 0x20) {
                try writer.print("\\u{X:0>4}", .{c});
            } else {
                try writer.writeByte(c);
            }
        },
    };
    try writer.writeByte('"');
}

pub fn main(init: std.process.Init) !void {
    // libc allocator: DebugAllocator's bookkeeping is prohibitively slow
    // when flattening thousands of import-heavy source files.
    const allocator = std.heap.c_allocator;

    var args_it: std.process.Args.Iterator = if (comptime builtin.os.tag == .windows)
        try std.process.Args.Iterator.initAllocator(init.minimal.args, allocator)
    else
        std.process.Args.Iterator.init(init.minimal.args);
    defer args_it.deinit();
    _ = args_it.next();
    const project_root = args_it.next() orelse return error.InvalidArgument;
    const std_root = args_it.next() orelse return error.InvalidArgument;
    const manifest_path = args_it.next() orelse return error.InvalidArgument;

    var stdout_buf: [16384]u8 = undefined;
    var stdout_stream = sio.getStdOut().writer(&stdout_buf);
    const out = &stdout_stream.interface;
    defer out.flush() catch {};

    const manifest_bytes = try sio.cwd().readFileAlloc(allocator, manifest_path, 16 * 1024 * 1024);
    defer allocator.free(manifest_bytes);

    var lines = std.mem.splitScalar(u8, manifest_bytes, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) continue;
        const sep = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
        const corpus = line[0..sep];
        const path = line[sep + 1 ..];

        const source = sio.cwd().readFileAlloc(allocator, path, 64 * 1024 * 1024) catch {
            try out.writeAll("{\"ok\":false,\"corpus\":");
            try jsonString(out, corpus);
            try out.writeAll(",\"file\":");
            try jsonString(out, path);
            try out.writeAll(",\"error\":\"read\"}\n");
            continue;
        };
        defer allocator.free(source);

        var error_ctx: flattener.ErrorContext = .{};
        const resolve_ctx = flattener.ResolveContext{
            .dependencies = &.{},
            .options = .{
                .project_root = project_root,
                .std_root = std_root,
                .offline = true,
            },
        };
        var flat = flattener.flattenFileWithContextAndPackages(allocator, path, source, &error_ctx, resolve_ctx) catch {
            try out.writeAll("{\"ok\":false,\"corpus\":");
            try jsonString(out, corpus);
            try out.writeAll(",\"file\":");
            try jsonString(out, path);
            try out.writeAll(",\"error\":\"flatten\"}\n");
            continue;
        };
        defer flat.deinit(allocator);

        const rows = try fn_size_guard.measure(allocator, &flat);
        defer allocator.free(rows);
        try out.writeAll("{\"ok\":true,\"corpus\":");
        try jsonString(out, corpus);
        try out.writeAll(",\"file\":");
        try jsonString(out, path);
        try out.print(",\"total\":{d},\"funcs\":[", .{flat.instructions.len});
        for (rows, 0..) |row, i| {
            if (i != 0) try out.writeByte(',');
            try out.writeByte('[');
            try jsonString(out, row.name);
            try out.print(",{d}]", .{row.size});
        }
        try out.writeAll("]}\n");
    }
}
