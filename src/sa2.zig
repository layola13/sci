//! src/sa2.zig — SA2 toolchain facade.
//!
//! The expander is a normal compiler component: `expandSource` is the pure
//! text expansion used both by the standalone `sa2expand` CLI (`main`) and by
//! the import-time hook. `expandImportedSa2` is the cached, loud-failure wrapper
//! used when an `@import` resolves to a `.sa2` file.

const expand_mod = @import("sa2/expand.zig");
const import_cache = @import("sa2/import_cache.zig");

pub const expander_version = expand_mod.expander_version;
pub const Diag = expand_mod.Diag;
pub const Expansion = expand_mod.Expansion;
pub const expandSource = expand_mod.expandSource;
pub const main = expand_mod.main;

pub const isSa2Import = import_cache.isSa2Import;
pub const cacheKeyHex = import_cache.cacheKeyHex;
pub const expandImportedSa2 = import_cache.expandImportedSa2;
