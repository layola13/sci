//! Task 52 benchmark driver.  Kept deliberately small: the .sa program that
//! calls sa_json_bench_run is only a handful of instructions, so large-function
//! build issues (MEM-EXT) cannot affect the measured workload.
//!
//! Modes:
//!   0 = DOM parse + fixed field-read checksum (sa_json_parse semantics)
//!   1 = pure tokenization with the existing std.json.Scanner (pre-change)
//!   2 = scalar structural scan (differential twin, added in step 2)
//!   3 = SIMD structural scan (added in step 2)
//!   4 = instrumentation: one scalar + one SIMD scan, prints INSTR counters
//!       (counters are compiled in only when json_config.instrument is true)
const std = @import("std");
const sio = @import("sio");
const sa_std = @import("../sa_std.zig");

const JsonScannerHandle = @import("json_scan.zig").JsonScannerHandle;
const tokenTextSlice = @import("text_util.zig").tokenTextSlice;

fn modeName(mode: u64) []const u8 {
    return switch (mode) {
        0 => "parse",
        1 => "scan-std",
        2 => "scan-scalar",
        3 => "scan-simd",
        4 => "instrument",
        else => "unknown",
    };
}

fn sumValue(value: std.json.Value) u64 {
    var acc: u64 = 0;
    switch (value) {
        .object => |object| {
            var iter = object.iterator();
            while (iter.next()) |entry| {
                acc += entry.key_ptr.*.len +% sumValue(entry.value_ptr.*);
            }
        },
        .array => |array| {
            for (array.items) |child| acc +%= sumValue(child);
        },
        .string => |s| acc +%= s.len,
        .integer => |n| acc +%= @as(u64, @bitCast(n)),
        .float => |n| acc +%= @as(u64, @bitCast(@as(i64, @intFromFloat(n)))),
        .number_string => |s| acc +%= s.len,
        .bool => |b| acc +%= @intFromBool(b),
        .null => {},
    }
    return acc;
}

fn parseOnce(data: []const u8) u64 {
    const doc = sa_std.jsonDocumentFromSlice(std.heap.page_allocator, data) catch return 0;
    defer doc.release();
    return sumValue(doc.parsed.value);
}

fn scanStdOnce(data: []const u8) u64 {
    const handle = JsonScannerHandle.initCompleteInput(std.heap.page_allocator, data) catch return 0;
    defer handle.destroy();
    var acc: u64 = 0;
    while (true) {
        const token = handle.scanner.next() catch return acc;
        const text = tokenTextSlice(token) orelse "";
        acc +%= text.len;
        acc +%= 1;
        switch (token) {
            .end_of_document => break,
            else => {},
        }
    }
    return acc;
}

fn scanStructOnce(data: []const u8, out: []u64, comptime simd: bool) u64 {
    const n = if (simd)
        @import("json.zig").sa_json_scan_simd(data.ptr, data.len, out.ptr, out.len)
    else
        @import("json.zig").sa_json_scan_scalar(data.ptr, data.len, out.ptr, out.len);
    if (n <= 0) return 0;
    var acc: u64 = 0;
    for (out[0..@intCast(n)]) |token| acc +%= token;
    return acc;
}

/// Mode 4: discriminating measurement helper.  The counters themselves are
/// compile-time gated by json_config.instrument; this mode just resets and
/// dumps them for the scalar and SIMD scan of the same input.  INSTR lines are
/// ignored by run_bench.py's BENCH-line parser.
fn instrumentOnce(data: []const u8, out: []u64) u64 {
    const jscan = @import("json.zig");
    std.debug.print("INSTR,config,{d},{d}\n", .{ @intFromBool(jscan.instrument_enabled), jscan.struct_lanes });
    jscan.resetScanStats();
    const scalar_acc = scanStructOnce(data, out, false);
    var s = jscan.scan_stats;
    std.debug.print("INSTR,scalar,{d},{d},{d},{d},{d},{d},{d},{d},{d}\n", .{
        s.reset_reloads, s.reset_in_block, s.block_loads, s.string_block_loads, s.tokens,
        s.strings_total, s.simd_string_paths, s.escapes, scalar_acc,
    });
    jscan.resetScanStats();
    const simd_acc = scanStructOnce(data, out, true);
    s = jscan.scan_stats;
    std.debug.print("INSTR,simd,{d},{d},{d},{d},{d},{d},{d},{d},{d}\n", .{
        s.reset_reloads, s.reset_in_block, s.block_loads, s.string_block_loads, s.tokens,
        s.strings_total, s.simd_string_paths, s.escapes, simd_acc,
    });
    return simd_acc;
}

fn runOnce(data: []const u8, out: []u64, mode: u64) u64 {
    return switch (mode) {
        0 => parseOnce(data),
        1 => scanStdOnce(data),
        2 => scanStructOnce(data, out, false),
        3 => scanStructOnce(data, out, true),
        4 => instrumentOnce(data, out),
        else => 0,
    };
}

pub fn sa_json_bench_run(path_ptr: ?[*]const u8, path_len: u64, mode: u64, iters: u64) u64 {
    const path = (path_ptr orelse return 0)[0..@intCast(path_len)];
    const data = sio.cwd().readFileAlloc(std.heap.page_allocator, path, 64 * 1024 * 1024) catch return 0;
    defer std.heap.page_allocator.free(data);
    const out = std.heap.page_allocator.alloc(u64, data.len + 1) catch return 0;
    defer std.heap.page_allocator.free(out);
    var acc = runOnce(data, out, mode); // untimed warm-up
    const t0 = sio.nanoTimestamp();
    var i: u64 = 0;
    while (i < iters) : (i += 1) acc +%= runOnce(data, out, mode);
    const ns: u64 = @intCast(@max(0, sio.nanoTimestamp() - t0));
    std.debug.print("BENCH,{s},{d},{d},{d},{d}\n", .{ modeName(mode), data.len, iters, ns, acc });
    return acc;
}
