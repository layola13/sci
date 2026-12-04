//! Single-function size guard (51d).
//!
//! Measurement point: the flattener's `FlattenResult` immediately after
//! `flattenFileWithContextAndPackages` and before proof-elimination, hashing,
//! verification and any backend emission. Macros (including EXPAND-derived
//! code) are already flattened here, so the unit counted is a flattened SA
//! instruction, not a source line.
//!
//! A function's size is the half-open instruction-index span
//! `[entry_inst_idx, next_entry_inst_idx)`; the last function extends to
//! `instructions.len`. The span includes the declaring `func_decl`
//! instruction. This is the same metric the census tool reports.

const std = @import("std");
const flattener = @import("flattener.zig");
const trap = @import("common/trap.zig");

pub const DEFAULT_INFO: u32 = 2000;
pub const DEFAULT_WARN: u32 = 3000;
pub const DEFAULT_ERROR: u32 = 10000;

pub const FIX_HINT = "split the function into smaller units, or replace mechanical repetition with a loop or a shared helper";

pub const Limits = struct {
    info: u32 = DEFAULT_INFO,
    warn: u32 = DEFAULT_WARN,
    err: u32 = DEFAULT_ERROR,
    /// True when at least one threshold came from an explicit CLI flag.
    custom: bool = false,

    pub fn valid(self: Limits) bool {
        return self.info > 0 and self.warn > self.info and self.err > self.warn;
    }
};

pub const Measurement = struct {
    name: []const u8,
    size: u32,
    entry: u32,
};

pub fn measure(allocator: std.mem.Allocator, flat: *const flattener.FlattenResult) ![]Measurement {
    var out: std.array_list.Managed(Measurement) = .init(allocator);
    errdefer out.deinit();
    const sigs = flat.function_sigs;
    for (sigs, 0..) |sig, i| {
        const start: usize = sig.entry_inst_idx;
        const end: usize = if (i + 1 < sigs.len)
            @as(usize, sigs[i + 1].entry_inst_idx)
        else
            flat.instructions.len;
        const size: u32 = if (end > start) @intCast(end - start) else 0;
        try out.append(.{ .name = sig.name, .size = size, .entry = sig.entry_inst_idx });
    }
    return out.toOwnedSlice();
}

fn diagnosticText(
    allocator: std.mem.Allocator,
    severity: []const u8,
    name: []const u8,
    size: u32,
    limit: u32,
    limits: Limits,
) ![]const u8 {
    return std.fmt.allocPrint(
        allocator,
        "fn-size-guard: {s}: function '{s}' has {d} instructions (limit {d}; effective thresholds info={d}/warn={d}/error={d}); {s}\n",
        .{ severity, name, size, limit, limits.info, limits.warn, limits.err, FIX_HINT },
    );
}

fn emit(writer: ?*std.Io.Writer, text: []const u8) void {
    if (writer) |w| w.writeAll(text) catch {};
}

/// Returns a trap report when at least one function exceeds the error tier.
/// Info/warning tiers emit diagnostics but never interrupt compilation.
/// Ownership note: on the error path `report.message` and `report.function`
/// are heap allocations owned by the caller (the CLI exits immediately;
/// callers that continue must free them).
pub fn check(
    allocator: std.mem.Allocator,
    flat: *const flattener.FlattenResult,
    source_path: []const u8,
    limits: Limits,
    writer: ?*std.Io.Writer,
) !?trap.TrapReport {
    if (!limits.valid()) return error.InvalidFnSizeThresholds;
    if (limits.custom) {
        const trace = try std.fmt.allocPrint(
            allocator,
            "fn-size-guard: effective thresholds info={d}/warn={d}/error={d} (custom)\n",
            .{ limits.info, limits.warn, limits.err },
        );
        defer allocator.free(trace);
        emit(writer, trace);
    }

    const rows = try measure(allocator, flat);
    defer allocator.free(rows);

    var result: ?trap.TrapReport = null;
    for (rows) |row| {
        if (row.size <= limits.info) continue;
        if (row.size > limits.err) {
            if (result != null) continue; // loud rejection, one canonical report
            const msg = try diagnosticText(allocator, "error", row.name, row.size, limits.err, limits);
            var report: trap.TrapReport = .{
                .trap = .fn_size_limit_exceeded,
                .trap_code = trap.trapCode(.fn_size_limit_exceeded),
                .line = 0,
                .source_line = 0,
                .message = std.mem.trimEnd(u8, msg, "\n"),
            };
            report.function = try allocator.dupe(u8, row.name);
            report.file = try allocator.dupe(u8, source_path);
            result = report;
        } else if (row.size > limits.warn) {
            const text = try diagnosticText(allocator, "warning", row.name, row.size, limits.warn, limits);
            defer allocator.free(text);
            emit(writer, text);
        } else {
            const text = try diagnosticText(allocator, "info", row.name, row.size, limits.info, limits);
            defer allocator.free(text);
            emit(writer, text);
        }
    }
    return result;
}

test "limits defaults and monotonicity" {
    try std.testing.expect((Limits{}).valid());
    try std.testing.expect(!(Limits{ .warn = 100 }).valid());
    try std.testing.expect(!(Limits{ .info = 0 }).valid());
    try std.testing.expect((Limits{ .info = 10, .warn = 20, .err = 100, .custom = true }).valid());
}
