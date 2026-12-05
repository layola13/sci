// Knife-2 acceptance tests (R1752; Muse 23684 裁定 C_disk_digest):
// the tree-digest disk cache in src/pkg/tree_digest_cache.zig, wired
// into packageTreeHash (src/pkg/resolver.zig) and stdTreeDigest
// (src/cli/source_tree.zig).
//
// Run directly (a+c recipe for direct `zig test`, cf. knife1_tests.zig):
//   zig test --dep sio --dep build_options -Mroot=src/knife2_tests.zig \
//     -Msio=src/sa_io.zig -Mbuild_options=/tmp/build_options_test.zig -lc
// Kept as its own root on purpose: src/cli/cli_tests.zig is currently
// uncompilable against this tree (stale references, see knife1_tests.zig),
// so the knife-2 tests must not depend on that file.
//
// Every test redirects the disk cache into a fresh tmp dir
// (SA_TREE_DIGEST_CACHE_DIR, same setenv/restore shape as
// src/incr_verify.zig), so no test touches ~/.cache/sa/tree-digest.
const std = @import("std");
const sio = @import("sio");
const build_options = @import("build_options");
const tree_digest_cache = @import("pkg/tree_digest_cache.zig");
const warm_cache_bypass = @import("pkg/warm_cache_bypass.zig");
const packageTreeHash = @import("pkg/resolver.zig").packageTreeHash;
const stdTreeDigest = @import("cli/source_tree.zig").stdTreeDigest;
const source_tree = @import("cli/source_tree.zig");
const TmpWorkDir = @import("cli/types.zig").TmpWorkDir;

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn unsetenv(name: [*:0]const u8) c_int;

/// Redirect SA_TREE_DIGEST_CACHE_DIR at a fresh tmp dir for one test and
/// restore the previous value (or unset) afterwards.
const TestTreeDigestCacheDir = struct {
    old: ?[]u8,
    tmp: TmpWorkDir,

    fn init(allocator: std.mem.Allocator) !TestTreeDigestCacheDir {
        var tmp = try TmpWorkDir.init();
        errdefer tmp.cleanup();
        const rel_cache = try std.fmt.allocPrint(allocator, ".zig-cache/tmp/{s}/treecache", .{tmp.sub_path});
        defer allocator.free(rel_cache);
        try sio.cwd().makePath(rel_cache);
        const abs_cache = try sio.cwd().realpathAlloc(allocator, rel_cache);
        defer allocator.free(abs_cache);
        const old = sio.getEnvVarOwned(allocator, "SA_TREE_DIGEST_CACHE_DIR") catch |err| switch (err) {
            error.EnvironmentVariableNotFound => null,
            else => return err,
        };
        errdefer if (old) |o| allocator.free(o);
        try setTreeDigestCacheDirEnv(allocator, abs_cache);
        return .{ .old = old, .tmp = tmp };
    }

    fn deinit(self: *TestTreeDigestCacheDir, allocator: std.mem.Allocator) void {
        if (self.old) |o| {
            setTreeDigestCacheDirEnv(allocator, o) catch {};
            allocator.free(o);
        } else {
            const name_z = allocator.dupeSentinel(u8, "SA_TREE_DIGEST_CACHE_DIR", 0) catch return;
            defer allocator.free(name_z);
            _ = unsetenv(name_z);
        }
        self.tmp.cleanup();
    }

    /// Absolute path of this test's cache dir (for entry-file surgery and
    /// for comparing against treeDigestCacheDir, which returns absolute).
    fn dirPath(self: *const TestTreeDigestCacheDir, allocator: std.mem.Allocator) ![]u8 {
        const rel = try std.fmt.allocPrint(allocator, ".zig-cache/tmp/{s}/treecache", .{self.tmp.sub_path});
        defer allocator.free(rel);
        return try sio.cwd().realpathAlloc(allocator, rel);
    }
};

fn setTreeDigestCacheDirEnv(allocator: std.mem.Allocator, value: []const u8) !void {
    const name_z = try allocator.dupeSentinel(u8, "SA_TREE_DIGEST_CACHE_DIR", 0);
    defer allocator.free(name_z);
    const value_z = try allocator.dupeSentinel(u8, value, 0);
    defer allocator.free(value_z);
    if (setenv(name_z, value_z, 1) != 0) return error.SetEnvFailed;
}

fn knife2WriteFile(path: []const u8, bytes: []const u8) !void {
    if (std.fs.path.dirname(path)) |dir| try sio.cwd().makePath(dir);
    var file = try sio.cwd().createFile(path, .{ .truncate = true });
    defer file.close();
    try file.writeAll(bytes);
}

/// Join tree + relative path, write, and free the joined path (the
/// testing allocator fails a test on leaked allocations).
fn knife2WriteTreeFile(allocator: std.mem.Allocator, tree: []const u8, rel: []const u8, bytes: []const u8) !void {
    const path = try std.fs.path.join(allocator, &.{ tree, rel });
    defer allocator.free(path);
    try knife2WriteFile(path, bytes);
}

fn knife2TreePath(allocator: std.mem.Allocator, tmp: *TmpWorkDir, name: []const u8) ![]u8 {
    return try std.fmt.allocPrint(allocator, ".zig-cache/tmp/{s}/{s}", .{ tmp.sub_path, name });
}

fn knife2LookupHits() usize {
    return tree_digest_cache.tree_digest_disk_lookup_hits.load(.monotonic);
}

fn knife2Stores() usize {
    return tree_digest_cache.tree_digest_disk_stores.load(.monotonic);
}

test "knife2: packageTreeHash and stdTreeDigest agree on a plain tree" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const tree = try knife2TreePath(allocator, &cache_dir.tmp, "tree-agree");
    defer allocator.free(tree);
    try knife2WriteTreeFile(allocator, tree, "a.sa", "hello\n");
    try knife2WriteTreeFile(allocator, tree, "sub/b.sa", "world\n");
    try knife2WriteTreeFile(allocator, tree, "c.txt", "x");

    const d1 = try packageTreeHash(allocator, tree);
    const d2 = (try stdTreeDigest(allocator, tree)).?;
    try std.testing.expectEqualSlices(u8, &d1, &d2);
}

test "knife2: same value on the real sa_std tree" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const std_root = try std.fs.path.join(allocator, &.{ build_options.repo_root, "sa_std" });
    defer allocator.free(std_root);

    const hits_before = knife2LookupHits();
    const d1 = try packageTreeHash(allocator, std_root);
    const d2 = (try stdTreeDigest(allocator, std_root)).?;
    try std.testing.expectEqualSlices(u8, &d1, &d2);
    // Second calls must come from disk (packageTreeHash has no memo;
    // stdTreeDigest's memo is reset first so its disk path is forced).
    source_tree.std_tree_digest_cache = null;
    const d1b = try packageTreeHash(allocator, std_root);
    const d2b = (try stdTreeDigest(allocator, std_root)).?;
    try std.testing.expectEqualSlices(u8, &d1, &d1b);
    try std.testing.expectEqualSlices(u8, &d2, &d2b);
    try std.testing.expect(knife2LookupHits() > hits_before);
}

test "knife2: precompiled and symlink files make the two digests differ (separate namespaces)" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const tree = try knife2TreePath(allocator, &cache_dir.tmp, "tree-diverge");
    defer allocator.free(tree);
    try knife2WriteTreeFile(allocator, tree, "a.sa", "hello\n");
    // packageTreeHash skips precompiled artifacts; stdTreeDigest counts them.
    try knife2WriteTreeFile(allocator, tree, "x.so", "blob\n");
    // packageTreeHash skips symlinks; stdTreeDigest counts symlink-to-file.
    const link_path = try std.fs.path.join(allocator, &.{ tree, "link.sa" });
    defer allocator.free(link_path);
    try sio.cwd().symLink("a.sa", link_path, .{ .is_directory = false });

    const d1 = try packageTreeHash(allocator, tree);
    const d2 = (try stdTreeDigest(allocator, tree)).?;
    try std.testing.expect(!std.mem.eql(u8, &d1, &d2));
    // Each digest is still stable across calls (its own namespace entry).
    const d1b = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d1, &d1b);
    source_tree.std_tree_digest_cache = null;
    const d2b = (try stdTreeDigest(allocator, tree)).?;
    try std.testing.expectEqualSlices(u8, &d2, &d2b);
}

test "knife2: disk round-trip, tree change recomputes, corrupt entry is a miss" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const tree = try knife2TreePath(allocator, &cache_dir.tmp, "tree-roundtrip");
    defer allocator.free(tree);
    const a_path = try std.fs.path.join(allocator, &.{ tree, "a.sa" });
    defer allocator.free(a_path);
    try knife2WriteFile(a_path, "one\n");
    try knife2WriteTreeFile(allocator, tree, "b.sa", "two\n");

    const hits0 = knife2LookupHits();
    const stores0 = knife2Stores();
    const d1 = try packageTreeHash(allocator, tree);
    try std.testing.expect(knife2Stores() > stores0);
    // Second call: no in-process memo exists for packageTreeHash, so a
    // hit here can only have come from disk.
    const d1b = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d1, &d1b);
    try std.testing.expect(knife2LookupHits() > hits0);

    // Tree change (size changes) recomputes to a different digest...
    try knife2WriteFile(a_path, "one-more\n");
    const d2 = try packageTreeHash(allocator, tree);
    try std.testing.expect(!std.mem.eql(u8, &d1, &d2));
    // ...and the new digest is then cached too.
    const d2b = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d2, &d2b);

    // Corrupt the entry file: the next call must miss, recompute, and
    // return the correct digest (never the corrupt bytes, never an error).
    const root_real = try sio.cwd().realpathAlloc(allocator, tree);
    defer allocator.free(root_real);
    const entry_path = tree_digest_cache.treeDigestEntryPath(allocator, tree_digest_cache.tree_digest_namespace_package, root_real).?;
    defer allocator.free(entry_path);
    const hits_before_corrupt = knife2LookupHits();
    try knife2WriteFile(entry_path, "this is not a tree-digest entry\n");
    const d3 = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d2, &d3);
    try std.testing.expectEqual(knife2LookupHits(), hits_before_corrupt);

    // A deleted entry file is likewise just a miss.
    try sio.cwd().deleteFile(entry_path);
    const d4 = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d2, &d4);
}

test "knife2: oversize file is never cached" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const tree = try knife2TreePath(allocator, &cache_dir.tmp, "tree-oversize");
    defer allocator.free(tree);
    const big = try allocator.alloc(u8, 17 * 1024 * 1024);
    defer allocator.free(big);
    @memset(big, 'z');
    try knife2WriteTreeFile(allocator, tree, "big.sa", big);

    // A file over the 16MB cap fails the tree hash...
    try std.testing.expectError(error.PackageNotResolved, packageTreeHash(allocator, tree));
    // ...and must not leave a disk entry behind.
    const root_real = try sio.cwd().realpathAlloc(allocator, tree);
    defer allocator.free(root_real);
    const entry_path = tree_digest_cache.treeDigestEntryPath(allocator, tree_digest_cache.tree_digest_namespace_package, root_real).?;
    defer allocator.free(entry_path);
    try std.testing.expectError(error.FileNotFound, sio.cwd().openFile(entry_path, .{}));

    // Shrink the file: the tree now hashes fine and caches normally.
    try knife2WriteTreeFile(allocator, tree, "big.sa", "small\n");
    const d1 = try packageTreeHash(allocator, tree);
    const d1b = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d1, &d1b);
}

test "knife2: disk layer rejects malformed entries" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const files = [_]tree_digest_cache.TreeDigestFileStat{
        .{ .path = "a.sa", .mtime_ns = 123456789, .size = 5 },
        .{ .path = "sub/b.sa", .mtime_ns = 987654321, .size = 9 },
    };
    var digest: [32]u8 = undefined;
    @memset(&digest, 0xab);
    const namespace = "test-ns";
    const root_real = "/nonexistent/root/for/disk-layer-test";

    const entry_path = tree_digest_cache.treeDigestEntryPath(allocator, namespace, root_real).?;
    defer allocator.free(entry_path);

    tree_digest_cache.treeDigestDiskStore(allocator, namespace, root_real, &files, digest);
    const hit = tree_digest_cache.treeDigestDiskLookup(allocator, namespace, root_real, &files);
    try std.testing.expect(hit != null);
    try std.testing.expectEqualSlices(u8, &digest, &hit.?);

    const bad_cases = [_][]const u8{
        "wrong-magic\n" ++ "abababababababababababababababababababababababababababababababab" ++ "\n2\n123456789 5 a.sa\n987654321 9 sub/b.sa\n",
        "sa-tree-digest-v1\nnot-hex-at-all-not-hex-at-all-not-hex-at-all-no\n2\n123456789 5 a.sa\n987654321 9 sub/b.sa\n",
        "sa-tree-digest-v1\n" ++ "abababababababababababababababababababababababababababababababab" ++ "\n1\n123456789 5 a.sa\n987654321 9 sub/b.sa\n",
        "sa-tree-digest-v1\n" ++ "abababababababababababababababababababababababababababababababab" ++ "\n2\n123456789 5 a.sa\n",
        "sa-tree-digest-v1\n" ++ "abababababababababababababababababababababababababababababababab" ++ "\n2\n123456789 6 a.sa\n987654321 9 sub/b.sa\n",
        "sa-tree-digest-v1\n" ++ "abababababababababababababababababababababababababababababababab" ++ "\n2\n123456789 5 a.sa\n987654321 9 sub/b.sa\ntrailing-junk\n",
        "",
    };
    for (bad_cases) |bad| {
        try knife2WriteFile(entry_path, bad);
        try std.testing.expect(tree_digest_cache.treeDigestDiskLookup(allocator, namespace, root_real, &files) == null);
    }

    // Re-storing after corruption works: nothing is poisoned.
    tree_digest_cache.treeDigestDiskStore(allocator, namespace, root_real, &files, digest);
    const hit2 = tree_digest_cache.treeDigestDiskLookup(allocator, namespace, root_real, &files);
    try std.testing.expect(hit2 != null);
    try std.testing.expectEqualSlices(u8, &digest, &hit2.?);
}

test "knife2: concurrent writers agree and leave a valid entry" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const tree = try knife2TreePath(allocator, &cache_dir.tmp, "tree-concurrent");
    defer allocator.free(tree);
    try knife2WriteTreeFile(allocator, tree, "a.sa", "concurrent\n");
    try knife2WriteTreeFile(allocator, tree, "b.sa", "writers\n");

    const expected = try packageTreeHash(allocator, tree);

    const Worker = struct {
        tree: []const u8,
        digest: ?[32]u8 = null,
        err: ?anyerror = null,
        fn run(self: *@This()) void {
            var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer arena.deinit();
            for (0..3) |_| {
                const d = packageTreeHash(arena.allocator(), self.tree) catch |e| {
                    self.err = e;
                    return;
                };
                if (self.digest) |prev| {
                    if (!std.mem.eql(u8, &prev, &d)) {
                        self.err = error.DigestMismatch;
                        return;
                    }
                } else {
                    self.digest = d;
                }
            }
        }
    };
    var workers = [_]Worker{
        .{ .tree = tree },
        .{ .tree = tree },
        .{ .tree = tree },
        .{ .tree = tree },
    };
    var threads: [4]std.Thread = undefined;
    for (&workers, 0..) |*w, i| {
        threads[i] = try std.Thread.spawn(.{}, Worker.run, .{w});
    }
    for (&threads) |*t| t.join();
    for (&workers) |*w| {
        try std.testing.expect(w.err == null);
        try std.testing.expect(w.digest != null);
        try std.testing.expectEqualSlices(u8, &expected, &w.digest.?);
    }
    // The entry left behind parses and serves the same digest.
    const again = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &expected, &again);
}

test "knife2: cache dir is a toolchain dir outside the clean set" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    // The env override is honored exactly (this is also what the tests above use).
    const dir = tree_digest_cache.treeDigestCacheDir(allocator).?;
    defer allocator.free(dir);
    const expect_dir = try cache_dir.dirPath(allocator);
    defer allocator.free(expect_dir);
    try std.testing.expectEqualStrings(expect_dir, dir);
    try std.testing.expect(!std.mem.containsAtLeast(u8, dir, 1, "frontend"));
    try std.testing.expect(!std.mem.containsAtLeast(u8, dir, 1, ".sa_cache"));
}

test "knife2: warm-cache bypass (contract §3 rule 7) misses lookups and skips stores" {
    const allocator = std.testing.allocator;
    var cache_dir = try TestTreeDigestCacheDir.init(allocator);
    defer cache_dir.deinit(allocator);

    const tree = try knife2TreePath(allocator, &cache_dir.tmp, "tree-bypass");
    defer allocator.free(tree);
    try knife2WriteTreeFile(allocator, tree, "a.sa", "one\n");

    // Populate the disk entry first (no bypass): the second call can
    // only hit via disk (packageTreeHash has no in-process memo).
    const d1 = try packageTreeHash(allocator, tree);
    const d1b = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d1, &d1b);

    // Under the bypass the disk layer must miss even though a valid
    // entry sits on disk — the digest still comes back correct
    // (recomputed from contents), with no lookup hit and no store.
    warm_cache_bypass.setWarmCacheBypass();
    defer warm_cache_bypass.bypassed.store(false, .release);
    const hits0 = knife2LookupHits();
    const stores0 = knife2Stores();
    const d2 = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d1, &d2);
    try std.testing.expectEqual(knife2LookupHits(), hits0);
    try std.testing.expectEqual(knife2Stores(), stores0);

    // A compute under the bypass must leave nothing behind: delete the
    // entry, recompute under the bypass, then the entry file is still
    // absent (and no store was counted).
    const root_real = try sio.cwd().realpathAlloc(allocator, tree);
    defer allocator.free(root_real);
    const entry_path = tree_digest_cache.treeDigestEntryPath(allocator, tree_digest_cache.tree_digest_namespace_package, root_real).?;
    defer allocator.free(entry_path);
    try sio.cwd().deleteFile(entry_path);
    const d3 = try packageTreeHash(allocator, tree);
    try std.testing.expectEqualSlices(u8, &d1, &d3);
    try std.testing.expectError(error.FileNotFound, sio.cwd().openFile(entry_path, .{}));
    try std.testing.expectEqual(knife2Stores(), stores0);
}
