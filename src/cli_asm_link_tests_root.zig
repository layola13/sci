//! Test entry point for src/cli/build_asm_link.zig (964).
//!
//! The real test root lives at src/cli/build_asm_link.zig, but a test
//! module rooted there has module root src/cli/, and that file imports
//! ../driver/zigcc.zig, which escapes that root (Zig 0.17 rejects it
//! with "import of file outside module path"). Rooting the test module
//! here (module root src/) keeps every relative import inside the module
//! path. The comptime block below pulls the real root file into the
//! compilation (same idea as src/pkg_core_tests_root.zig).
comptime {
    _ = @import("cli/build_asm_link.zig");
}
