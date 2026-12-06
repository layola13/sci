// SEG-89: build-time precomputation of the sa_std tree digest.
//
// This mirrors src/pkg/resolver.zig:packageTreeHash exactly: same walker
// exclusions, same sorted relative paths, same "path \0 bytes \0" hash
// stream. It additionally hashes the (path, mtime, size) fingerprint via
// src/pkg/tree_fingerprint.zig so the runtime can reuse this digest only
// while the same tree is present. Both values are injected through
// build_options and are *never* trusted on a fingerprint mismatch.
const std = @import("std");
const tree_fingerprint = @import("../src/pkg/tree_fingerprint.zig");

pub const Result = struct {
    tree_digest_hex: []u8,
    fingerprint_hex: []u8,
};

fn pathHasPrecompiledArtifact(name: []const u8) bool {
    var buf: [256]u8 = undefined;
    const lower = if (name.len <= buf.len) std.ascii.lowerString(&buf, name) else name;
    const ext = std.fs.path.extension(lower);
    const ignored = [_][]const u8{ ".so", ".dll", ".dylib", ".a", ".lib", ".whl", ".node" };
    for (ignored) |e| if (std.mem.eql(u8, ext, e)) return true;
    return false;
}

fn isIgnoredTreePath(path: []const u8) bool {
    const prefixes = [_][]const u8{
        ".zig-cache/", ".code_index/", "dist/", "artifacts/", "zig-out/", "zig-cache/",
    };
    for (prefixes) |p| if (std.mem.startsWith(u8, path, p)) return true;
    return false;
}

fn lessThan(_: void, lhs: []u8, rhs: []u8) bool {
    return std.mem.order(u8, lhs, rhs) == .lt;
}

pub fn compute(allocator: std.mem.Allocator, io: std.Io, root_abs: []const u8) !Result {
    var root = try std.Io.Dir.openDirAbsolute(io, root_abs, .{ .iterate = true });
    defer root.close(io);

    var entries = std.array_list.Managed([]u8).init(allocator);
    defer {
        for (entries.items) |e| allocator.free(e);
        entries.deinit();
    }
    var walker = try root.walk(allocator);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        switch (entry.kind) {
            .directory => {},
            .file => {
                if (isIgnoredTreePath(entry.path)) continue;
                if (pathHasPrecompiledArtifact(entry.basename)) continue;
                try entries.append(try allocator.dupe(u8, entry.path));
            },
            else => {},
        }
    }
    std.mem.sort([]u8, entries.items, {}, lessThan);

    var files = try allocator.alloc(tree_fingerprint.FileStat, entries.items.len);
    defer allocator.free(files);
    var content_hasher = std.crypto.hash.sha2.Sha256.init(.{});
    for (entries.items, 0..) |entry_path, i| {
        const stat = try root.statFile(io, entry_path, .{});
        files[i] = .{
            .path = entry_path,
            .mtime_ns = @intCast(stat.mtime.nanoseconds),
            .size = stat.size,
        };
        const bytes = try root.readFileAlloc(io, entry_path, allocator, .limited(16 * 1024 * 1024));
        defer allocator.free(bytes);
        for (entry_path) |c| content_hasher.update(&[_]u8{if (std.fs.path.isSep(c)) '/' else c});
        content_hasher.update(&[_]u8{0});
        content_hasher.update(bytes);
        content_hasher.update(&[_]u8{0});
    }

    var digest: [32]u8 = undefined;
    content_hasher.final(&digest);
    const fp = tree_fingerprint.hashFiles(files);
    return .{
        .tree_digest_hex = try allocator.dupe(u8, &tree_fingerprint.bytesToHex(digest)),
        .fingerprint_hex = try allocator.dupe(u8, &tree_fingerprint.bytesToHex(fp)),
    };
}
