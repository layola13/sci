// DEF-RELHOME-PANIC regression tests (muse relay 31572).
// A relative HOME must never panic any sa command that resolves the plugin
// home: defaultPluginsHome normalizes it against the cwd (same rule as
// SA_PLUGINS_HOME), the install home_path override is normalized the same
// way, and dirExistsAbsolute answers false for relative input instead of
// tripping the std assert in openDirAbsolute.
const std = @import("std");
const saasm = @import("saasm");
const sio = @import("sio");
const helpers = @import("helpers.zig");

const startTimedTest = helpers.startTimedTest;
const endTimedTest = helpers.endTimedTest;
const writeSource = helpers.writeSource;
const targetArtifactKey = helpers.targetArtifactKey;
const setEnvVarZ = helpers.setEnvVarZ;
const unsetEnvVarZ = helpers.unsetEnvVarZ;
const saveEnvVarZ = helpers.saveEnvVarZ;

const relhome_minim_build_zig =
    \\const std = @import("std");
    \\
    \\pub fn build(b: *std.Build) void {
    \\    const target = b.standardTargetOptions(.{});
    \\    const optimize = b.standardOptimizeOption(.{});
    \\    const lib = b.addLibrary(.{
    \\        .name = "relhome_minim",
    \\        .root_module = b.createModule(.{
    \\            .root_source_file = b.path("src/plugin.zig"),
    \\            .target = target,
    \\            .optimize = optimize,
    \\        }),
    \\        .linkage = .dynamic,
    \\    });
    \\    b.installArtifact(lib);
    \\}
;

const relhome_minim_plugin_zig =
    \\// Minimal plugin artifact: install only needs a buildable artifact.
    \\pub fn relhome_minim_noop() void {}
;

const relhome_minim_zon =
    \\.{
    \\    .name = .relhome_minim,
    \\    .version = "0.1.0",
    \\    .fingerprint = 0xf348d6059bf4c75a,
    \\    .minimum_zig_version = "0.17.1",
    \\    .paths = .{
    \\        "build.zig",
    \\        "build.zig.zon",
    \\        "src",
    \\        "sap.json",
    \\    },
    \\}
;

test "relative HOME resolves to an absolute plugins home" {
    const test_start = startTimedTest("relative HOME resolves to an absolute plugins home");
    defer endTimedTest("relative HOME resolves to an absolute plugins home", test_start);
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try std.process.setCurrentDir(std.testing.io, tmp.dir);
    defer original_cwd.setAsCwd() catch {};
    const cwd_real = try sio.cwd().realpathAlloc(std.testing.allocator, ".");
    defer std.testing.allocator.free(cwd_real);

    const saved_home = try saveEnvVarZ(std.testing.allocator, "HOME");
    defer if (saved_home) |v| {
        setEnvVarZ("HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("HOME");
    const saved_saph = try saveEnvVarZ(std.testing.allocator, "SA_PLUGINS_HOME");
    defer if (saved_saph) |v| {
        setEnvVarZ("SA_PLUGINS_HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("SA_PLUGINS_HOME");
    unsetEnvVarZ("SA_PLUGINS_HOME");

    for ([_][]const u8{ "relhome", "./relhome", "../work/relhome", "does-not-exist" }) |form| {
        const form_z = try std.testing.allocator.dupeSentinel(u8, form, 0);
        defer std.testing.allocator.free(form_z);
        try setEnvVarZ("HOME", form_z);
        const resolved = try saasm.plugins.defaultPluginsHome(std.testing.allocator);
        defer std.testing.allocator.free(resolved);
        try std.testing.expect(std.fs.path.isAbsolute(resolved));
        try std.testing.expect(std.mem.startsWith(u8, resolved, cwd_real));
        try std.testing.expect(std.mem.endsWith(u8, resolved, ".local/share/sa_plugins"));
    }
}

test "relative SA_PLUGINS_HOME still resolves absolute" {
    const test_start = startTimedTest("relative SA_PLUGINS_HOME still resolves absolute");
    defer endTimedTest("relative SA_PLUGINS_HOME still resolves absolute", test_start);
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try std.process.setCurrentDir(std.testing.io, tmp.dir);
    defer original_cwd.setAsCwd() catch {};
    const cwd_real = try sio.cwd().realpathAlloc(std.testing.allocator, ".");
    defer std.testing.allocator.free(cwd_real);

    const saved_home = try saveEnvVarZ(std.testing.allocator, "HOME");
    defer if (saved_home) |v| {
        setEnvVarZ("HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("HOME");
    const saved_saph = try saveEnvVarZ(std.testing.allocator, "SA_PLUGINS_HOME");
    defer if (saved_saph) |v| {
        setEnvVarZ("SA_PLUGINS_HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("SA_PLUGINS_HOME");

    const home_z = try std.testing.allocator.dupeSentinel(u8, cwd_real, 0);
    defer std.testing.allocator.free(home_z);
    try setEnvVarZ("HOME", home_z);
    try setEnvVarZ("SA_PLUGINS_HOME", "relhome");
    const resolved = try saasm.plugins.pluginsHomePath(std.testing.allocator);
    defer std.testing.allocator.free(resolved);
    try std.testing.expect(std.fs.path.isAbsolute(resolved));
    try std.testing.expect(std.mem.startsWith(u8, resolved, cwd_real));
}

test "dirExistsAbsolute returns false for relative paths" {
    const test_start = startTimedTest("dirExistsAbsolute returns false for relative paths");
    defer endTimedTest("dirExistsAbsolute returns false for relative paths", test_start);
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try std.process.setCurrentDir(std.testing.io, tmp.dir);
    defer original_cwd.setAsCwd() catch {};
    const cwd_real = try sio.cwd().realpathAlloc(std.testing.allocator, ".");
    defer std.testing.allocator.free(cwd_real);

    try std.testing.expect(!saasm.plugins.dirExistsAbsolute("relhome"));
    try std.testing.expect(!saasm.plugins.dirExistsAbsolute("./relhome"));
    try std.testing.expect(!saasm.plugins.dirExistsAbsolute("../work/relhome"));
    try std.testing.expect(saasm.plugins.dirExistsAbsolute(cwd_real));
    try std.testing.expect(!saasm.plugins.dirExistsAbsolute("/definitely/not/a/real/dir"));
}

test "plugin list under a relative HOME succeeds" {
    const test_start = startTimedTest("plugin list under a relative HOME succeeds");
    defer endTimedTest("plugin list under a relative HOME succeeds", test_start);
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try std.process.setCurrentDir(std.testing.io, tmp.dir);
    defer original_cwd.setAsCwd() catch {};

    const saved_home = try saveEnvVarZ(std.testing.allocator, "HOME");
    defer if (saved_home) |v| {
        setEnvVarZ("HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("HOME");
    const saved_saph = try saveEnvVarZ(std.testing.allocator, "SA_PLUGINS_HOME");
    defer if (saved_saph) |v| {
        setEnvVarZ("SA_PLUGINS_HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("SA_PLUGINS_HOME");
    unsetEnvVarZ("SA_PLUGINS_HOME");
    try setEnvVarZ("HOME", "relhome");

    var cli_stdout = std.array_list.Managed(u8).init(std.testing.allocator);
    defer cli_stdout.deinit();
    var cli_stderr = std.array_list.Managed(u8).init(std.testing.allocator);
    defer cli_stderr.deinit();
    const code = try saasm.cli.executeWithWriters(
        std.testing.allocator,
        &.{ "sa", "plugin", "list" },
        sio.managedWriter(&cli_stdout),
        sio.managedWriter(&cli_stderr),
    );
    try std.testing.expectEqual(@as(u8, 0), code);
    try std.testing.expect(std.mem.containsAtLeast(u8, cli_stdout.items, 1, "plugin\tinstalled_path"));
}

test "install home_path override normalizes relative paths" {
    const test_start = startTimedTest("install home_path override normalizes relative paths");
    defer endTimedTest("install home_path override normalizes relative paths", test_start);
    var original_cwd = try sio.cwd().openDir(".", .{});
    defer original_cwd.close();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try std.process.setCurrentDir(std.testing.io, tmp.dir);
    defer original_cwd.setAsCwd() catch {};
    const cwd_real = try sio.cwd().realpathAlloc(std.testing.allocator, ".");
    defer std.testing.allocator.free(cwd_real);

    const saved_home = try saveEnvVarZ(std.testing.allocator, "HOME");
    defer if (saved_home) |v| {
        setEnvVarZ("HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("HOME");
    const saved_saph = try saveEnvVarZ(std.testing.allocator, "SA_PLUGINS_HOME");
    defer if (saved_saph) |v| {
        setEnvVarZ("SA_PLUGINS_HOME", v) catch {};
        std.testing.allocator.free(v);
    } else unsetEnvVarZ("SA_PLUGINS_HOME");
    unsetEnvVarZ("SA_PLUGINS_HOME");
    // Both the override and HOME are relative: the install must land under
    // <tmp>/relhome without panicking anywhere on the path.
    try setEnvVarZ("HOME", "relhome");

    try tmp.dir.createDirPath(std.testing.io, "minim/src");
    try writeSource(tmp.dir, "minim/build.zig", relhome_minim_build_zig);
    try writeSource(tmp.dir, "minim/build.zig.zon", relhome_minim_zon);
    try writeSource(tmp.dir, "minim/src/plugin.zig", relhome_minim_plugin_zig);
    const sap_json = try std.fmt.allocPrint(std.testing.allocator,
        \\{{
        \\  "schema": "sa.plugin/1",
        \\  "name": "relhome-minim",
        \\  "version": "0.1.0",
        \\  "artifacts": {{ "{s}": {{ "path": "zig-out/lib/librelhome_minim.so" }} }},
        \\  "interfaces": {{}},
        \\  "skills": [],
        \\  "permissions": {{"fs": [], "net": [], "env": [], "process": {{"spawn": false, "exec": []}}}},
        \\  "dependencies": {{}}
        \\}}
    , .{targetArtifactKey()});
    defer std.testing.allocator.free(sap_json);
    try writeSource(tmp.dir, "minim/sap.json", sap_json);

    var install_output = std.array_list.Managed(u8).init(std.testing.allocator);
    defer install_output.deinit();
    const code = try saasm.plugins.installFromPath(
        std.testing.allocator,
        "minim",
        sio.managedWriter(&install_output),
        .{ .home_path = "relhome", .optimize = "Debug" },
    );
    try std.testing.expectEqual(@as(u8, 0), code);

    const want_dir = try std.fs.path.join(std.testing.allocator, &.{ cwd_real, "relhome", "installed", "relhome-minim", "current" });
    defer std.testing.allocator.free(want_dir);
    try std.testing.expect(saasm.plugins.dirExistsAbsolute(want_dir));
    const want_artifact = try std.fs.path.join(std.testing.allocator, &.{ want_dir, "librelhome_minim.so" });
    defer std.testing.allocator.free(want_artifact);
    try std.testing.expect(saasm.plugins.fileExistsAbsolute(want_artifact));
}
