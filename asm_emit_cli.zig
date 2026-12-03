const std = @import("std");
const sio = @import("src/sa_io.zig");
const emit_x86 = @import("src/emit_x86/mod.zig");

// Generated corpora can be tens of MB (e.g. 100k functions ~44 MB); 16 MB was
// an arbitrary cap that rejected valid input. Use a generous 1 GB ceiling.
const max_source_bytes: usize = 1024 * 1024 * 1024;

/// SLA-generated .sa files reference `EXPAND <macro>` whose `[MACRO]`
/// definitions live in `@import`-ed sa_std files, not in the emitted text.
/// The emitter only expands macros it can see in the same source, so collect
/// definitions from the (transitive) import graph and prepend them. Local
/// definitions still win because collectMacros() keeps the last definition.
fn collectImportedMacros(
    allocator: std.mem.Allocator,
    source: []const u8,
    base_dir: []const u8,
    out: *std.array_list.Managed(u8),
    seen: *std.StringHashMap(void),
) !void {
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (!std.mem.startsWith(u8, line, "@import")) continue;
        const q1 = std.mem.indexOfScalar(u8, line, '"') orelse continue;
        const rest = line[q1 + 1 ..];
        const q2 = std.mem.indexOfScalar(u8, rest, '"') orelse continue;
        const rel = rest[0..q2];
        if (rel.len == 0) continue;
        // Resolve relative to the importing file first, then to cwd (the
        // SLA-generated corpora import "sa_std/..." relative to the repo root).
        const candidates = [_][]const u8{
            try std.fs.path.join(allocator, &.{ base_dir, rel }),
            rel,
        };
        var text: ?[]const u8 = null;
        var found_dir: []const u8 = base_dir;
        for (candidates) |candidate| {
            if (seen.contains(candidate)) break;
            if (sio.cwd().readFileAlloc(allocator, candidate, max_source_bytes)) |t| {
                text = t;
                found_dir = std.fs.path.dirname(candidate) orelse base_dir;
                try seen.put(candidate, {});
                break;
            } else |_| {}
        }
        if (text == null) continue;
        const body = text.?;
        var in_macro = false;
        var def_lines = std.mem.splitScalar(u8, body, '\n');
        while (def_lines.next()) |draw| {
            const dl = std.mem.trim(u8, draw, " \t\r");
            if (std.mem.startsWith(u8, dl, "[MACRO]")) in_macro = true;
            if (in_macro) {
                try out.appendSlice(draw);
                try out.append('\n');
            }
            if (std.mem.startsWith(u8, dl, "[END_MACRO]")) in_macro = false;
        }
        try collectImportedMacros(allocator, body, found_dir, out, seen);
    }
}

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
    var enriched = std.array_list.Managed(u8).init(allocator);
    var seen = std.StringHashMap(void).init(allocator);
    collectImportedMacros(
        allocator,
        source,
        std.fs.path.dirname(input) orelse ".",
        &enriched,
        &seen,
    ) catch |err| {
        std.debug.print("imports {s}: {s}\n", .{ input, @errorName(err) });
        std.process.exit(1);
    };
    enriched.appendSlice(source) catch {
        std.debug.print("out of memory\n", .{});
        std.process.exit(1);
    };

    var aw: std.Io.Writer.Allocating = .init(allocator);
    emit_x86.emitSourceEx(allocator, enriched.items, &aw.writer, emit_start) catch |err| {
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
