const std = @import("std");
const sio = @import("src/sa_io.zig");
const emit_x86 = @import("src/emit_x86/mod.zig");

// Generated corpora can be tens of MB (e.g. 100k functions ~44 MB); 16 MB was
// an arbitrary cap that rejected valid input. Use a generous 1 GB ceiling.
const max_source_bytes: usize = 1024 * 1024 * 1024;

pub fn main(init: std.process.Init) void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var args_it = std.process.Args.Iterator.init(init.minimal.args);
    defer args_it.deinit();
    var argv = std.array_list.Managed([:0]u8).init(allocator);
    while (args_it.next()) |arg| argv.append(allocator.dupeSentinel(u8, arg, 0) catch {
        std.debug.print("out of memory\n", .{});
        std.process.exit(1);
    }) catch {
        std.debug.print("out of memory\n", .{});
        std.process.exit(1);
    };

    var emit_start = true;
    var input_idx: usize = 1;
    if (argv.items.len == 4 and std.mem.eql(u8, argv.items[1], "--lib")) {
        emit_start = false;
        input_idx = 2;
    }
    if (argv.items.len != input_idx + 2) {
        std.debug.print("usage: asm_emit [--lib] <input.sa> <output.asm>\n", .{});
        std.process.exit(1);
    }
    const input = argv.items[input_idx];
    const source = sio.cwd().readFileAlloc(allocator, input, max_source_bytes) catch |err| {
        std.debug.print("read {s}: {s}\n", .{ input, @errorName(err) });
        std.process.exit(1);
    };
    var aw: std.Io.Writer.Allocating = .init(allocator);
    emit_x86.emitSourceEx(allocator, source, &aw.writer, emit_start) catch |err| {
        std.debug.print("emit {s}: {s}\n", .{ input, @errorName(err) });
        std.process.exit(1);
    };
    const output = argv.items[input_idx + 1];
    const file = sio.cwd().createFile(output, .{ .truncate = true }) catch |err| {
        std.debug.print("create {s}: {s}\n", .{ output, @errorName(err) });
        std.process.exit(1);
    };
    defer file.close();
    file.writeAll(aw.writer.buffered()) catch |err| {
        std.debug.print("write {s}: {s}\n", .{ argv.items[2], @errorName(err) });
        std.process.exit(1);
    };
}
