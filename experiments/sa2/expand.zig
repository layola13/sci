//! Back-compat shim. The expander is now the formal toolchain component at
//! `src/sa2/expand.zig`; acceptance scripts call that path directly. This file
//! only re-exports it so older invocations (`zig build-exe experiments/sa2/expand.zig`)
//! keep working. Unit tests live with the formal component.

const formal = @import("../../src/sa2/expand.zig");

pub const main = formal.main;
pub const expander_version = formal.expander_version;
pub const Diag = formal.Diag;
pub const Expansion = formal.Expansion;
pub const expandSource = formal.expandSource;
