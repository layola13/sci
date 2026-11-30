const std = @import("std");
const sio = @import("src/sa_io.zig");
const emit_x86 = @import("src/emit_x86/mod.zig");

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

    if (argv.items.len != 3) {
        std.debug.print("usage: asm_emit <input.sa> <output.asm>\n", .{});
        std.process.exit(1);
    }
    const source = sio.cwd().readFileAlloc(allocator, argv.items[1], 16 * 1024 * 1024) catch |err| {
        std.debug.print("read {s}: {s}\n", .{ argv.items[1], @errorName(err) });
        std.process.exit(1);
    };
    var aw: std.Io.Writer.Allocating = .init(allocator);
    emit_x86.emitSource(allocator, source, &aw.writer) catch |err| {
        std.debug.print("emit {s}: {s}\n", .{ argv.items[1], @errorName(err) });
        std.process.exit(1);
    };
    const file = sio.cwd().createFile(argv.items[2], .{ .truncate = true }) catch |err| {
        std.debug.print("create {s}: {s}\n", .{ argv.items[2], @errorName(err) });
        std.process.exit(1);
    };
    defer file.close();
    file.writeAll(aw.writer.buffered()) catch |err| {
        std.debug.print("write {s}: {s}\n", .{ argv.items[2], @errorName(err) });
        std.process.exit(1);
    };
}
