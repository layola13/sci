pub const DceMode = enum {
    no,
    std,
    full,

    pub fn parse(text: []const u8) ?DceMode {
        if (std.mem.eql(u8, text, "no")) return .no;
        if (std.mem.eql(u8, text, "std")) return .std;
        if (std.mem.eql(u8, text, "full")) return .full;
        return null;
    }

    pub fn name(self: DceMode) []const u8 {
        return switch (self) {
            .no => "no",
            .std => "std",
            .full => "full",
        };
    }
};

/// CB 57 / asm-opt-basic. `off` is the default so every existing build-asm
/// caller keeps the pre-change byte stream until the four-way equivalence run
/// passes on the main session's box. Unknown spellings are rejected loudly.
pub const AsmOptMode = enum {
    off,
    basic,

    pub fn parse(text: []const u8) ?AsmOptMode {
        if (std.mem.eql(u8, text, "off")) return .off;
        if (std.mem.eql(u8, text, "basic")) return .basic;
        return null;
    }

    pub fn name(self: AsmOptMode) []const u8 {
        return switch (self) {
            .off => "off",
            .basic => "basic",
        };
    }
};

pub const EmitOptions = struct {
    debug: bool = false,
    wasm_compat: bool = false,
    jobs: ?usize = null,
    test_mode: bool = false,
    opt_level: u8 = 0,
    codegen_unit_index: ?usize = null,
    codegen_unit_count: usize = 1,
    function_task_index: ?usize = null,
    dce: DceMode = .std,
    std_root: ?[]const u8 = null,
    selected_test_names: []const []const u8 = &.{},
    target_triple: ?[]const u8 = null,
    /// EXPERIMENTAL: mark fadd/fmul/fsub/fdiv with LLVM 'fast' math flags so
    /// the optimizer can vectorize floating-point reductions (matmul 3x).
    /// Changes IEEE float semantics (reassociation / NaN); opt-in only.
    fast_math: bool = false,
};

const std = @import("std");

test "dce mode parsing" {
    try std.testing.expectEqual(DceMode.no, DceMode.parse("no").?);
    try std.testing.expectEqual(DceMode.std, DceMode.parse("std").?);
    try std.testing.expectEqual(DceMode.full, DceMode.parse("full").?);
    try std.testing.expect(DceMode.parse("bad") == null);
}
