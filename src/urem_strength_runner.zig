// Temporary test runner for the urem-strength module (dev only).
// `zig test` on a file treats its directory as the module root, so the
// module's own tests are run through this runner at src/ level, where
// the `../common/...` imports resolve.
pub const pass = @import("urem_strength/pass.zig");

test {
    _ = pass;
}
