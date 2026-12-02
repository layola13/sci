// Knife-1 acceptance tests (R1752, scheme A): the build-exe manifest
// single-hash change in src/cli/cache.zig.
//
// Run directly (a+c recipe for direct `zig test`):
//   zig test --dep sio --dep build_options -Mroot=src/knife1_tests.zig \
//     -Msio=src/sa_io.zig -Mbuild_options=/tmp/build_options_test.zig -lc
// Kept as its own root on purpose: src/cli/cli_tests.zig is currently
// uncompilable against this tree (stale references to
// test_source_tree_load_count, printTrapReport, cacheBuildSemanticFlags
// and trapFromFlattenError predate this change), so the knife-1 tests
// must not depend on that file.
const std = @import("std");
const sio = @import("sio");
const hashFileHex = @import("cli/cache.zig").hashFileHex;
const pathsReferToSameFile = @import("cli/cache.zig").pathsReferToSameFile;
const projectCacheArtifactPath = @import("cli/cache.zig").projectCacheArtifactPath;
const projectCacheHit = @import("cli/cache.zig").projectCacheHit;
const projectCacheManifestPath = @import("cli/cache.zig").projectCacheManifestPath;
const projectCacheManifestValid = @import("cli/cache.zig").projectCacheManifestValid;
const projectCacheStore = @import("cli/cache.zig").projectCacheStore;
const BuildCacheKind = @import("cli/types.zig").BuildCacheKind;
const ProjectCacheKey = @import("cli/types.zig").ProjectCacheKey;
const TmpWorkDir = @import("cli/types.zig").TmpWorkDir;

const knife1KeyA = ProjectCacheKey{ .hex = knife1FilledHex('a') };
const knife1KeyB = ProjectCacheKey{ .hex = knife1FilledHex('b') };

fn knife1FilledHex(comptime c: u8) [64]u8 {
    var hex: [64]u8 = undefined;
    for (&hex) |*b| b.* = c;
    return hex;
}

fn knife1ProjectRoot(allocator: std.mem.Allocator, tmp: *TmpWorkDir) ![]u8 {
    return try std.fmt.allocPrint(allocator, ".zig-cache/tmp/{s}/proj", .{tmp.sub_path});
}

fn knife1WriteFile(path: []const u8, bytes: []const u8) !void {
    if (std.fs.path.dirname(path)) |dir| try sio.cwd().makePath(dir);
    try sio.cwd().writeFile(.{ .sub_path = path, .data = bytes });
}

fn knife1PatternedBytes(allocator: std.mem.Allocator, len: usize, seed: u8) ![]u8 {
    const bytes = try allocator.alloc(u8, len);
    for (bytes, 0..) |*b, i| b.* = @intCast((i * 31 + seed) % 251);
    return bytes;
}

fn knife1ManifestSha(allocator: std.mem.Allocator, manifest_path: []const u8, entry: []const u8) ![]u8 {
    const bytes = try sio.cwd().readFileAlloc(allocator, manifest_path, 16 * 1024 * 1024);
    defer allocator.free(bytes);
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, bytes, .{});
    defer parsed.deinit();
    const obj = parsed.value.object.get(entry) orelse return error.MissingEntry;
    const sha = obj.object.get("sha256") orelse return error.MissingSha;
    return try allocator.dupe(u8, sha.string);
}

fn knife1FlipFirstByte(allocator: std.mem.Allocator, path: []const u8) !void {
    const bytes = try sio.cwd().readFileAlloc(allocator, path, 16 * 1024 * 1024);
    defer allocator.free(bytes);
    bytes[0] +%= 1;
    try sio.cwd().writeFile(.{ .sub_path = path, .data = bytes });
}

test "knife1: same-file store writes one shared sha256 for artifact and output" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tmp = try TmpWorkDir.init();
    defer tmp.cleanup();
    const root = try knife1ProjectRoot(allocator, &tmp);
    const src = try std.fmt.allocPrint(allocator, "{s}/src.bin", .{root});
    const content = try knife1PatternedBytes(allocator, 100_000, 7);
    try knife1WriteFile(src, content);

    try projectCacheStore(allocator, root, .build_exe, knife1KeyA, src, src);

    const manifest_path = try projectCacheManifestPath(allocator, root, .build_exe, knife1KeyA);
    const artifact_sha = try knife1ManifestSha(allocator, manifest_path, "artifact");
    const output_sha = try knife1ManifestSha(allocator, manifest_path, "output");
    try std.testing.expectEqualStrings(artifact_sha, output_sha);
    const expected = try hashFileHex(allocator, src);
    try std.testing.expectEqualStrings(expected[0..], artifact_sha);

    const cached_artifact = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyA, "artifact.sa.bc");
    const cached_output = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyA, "output.bin");
    try std.testing.expect(projectCacheManifestValid(allocator, root, .build_exe, knife1KeyA, cached_artifact, cached_output));

    const hit_artifact = try std.fmt.allocPrint(allocator, "{s}/hit-artifact", .{root});
    const hit_out = try std.fmt.allocPrint(allocator, "{s}/hit-out", .{root});
    try std.testing.expect(try projectCacheHit(allocator, root, .build_exe, knife1KeyA, hit_artifact, hit_out));
    const restored = try sio.cwd().readFileAlloc(allocator, hit_out, 16 * 1024 * 1024);
    try std.testing.expectEqualSlices(u8, content, restored);
}

test "knife1: distinct-file store keeps independent hashes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tmp = try TmpWorkDir.init();
    defer tmp.cleanup();
    const root = try knife1ProjectRoot(allocator, &tmp);
    const artifact_src = try std.fmt.allocPrint(allocator, "{s}/artifact.bin", .{root});
    const out_src = try std.fmt.allocPrint(allocator, "{s}/out.bin", .{root});
    try knife1WriteFile(artifact_src, try knife1PatternedBytes(allocator, 1_000, 3));
    try knife1WriteFile(out_src, try knife1PatternedBytes(allocator, 2_000, 9));

    try projectCacheStore(allocator, root, .build_exe, knife1KeyB, artifact_src, out_src);

    const manifest_path = try projectCacheManifestPath(allocator, root, .build_exe, knife1KeyB);
    const artifact_sha = try knife1ManifestSha(allocator, manifest_path, "artifact");
    const output_sha = try knife1ManifestSha(allocator, manifest_path, "output");
    try std.testing.expect(!std.mem.eql(u8, artifact_sha, output_sha));
    const expected_artifact = try hashFileHex(allocator, artifact_src);
    const expected_output = try hashFileHex(allocator, out_src);
    try std.testing.expectEqualStrings(expected_artifact[0..], artifact_sha);
    try std.testing.expectEqualStrings(expected_output[0..], output_sha);

    const cached_artifact = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyB, "artifact.sa.bc");
    const cached_output = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyB, "output.bin");
    try std.testing.expect(projectCacheManifestValid(allocator, root, .build_exe, knife1KeyB, cached_artifact, cached_output));
}

test "knife1: corrupted cached output is rejected, corrupted CGU artifact is not re-hashed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tmp = try TmpWorkDir.init();
    defer tmp.cleanup();
    const root = try knife1ProjectRoot(allocator, &tmp);
    const src = try std.fmt.allocPrint(allocator, "{s}/src.bin", .{root});
    const content = try knife1PatternedBytes(allocator, 10_000, 5);
    try knife1WriteFile(src, content);
    try projectCacheStore(allocator, root, .build_exe, knife1KeyA, src, src);
    const cached_artifact = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyA, "artifact.sa.bc");
    const cached_output = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyA, "output.bin");

    // Same-size corruption of the output must be caught: the output is
    // still fully hashed on every validation.
    try knife1FlipFirstByte(allocator, cached_output);
    try std.testing.expect(!projectCacheManifestValid(allocator, root, .build_exe, knife1KeyA, cached_artifact, cached_output));
    // A failed hit evicts the whole key directory.
    const hit_artifact = try std.fmt.allocPrint(allocator, "{s}/hit-artifact", .{root});
    const hit_out = try std.fmt.allocPrint(allocator, "{s}/hit-out", .{root});
    try std.testing.expect(!try projectCacheHit(allocator, root, .build_exe, knife1KeyA, hit_artifact, hit_out));
    try std.testing.expectError(error.FileNotFound, sio.cwd().access(try projectCacheManifestPath(allocator, root, .build_exe, knife1KeyA), .{}));

    // Re-store, then corrupt the CGU artifact only. Scheme A documents
    // this as undetectable but harmless: the hit path never reads the
    // artifact back, so validation still passes.
    try projectCacheStore(allocator, root, .build_exe, knife1KeyA, src, src);
    try knife1FlipFirstByte(allocator, cached_artifact);
    try std.testing.expect(projectCacheManifestValid(allocator, root, .build_exe, knife1KeyA, cached_artifact, cached_output));
}

test "knife1: corrupted manifest is rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tmp = try TmpWorkDir.init();
    defer tmp.cleanup();
    const root = try knife1ProjectRoot(allocator, &tmp);
    const src = try std.fmt.allocPrint(allocator, "{s}/src.bin", .{root});
    try knife1WriteFile(src, try knife1PatternedBytes(allocator, 5_000, 11));
    try projectCacheStore(allocator, root, .build_exe, knife1KeyA, src, src);
    const cached_artifact = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyA, "artifact.sa.bc");
    const cached_output = try projectCacheArtifactPath(allocator, root, .build_exe, knife1KeyA, "output.bin");
    const manifest_path = try projectCacheManifestPath(allocator, root, .build_exe, knife1KeyA);

    try knife1WriteFile(manifest_path, "this is not json");
    try std.testing.expect(!projectCacheManifestValid(allocator, root, .build_exe, knife1KeyA, cached_artifact, cached_output));

    // A manifest with a wrong version is rejected before any hashing.
    const zeros = knife1FilledHex('0');
    const tampered = try std.fmt.allocPrint(allocator, "{{\"version\":2,\"kind\":\"build-exe\",\"key\":\"{s}\",\"artifact\":{{\"size\":5000,\"sha256\":\"{s}\"}},\"output\":{{\"size\":5000,\"sha256\":\"{s}\"}}}}\n", .{ knife1KeyA.slice(), zeros[0..], zeros[0..] });
    try knife1WriteFile(manifest_path, tampered);
    try std.testing.expect(!projectCacheManifestValid(allocator, root, .build_exe, knife1KeyA, cached_artifact, cached_output));

    // Re-storing repairs the entry and it validates again.
    try projectCacheStore(allocator, root, .build_exe, knife1KeyA, src, src);
    try std.testing.expect(projectCacheManifestValid(allocator, root, .build_exe, knife1KeyA, cached_artifact, cached_output));
}

test "knife1: same-file detection matches identical and canonical-equal paths" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tmp = try TmpWorkDir.init();
    defer tmp.cleanup();
    const root = try knife1ProjectRoot(allocator, &tmp);
    const first = try std.fmt.allocPrint(allocator, "{s}/f.bin", .{root});
    const second = try std.fmt.allocPrint(allocator, "{s}/g.bin", .{root});
    try knife1WriteFile(first, "hello");
    try knife1WriteFile(second, "hello");

    try std.testing.expect(pathsReferToSameFile(allocator, first, first));
    const dotted = try std.fmt.allocPrint(allocator, "{s}/./f.bin", .{root});
    try std.testing.expect(pathsReferToSameFile(allocator, first, dotted));
    // Same bytes, different files: not the same file.
    try std.testing.expect(!pathsReferToSameFile(allocator, first, second));
    // Missing files never claim sameness, even when two spellings name
    // the same (nonexistent) path: realpath fails and the check falls
    // back to false rather than trusting the spelling.
    const missing = try std.fmt.allocPrint(allocator, "{s}/nope.bin", .{root});
    const missing_dotted = try std.fmt.allocPrint(allocator, "{s}/./nope.bin", .{root});
    try std.testing.expect(!pathsReferToSameFile(allocator, missing, missing_dotted));
    try std.testing.expect(!pathsReferToSameFile(allocator, first, missing));
}
