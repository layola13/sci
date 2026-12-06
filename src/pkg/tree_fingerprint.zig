// SEG-89: one shared definition of a tree fingerprint and its hash.
//
// A fingerprint is the sorted list of (relative path, mtime_ns, size) for
// every file a tree digest covers. It is an *identity* check, never part
// of the content digest itself; both the runtime disk layer
// (tree_digest_cache.zig) and the build-time precomputation
// (build/precomputed_tree_digest.zig) use this exact hash so a
// build-time digest can be reused at runtime only when the same tree is
// present.
const std = @import("std");

pub const FileStat = struct {
    path: []const u8,
    mtime_ns: i128,
    size: u64,
};

/// Hash every fingerprint entry. Covering path, mtime and size of every
/// file means an added/removed/renamed/resized file (or a touched file)
/// invalidates the key. An equal-length rewrite with a restored mtime is
/// the same pre-existing limitation as the original disk cache.
pub fn hashFiles(files: []const FileStat) [32]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    for (files) |f| {
        hasher.update(f.path);
        hasher.update(&[_]u8{0});
        var buf: [96]u8 = undefined;
        const pair = std.fmt.bufPrint(&buf, "{d} {d}\n", .{ f.mtime_ns, f.size }) catch unreachable;
        hasher.update(pair);
    }
    var out: [32]u8 = undefined;
    hasher.final(&out);
    return out;
}

pub fn bytesToHex(bytes: [32]u8) [64]u8 {
    return std.fmt.bytesToHex(bytes, .lower);
}
