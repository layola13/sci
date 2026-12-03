//! src/sa2/import_cache.zig — import-time `.sa2` expansion and its cache.
//!
//! Called from the single hook in src/flattener/injectimportedfile.zig
//! (`materializeImportedSource`). Only paths ending in `.sa2` take this path;
//! `.sa`/`.sai`/`.sal` imports are returned untouched, byte for byte.
//!
//! Cache key = hex(sha256("sa2-import-v1" || 0 || expander_version || 0 ||
//! sha256(.sa2 source bytes))). Both invalidation dimensions are in the key:
//! editing the source or bumping the expander version produces a new key, so
//! no explicit eviction is needed (stale entries simply become unreachable).
//!
//! The cache directory is `$SA2_CACHE_DIR` when set, otherwise
//! `<cwd>/.sa_cache/sa2`. One file per key contains exactly the expanded SA
//! text. Expansion failures are never cached. Tracing goes to stderr under
//! `SA2_TRACE_IMPORTS=1` (or the flattener's existing `SAASM_TRACE_IMPORTS`
//! spelling — see traceEnabled), as `[SA2] cache HIT/MISS/FAILED` lines.

const std = @import("std");
const sio = @import("sio");
const expand = @import("expand.zig");

pub const expander_version = expand.expander_version;
pub const Diag = expand.Diag;

const max_cached_bytes: usize = 64 * 1024 * 1024;

var cache_mutex: std.atomic.Mutex = .unlocked;

/// A path is an SA2 import only when its resolved entry path ends in `.sa2`.
/// The resolver already accepts such paths as ordinary relative files; no
/// resolver/spec/locator change is required.
pub fn isSa2Import(entry_path: []const u8) bool {
    return std.mem.endsWith(u8, entry_path, ".sa2");
}

fn envSet(allocator: std.mem.Allocator, name: []const u8) bool {
    const value = sio.getEnvVarOwned(allocator, name) catch return false;
    defer allocator.free(value);
    return value.len != 0 and !std.mem.eql(u8, value, "0") and
        !std.mem.eql(u8, value, "false") and !std.mem.eql(u8, value, "False");
}

fn traceEnabled(allocator: std.mem.Allocator) bool {
    return envSet(allocator, "SA2_TRACE_IMPORTS") or envSet(allocator, "SAASM_TRACE_IMPORTS");
}

/// Hex cache key for a slice of `.sa2` bytes. Exposed so tests and acceptance
/// scripts can locate the exact cache file a given source produces.
pub fn cacheKeyHex(source: []const u8) [64]u8 {
    return cacheKeyHexWithSai(source, &.{});
}

/// Segment 36: imported `.sai` contents participate in the cache key, so a
/// changed interface signature cannot reuse a stale expansion.
pub fn cacheKeyHexWithSai(source: []const u8, sai_sources: []const []const u8) [64]u8 {
    var source_hasher = std.crypto.hash.sha2.Sha256.init(.{});
    source_hasher.update(source);
    for (sai_sources) |sai| {
        source_hasher.update(&.{0});
        source_hasher.update(sai);
    }
    var source_hash: [32]u8 = undefined;
    source_hasher.final(&source_hash);
    return cacheKeyFromHash(source_hash);
}

fn cacheKeyFromHash(source_hash: [32]u8) [64]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    hasher.update("sa2-import-v1");
    hasher.update(&.{0});
    hasher.update(expander_version);
    hasher.update(&.{0});
    hasher.update(&source_hash);
    var out: [32]u8 = undefined;
    hasher.final(&out);
    return std.fmt.bytesToHex(out, .lower);
}

fn cacheDir(allocator: std.mem.Allocator) ![]u8 {
    if (sio.getEnvVarOwned(allocator, "SA2_CACHE_DIR")) |dir| {
        if (dir.len != 0) return dir;
        allocator.free(dir);
    } else |_| {}
    return try std.fs.path.join(allocator, &.{ ".sa_cache", "sa2" });
}

fn cacheFilePath(allocator: std.mem.Allocator, key_hex: []const u8) ![]u8 {
    const dir = try cacheDir(allocator);
    defer allocator.free(dir);
    return try std.fs.path.join(allocator, &.{ dir, key_hex });
}

/// Expand one imported `.sa2` module, using the on-disk cache when the source
/// bytes and expander version match a previous expansion. Returns an owned
/// slice of SA text. On expansion failure prints a loud diagnostic naming the
/// module, line and reason, then returns `error.Sa2ExpansionFailed`.
pub fn expandImportedSa2(
    allocator: std.mem.Allocator,
    source: []const u8,
    entry_path: []const u8,
) ![]u8 {
    // Segment 36: resolve `.sai` interfaces once for both the cache key and
    // the expansion. Resolution failures stay the flattener's business.
    const sai_sources = expand.collectSaiSources(allocator, entry_path, source) catch &.{};
    const key_hex = cacheKeyHexWithSai(source, sai_sources);
    const cache_path = try cacheFilePath(allocator, &key_hex);
    defer allocator.free(cache_path);

    while (!cache_mutex.tryLock()) std.Thread.yield() catch {};
    defer cache_mutex.unlock();

    const trace = traceEnabled(allocator);
    if (sio.cwd().readFileAlloc(allocator, cache_path, max_cached_bytes)) |cached| {
        if (trace) {
            std.debug.print("[SA2] cache HIT  {s} key={s} -> {s}\n", .{ entry_path, key_hex, cache_path });
        }
        return cached;
    } else |_| {}

    var diag = Diag{};
    const expansion = expand.expandSourceWithImports(allocator, source, &diag, .{ .sai = sai_sources }) catch |err| {
        if (diag.name().len != 0) {
            std.debug.print(
                "[SA2] expansion FAILED {s}:{d}: {s}: name '{s}' ({s})\n",
                .{ entry_path, diag.line_no, if (diag.msg.len != 0) diag.msg else "no diagnostic", diag.name(), @errorName(err) },
            );
        } else {
            std.debug.print(
                "[SA2] expansion FAILED {s}:{d}: {s} ({s})\n",
                .{ entry_path, diag.line_no, if (diag.msg.len != 0) diag.msg else "no diagnostic", @errorName(err) },
            );
        }
        return error.Sa2ExpansionFailed;
    };
    if (trace) {
        std.debug.print(
            "[SA2] cache MISS {s} key={s} -> {s} ({d} structured block(s))\n",
            .{ entry_path, key_hex, cache_path, expansion.structured_blocks },
        );
    }

    // Cache write is best effort: a failed write only costs a re-expansion.
    if (std.fs.path.dirname(cache_path)) |dir| sio.cwd().makePath(dir) catch {};
    if (sio.cwd().createFile(cache_path, .{ .truncate = true })) |file| {
        defer file.close();
        file.writeAll(expansion.text) catch {};
    } else |_| {}
    return expansion.text;
}
