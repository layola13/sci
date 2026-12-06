// Knife-2 option C (R1752; Muse 23684 裁定 C_disk_digest): cross-process
// reuse of whole-tree content digests ("树摘要落盘复用").
//
// source_sha256 的定义完全不变 (整树内容哈希); 这里只改实现: 每棵树
// (以 canonical root 标识) 的摘要连同其文件清单指纹 (相对路径 + mtime
// + size) 存到 ~/.cache/sa/tree-digest/v1/ 下; 新进程先做 stat walk
// 校验指纹, 全对则直接复用磁盘摘要, 不读内容、不算哈希。
//
// 两处接入 (定义不变, 只改实现):
//   - src/pkg/resolver.zig 的 packageTreeHash (包树哈希, 无 memo)
//   - src/cli/source_tree.zig 的 stdTreeDigest (进 key 的树摘要, 已有进程内 memo)
// 两函数各记各的缓存条目 (命名空间 "package-tree" / "std-tree"), 绝不
// 共享值: 它们的排除集不同 (packageTreeHash 跳过 symlink 与预编译产物
// .so/.a/..., stdTreeDigest 计入 symlink-to-file 且只排除 libsa_std.a),
// 所以在一般树上两者的摘要可以不同; 只在 sa_std 这类"干净"树上同值
// (单测锁定, 见 src/knife2_tests.zig)。分开记的代价仅是树改动后的首
// 个构建多算一次 (之后两次调用都命中磁盘), 稳态收益与共享完全相同。
//
// 安全规则 (损坏/写一半/指纹不符一律当 miss 重算):
//   - 读: 严格校验 magic、hex、条数、每条指纹 (路径+mtime+size), 任一
//     不符即 miss; 磁盘缓存永不让构建失败, 失败一律当 miss。
//   - 写: 临时文件 + fsync + 原子 rename (与 src/cli/cache.zig 的
//     writeFileAtomic 同款形状); 并发构建同时写, 最后 rename 完的是
//     完整文件; 读方只读最终文件名, 永远见不到写一半的内容。
//   - 失败的计算 (如 packageTreeHash 遇单文件超 16MB 而报
//     PackageNotResolved) 不得入缓存: fallback 是按导入文件算的单文件
//     哈希, 按 root 记会把 A 文件的值错发给 B 文件。调用方只在成功
//     路径上调 store。
//   - 指纹漏失效与现有 memo 同类 (等长改写 + mtime 还原), 不引入新的
//     一类陈旧: 指纹含 size, 文件跨过 16MB 上限会改变 size 从而失配,
//     所以已缓存的摘要对应的树在指纹匹配时仍全员 <= 16MB, 不会把
//     "本应失败" 的树误判为可缓存。
//
// 位置与清理: 沿 a+c 先例 (src/cli/cache.zig:263 的注释写法), 本缓存
// 是工具链级产物,  deliberately NOT part of `clear_sa_cache` /
// `sa cache clean` (clean 只清 <project>/.sa_cache 与 ~/.cache/sa/frontend,
// 本目录 ~/.cache/sa/tree-digest/v1/ 不在其中)。冷构建协议里它是
// warm 的工具链缓存, 与 a+c 的 std-flatten 同等对待。
//
// 首次构建 (冷缓存) 零收益, 属预期: 收益只在树不变的重复构建上。
// 无淘汰: 每树一条目 (675 文件的树约 30KB), 树的个数极少; 若将来
// 树目膨胀再补 LRU。
const std = @import("std");
const sio = @import("sio");
const warm_cache_bypass = @import("warm_cache_bypass.zig");
const tree_fingerprint = @import("tree_fingerprint.zig");

/// One file of a tree fingerprint: root-relative path (the walker's
/// spelling, borrowed from the caller's file list) + stat pair. The
/// fingerprint is an identity check only, never digest input: lookup and
/// store must use the same spelling, which they do because both come
/// from the same collection function.
pub const TreeDigestFileStat = tree_fingerprint.FileStat;

/// Separate namespaces per digest function (see header: exclusion sets
/// differ, so values may differ on a general tree).
pub const tree_digest_namespace_package = "package-tree";
pub const tree_digest_namespace_std = "std-tree";

const tree_digest_magic = "sa-tree-digest-v1";
const tree_digest_max_entry_bytes: usize = 16 * 1024 * 1024;

/// Test/diagnostic counters: successful disk lookups and stores in this
/// process. Unit tests use the lookup counter to prove a call really
/// came from disk rather than from a recompute (both return the same
/// value, so the value alone cannot tell).
pub var tree_digest_disk_lookup_hits: std.atomic.Value(usize) = std.atomic.Value(usize).init(0);
pub var tree_digest_disk_stores: std.atomic.Value(usize) = std.atomic.Value(usize).init(0);

/// Root: $SA_TREE_DIGEST_CACHE_DIR, else $XDG_CACHE_HOME/sa/tree-digest/v1,
/// else $HOME/.cache/sa/tree-digest/v1 (the same XDG→HOME fallback chain
/// as stdFlattenCacheDir). A missing HOME with no env override means
/// "no disk cache", never a crash: callers treat null as a miss.
pub fn treeDigestCacheDir(allocator: std.mem.Allocator) ?[]u8 {
    if (sio.getEnvVarOwned(allocator, "SA_TREE_DIGEST_CACHE_DIR")) |dir| {
        if (dir.len != 0) return dir;
        allocator.free(dir);
    } else |_| {}
    if (sio.getEnvVarOwned(allocator, "XDG_CACHE_HOME")) |base| {
        defer allocator.free(base);
        if (base.len != 0) {
            return std.fs.path.join(allocator, &.{ base, "sa", "tree-digest", "v1" }) catch null;
        }
    } else |_| {}
    if (sio.getEnvVarOwned(allocator, "HOME")) |home| {
        defer allocator.free(home);
        if (home.len != 0) {
            return std.fs.path.join(allocator, &.{ home, ".cache", "sa", "tree-digest", "v1" }) catch null;
        }
    } else |_| {}
    return null;
}

/// Entry file for one (namespace, canonical root): the root never appears
/// in the filename (checkout paths must not leak into cache layout);
/// sha256("sa-tree-digest-v1" || 0 || namespace || 0 || root_real) hex.
/// Returns null when there is no cache dir.
pub fn treeDigestEntryPath(allocator: std.mem.Allocator, namespace: []const u8, root_real: []const u8) ?[]u8 {
    const dir = treeDigestCacheDir(allocator) orelse return null;
    defer allocator.free(dir);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    hasher.update(tree_digest_magic);
    hasher.update(&[_]u8{0});
    hasher.update(namespace);
    hasher.update(&[_]u8{0});
    hasher.update(root_real);
    var sum: [32]u8 = undefined;
    hasher.final(&sum);
    const hex = std.fmt.bytesToHex(sum, .lower);
    return std.fs.path.join(allocator, &.{ dir, &hex }) catch null;
}

pub fn treeDigestFilesEqual(a: []const TreeDigestFileStat, b: []const TreeDigestFileStat) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if (!std.mem.eql(u8, x.path, y.path)) return false;
        if (x.mtime_ns != y.mtime_ns) return false;
        if (x.size != y.size) return false;
    }
    return true;
}

/// Best-effort lookup: returns the stored digest only when the entry
/// parses strictly AND its fingerprint equals `files` exactly (same
/// files, same order, same path+mtime+size). Anything else — missing
/// file, corrupt bytes, half-written entry, fingerprint mismatch — is
/// null (a miss), never an error.
pub fn treeDigestDiskLookup(
    allocator: std.mem.Allocator,
    namespace: []const u8,
    root_real: []const u8,
    files: []const TreeDigestFileStat,
) ?[32]u8 {
    // Contract §3 rule 7: under the warm-cache bypass every lookup is
    // a miss, so the caller recomputes the digest from file contents.
    if (warm_cache_bypass.warmCacheBypassed()) return null;
    const entry_path = treeDigestEntryPath(allocator, namespace, root_real) orelse return null;
    defer allocator.free(entry_path);
    const bytes = sio.cwd().readFileAlloc(allocator, entry_path, tree_digest_max_entry_bytes) catch return null;
    defer allocator.free(bytes);
    const digest = parseTreeDigestEntry(bytes, files) orelse return null;
    _ = tree_digest_disk_lookup_hits.fetchAdd(1, .monotonic);
    return digest;
}

/// Best-effort store: serializes (digest + fingerprint) and writes it
/// atomically. Every failure is swallowed — the disk cache must never
/// fail a build. Callers must only store successfully computed digests.
pub fn treeDigestDiskStore(
    allocator: std.mem.Allocator,
    namespace: []const u8,
    root_real: []const u8,
    files: []const TreeDigestFileStat,
    digest: [32]u8,
) void {
    // Contract §3 rule 7: under the warm-cache bypass stores are
    // skipped, so a bypassed run leaves no entry behind for later
    // (non-bypassed) builds to hit.
    if (warm_cache_bypass.warmCacheBypassed()) return;
    const entry_path = treeDigestEntryPath(allocator, namespace, root_real) orelse return;
    defer allocator.free(entry_path);
    const bytes = serializeTreeDigestEntry(allocator, files, digest) catch return;
    defer allocator.free(bytes);
    treeDigestWriteFileAtomic(allocator, entry_path, bytes) catch return;
    _ = tree_digest_disk_stores.fetchAdd(1, .monotonic);
}

fn serializeTreeDigestEntry(
    allocator: std.mem.Allocator,
    files: []const TreeDigestFileStat,
    digest: [32]u8,
) ![]u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    errdefer out.deinit();
    try out.appendSlice(tree_digest_magic ++ "\n");
    try out.appendSlice(&std.fmt.bytesToHex(digest, .lower));
    try out.append('\n');
    {
        const count_line = try std.fmt.allocPrint(allocator, "{d}\n", .{files.len});
        defer allocator.free(count_line);
        try out.appendSlice(count_line);
    }
    for (files) |f| {
        // Paths are stored raw; a path containing '\n' would break the
        // line framing, but parse then fails the count check and the
        // entry is a miss — never a wrong hit.
        const line = try std.fmt.allocPrint(allocator, "{d} {d} {s}\n", .{ f.mtime_ns, f.size, f.path });
        defer allocator.free(line);
        try out.appendSlice(line);
    }
    return out.toOwnedSlice();
}

fn parseTreeDigestEntry(bytes: []const u8, files: []const TreeDigestFileStat) ?[32]u8 {
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    const magic = lines.next() orelse return null;
    if (!std.mem.eql(u8, magic, tree_digest_magic)) return null;
    const hex = lines.next() orelse return null;
    if (hex.len != 64) return null;
    var digest: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&digest, hex) catch return null;
    const count_text = lines.next() orelse return null;
    const count = std.fmt.parseInt(usize, count_text, 10) catch return null;
    if (count != files.len) return null;
    for (files) |fresh| {
        const line = lines.next() orelse return null;
        const sp1 = std.mem.indexOfScalar(u8, line, ' ') orelse return null;
        const mtime_ns = std.fmt.parseInt(i128, line[0..sp1], 10) catch return null;
        const rest = line[sp1 + 1 ..];
        const sp2 = std.mem.indexOfScalar(u8, rest, ' ') orelse return null;
        const size = std.fmt.parseInt(u64, rest[0..sp2], 10) catch return null;
        const path = rest[sp2 + 1 ..];
        if (path.len == 0) return null;
        if (mtime_ns != fresh.mtime_ns) return null;
        if (size != fresh.size) return null;
        if (!std.mem.eql(u8, path, fresh.path)) return null;
    }
    // Only an optional final empty line (the trailing '\n') may remain.
    if (lines.next()) |extra| {
        if (extra.len != 0) return null;
        if (lines.next() != null) return null;
    }
    return digest;
}

/// Atomic file write: uniquely named tmp file in the target directory,
/// fsync, rename over the target (same shape as
/// src/cli/cache.zig:writeFileAtomic and pkg/sum.zig). Concurrent
/// writers never share a tmp name (random suffix); a reader that meets
/// a half-written tmp file ignores it, since only the final name is
/// ever read.
fn treeDigestWriteFileAtomic(allocator: std.mem.Allocator, path: []const u8, bytes: []const u8) !void {
    if (std.fs.path.dirname(path)) |dir| {
        if (dir.len != 0) try sio.cwd().makePath(dir);
    }
    var random: [8]u8 = undefined;
    sio.io().random(&random);
    const suffix = std.fmt.bytesToHex(random, .lower);
    const tmp = try std.fmt.allocPrint(allocator, "{s}.tmp.{s}", .{ path, suffix[0..] });
    defer allocator.free(tmp);
    errdefer sio.cwd().deleteFile(tmp) catch {};
    var file = try sio.cwd().createFile(tmp, .{ .truncate = true });
    var file_open = true;
    errdefer if (file_open) file.close();
    try file.writeAll(bytes);
    try file.sync();
    file.close();
    file_open = false;
    if (std.fs.path.isAbsolute(path)) {
        try sio.renameAbsolute(tmp, path);
    } else {
        try sio.cwd().rename(tmp, sio.cwd(), path);
    }
}
