const std = @import("std");

/// Process-wide bypass for the toolchain warm disk caches (faces F/G,
/// contract §3 rule 7, Muse §7 ruling 4).
///
/// The std-flatten disk layers (face F: expanded imports + verify
/// verdicts, `src/cli/cache.zig` root) and the tree-digest disk cache
/// (face G: `src/pkg/tree_digest_cache.zig`) are toolchain-level warm
/// caches: they survive `sa cache clean` and `--no-incremental` used
/// to leave them warm, so a stale entry could make a fresh build skip
/// work it should redo (face G can even pollute the project build key
/// through the std-tree digest). When this switch is set, every lookup
/// in those caches reports a miss and every store is skipped; the
/// build recomputes from source. The in-process memory maps need no
/// guard: a fresh `sa` process starts cold, and the tree-digest memo
/// revalidates against a fresh stat walk on every call.
///
/// Set once, when the host parses `--no-incremental`
/// (`src/cli/options.zig`): that is the host spelling of the top-level
/// `--no-cache` request — the plugin forwards its own `--no-cache` to
/// the host as `--no-incremental`, so all three entry paths (direct
/// host build, `sa sla … --no-cache`, `sa build-exe --no-incremental`)
/// converge on this one switch. It is never cleared: in a long-lived
/// process (daemon) a later plain build would also bypass, which is
/// safe (slower, never stale) and matches the "lookup as miss" form.
///
/// Tests set and restore this directly; it starts clear in every
/// process, including test binaries.
pub var bypassed: std.atomic.Value(bool) = std.atomic.Value(bool).init(false);

pub fn setWarmCacheBypass() void {
    bypassed.store(true, .release);
}

pub fn warmCacheBypassed() bool {
    return bypassed.load(.acquire);
}
