const std = @import("std");
const sio = @import("sio");
const CompileOptions = @import("types.zig").CompileOptions;
const DiagnosticsMode = @import("types.zig").DiagnosticsMode;
const Command = @import("types.zig").Command;
const LanguageRoute = @import("types.zig").LanguageRoute;
const ExecuteOptions = @import("types.zig").ExecuteOptions;
const isHelpFlag = @import("help.zig").isHelpFlag;
const buildPluginRuntimeAuthorization = @import("plugin_cmd.zig").buildPluginRuntimeAuthorization;
const pkg_workspace = @import("../pkg/workspace.zig");
const plugins = @import("../plugins.zig");
const pathJoinAlloc = @import("compile.zig").pathJoinAlloc;
const hasJsonFlag = @import("help.zig").hasJsonFlag;
const projectPathExists = @import("cache.zig").projectPathExists;
const commandName = @import("help.zig").commandName;
const stageTimingEnabled = @import("compile.zig").stageTimingEnabled;
const elapsedNs = @import("compile.zig").elapsedNs;
const sa2_expand = @import("../sa2/expand.zig");

pub const sa2_extension = ".sa2";

const max_sa2_source_bytes: usize = 64 * 1024 * 1024;

fn printSa2Error(stderr: anytype, comptime fmt: []const u8, args: anytype) void {
    stderr.print(fmt, args) catch {};
}

fn makeTempSaPath(allocator: std.mem.Allocator, source_path: []const u8) ![]u8 {
    var random_bytes: [12]u8 = undefined;
    sio.io().random(&random_bytes);
    const random_hex = std.fmt.bytesToHex(random_bytes, .lower);
    const source_dir = std.fs.path.dirname(source_path) orelse ".";
    const source_base = std.fs.path.basename(source_path);
    const temp_base = try std.fmt.allocPrint(allocator, ".{s}.{s}.sa2-expanded.sa", .{ source_base, random_hex });
    defer allocator.free(temp_base);
    return try std.fs.path.join(allocator, &.{ source_dir, temp_base });
}

fn expandSa2ToTempSa(allocator: std.mem.Allocator, source_path: []const u8, stderr: anytype) ![]u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = sio.cwd().readFileAlloc(a, source_path, max_sa2_source_bytes) catch |err| {
        printSa2Error(stderr, "error: read {s}: {s}\n", .{ source_path, @errorName(err) });
        return err;
    };

    const sai_sources = sa2_expand.collectSaiSources(a, source_path, source) catch |err| {
        printSa2Error(stderr, "error: resolve imports for {s}: {s}\n", .{ source_path, @errorName(err) });
        return err;
    };

    var diag = sa2_expand.Diag{};
    const expansion = sa2_expand.expandSourceWithImports(a, source, &diag, .{ .sai = sai_sources }) catch |err| {
        if (diag.msg.len != 0) {
            if (diag.name().len != 0) {
                printSa2Error(stderr, "error: line {d}: {s}: name '{s}' ({s})\n", .{ diag.line_no, diag.msg, diag.name(), @errorName(err) });
            } else {
                printSa2Error(stderr, "error: line {d}: {s} ({s})\n", .{ diag.line_no, diag.msg, @errorName(err) });
            }
        } else {
            printSa2Error(stderr, "error: {s}: {s}\n", .{ source_path, @errorName(err) });
        }
        return err;
    };

    const generated_path = try makeTempSaPath(allocator, source_path);
    errdefer allocator.free(generated_path);

    var output = sio.cwd().createFile(generated_path, .{ .truncate = true, .exclusive = true }) catch |err| {
        printSa2Error(stderr, "error: write {s}: {s}\n", .{ generated_path, @errorName(err) });
        return err;
    };
    output.writeAll(expansion.text) catch |err| {
        output.close();
        sio.cwd().deleteFile(generated_path) catch {};
        printSa2Error(stderr, "error: write {s}: {s}\n", .{ generated_path, @errorName(err) });
        return err;
    };
    output.close();
    return generated_path;
}

fn hasShortOutputFlag(args: []const []const u8) bool {
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-o")) return true;
        if (std.mem.eql(u8, arg, "--target") and i + 1 < args.len) i += 1;
    }
    return false;
}

fn targetTripleOption(args: []const []const u8) ?[]const u8 {
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--target") and i + 1 < args.len) return args[i + 1];
        if (std.mem.startsWith(u8, arg, "--target=")) return arg["--target=".len..];
    }
    return null;
}

fn deriveOutputPathOwned(allocator: std.mem.Allocator, source_path: []const u8, suffix: []const u8) ![]u8 {
    const source_stem = @import("test_cmd.zig").sourceStem;
    const source_dir = std.fs.path.dirname(source_path);
    const stem = source_stem(source_path);
    const file_name = try std.fmt.allocPrint(allocator, "{s}{s}", .{ stem, suffix });
    defer allocator.free(file_name);
    if (source_dir) |parent| return try std.fs.path.join(allocator, &.{ parent, file_name });
    return try allocator.dupe(u8, file_name);
}

fn routeSa2Expansion(
    allocator: std.mem.Allocator,
    verb: Command,
    argv: []const []const u8,
    source_index: usize,
    source_path: []const u8,
    stdout: anytype,
    stderr: anytype,
    exec_options: ExecuteOptions,
) !u8 {
    const generated_path = expandSa2ToTempSa(allocator, source_path, stderr) catch return 1;
    defer allocator.free(generated_path);
    defer sio.cwd().deleteFile(generated_path) catch {};

    const want_extra_output = verb == .build and !hasShortOutputFlag(argv);
    const output_path: ?[]u8 = if (want_extra_output) blk: {
        const executable_suffix_for_triple = @import("build_js.zig").executableSuffixForTriple;
        break :blk try deriveOutputPathOwned(allocator, source_path, executable_suffix_for_triple(targetTripleOption(argv)));
    } else null;
    defer if (output_path) |p| allocator.free(p);

    const extra_args: usize = if (want_extra_output) 2 else 0;
    const new_argv = try allocator.alloc([]const u8, argv.len + extra_args);
    defer allocator.free(new_argv);
    for (argv, 0..) |arg, idx| {
        new_argv[idx] = if (idx == source_index) generated_path else arg;
    }
    if (want_extra_output) {
        new_argv[argv.len] = "-o";
        new_argv[argv.len + 1] = output_path.?;
    }

    return try @import("dispatch.zig").executeWithWritersAndOptionsImpl(allocator, new_argv, stdout, stderr, exec_options);
}

/// Host-to-frontend cache bypass (DEF-BUILDEXE-NOINCREMENTAL): the
/// host build cache is disabled with `--no-incremental` and the
/// frontend freshness gate (face B) with the `SLA_NO_FRESHNESS_CACHE=1`
/// environment variable -- the only bypass the installed sla plugin
/// 0.1.8 implements (its freshness gate reads that variable; it has
/// no `--no-cache` option anywhere, so DM 33086's translation of the
/// host spelling to a `--no-cache` flag broke the frontend instead:
/// the plugin's parseSlaCliOptionsFrom breaks out of its scan at the
/// first unrecognized token, so a `--no-cache` placed before the
/// source hid the source and the plugin fell back to workspace-member
/// resolution, and a `--no-cache` in the build-exe passthrough was
/// handed back to a host build verb that rejects it with
/// error.UnexpectedArgument). The host therefore never injects a flag
/// into frontend argv: it forwards the user's argv unchanged and sets
/// the environment variable for the duration of the frontend dispatch.
/// Values of flags that take a separate value are skipped, so a value
/// that happens to read `--no-incremental` never triggers a bypass.
fn frontendCacheBypassRequested(argv: []const []const u8) bool {
    var i: usize = 0;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        if (std.mem.eql(u8, arg, "--no-incremental") or std.mem.eql(u8, arg, "--no-cache")) return true;
        if (takesSeparateValue(arg)) i += 1;
    }
    return false;
}

/// True when `arg` is a flag that takes its value as the next argv
/// token (same set the bare-verb scan in routeProjectVerb skips).
fn takesSeparateValue(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--out") or
        std.mem.eql(u8, arg, "--target") or std.mem.eql(u8, arg, "--package") or
        std.mem.eql(u8, arg, "-p") or std.mem.eql(u8, arg, "--project-root") or
        std.mem.eql(u8, arg, "--contract") or std.mem.eql(u8, arg, "--filter") or
        std.mem.eql(u8, arg, "--skip") or std.mem.eql(u8, arg, "--ref") or
        std.mem.eql(u8, arg, "--emit-sab") or std.mem.eql(u8, arg, "--kind") or
        std.mem.eql(u8, arg, "--format") or std.mem.eql(u8, arg, "--test-backend") or
        std.mem.eql(u8, arg, "--sab-out");
}

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn unsetenv(name: [*:0]const u8) c_int;

/// Set `SLA_NO_FRESHNESS_CACHE=1` for the duration of a frontend
/// dispatch, returning the previous value (null when unset) for the
/// caller to restore. The plugin dispatch runs in-process, so the
/// plugin reads this from the host process environment.
fn setFrontendFreshnessBypass(allocator: std.mem.Allocator) !?[]u8 {
    const old = sio.getEnvVarOwned(allocator, "SLA_NO_FRESHNESS_CACHE") catch |err| switch (err) {
        error.EnvironmentVariableNotFound => null,
        else => return err,
    };
    const name_z = try allocator.dupeSentinel(u8, "SLA_NO_FRESHNESS_CACHE", 0);
    defer allocator.free(name_z);
    const value_z = try allocator.dupeSentinel(u8, "1", 0);
    defer allocator.free(value_z);
    if (setenv(name_z, value_z, 1) != 0) {
        if (old) |value| allocator.free(value);
        return error.SetEnvFailed;
    }
    return old;
}

fn restoreFrontendFreshnessBypass(allocator: std.mem.Allocator, old: ?[]u8) void {
    const name_z = allocator.dupeSentinel(u8, "SLA_NO_FRESHNESS_CACHE", 0) catch return;
    defer allocator.free(name_z);
    if (old) |value| {
        const value_z = allocator.dupeSentinel(u8, value, 0) catch return;
        defer allocator.free(value_z);
        _ = setenv(name_z, value_z, 1);
        allocator.free(value);
    } else {
        _ = unsetenv(name_z);
    }
}

test "route: frontendCacheBypassRequested sees host and frontend spellings" {
    try std.testing.expect(frontendCacheBypassRequested(&.{ "sa", "build-exe", "--no-incremental", "app.sla" }));
    try std.testing.expect(frontendCacheBypassRequested(&.{ "sa", "build-exe", "--no-cache", "app.sla" }));
    try std.testing.expect(!frontendCacheBypassRequested(&.{ "sa", "build-exe", "app.sla" }));
    // A value that reads --no-incremental must not trigger a bypass.
    try std.testing.expect(!frontendCacheBypassRequested(&.{ "sa", "build-exe", "--out", "--no-incremental", "app.sla" }));
    try std.testing.expect(!frontendCacheBypassRequested(&.{ "sa", "check", "app.sla" }));
}

test "route: frontend freshness bypass sets and restores the env var" {
    const allocator = std.testing.allocator;
    const ambient = sio.getEnvVarOwned(allocator, "SLA_NO_FRESHNESS_CACHE") catch |err| switch (err) {
        error.EnvironmentVariableNotFound => null,
        else => return err,
    };
    defer if (ambient) |value| allocator.free(value);

    const old = try setFrontendFreshnessBypass(allocator);
    defer restoreFrontendFreshnessBypass(allocator, old);
    const during = try sio.getEnvVarOwned(allocator, "SLA_NO_FRESHNESS_CACHE");
    defer allocator.free(during);
    try std.testing.expectEqualStrings("1", during);
}

/// Project-verb routing (toolchain phase 1, form A): a lifecycle verb
/// invoked without a source file inside a project dispatches to the
/// project's language frontend, with every flag passed through
/// untouched (the host never interprets frontend flags).
///
/// Guardrails: routing requires project context — a sa.mod found from
/// the current directory (workspace resolution) whose effective
/// manifest either declares the frontend via require_plugin or whose
/// entry source (src/main.<ext> / main.<ext>) has an extension a
/// language frontend owns. Conflicting signals keep the host meaning,
/// and any positional argument (or a help flag) keeps today's
/// behavior, so existing scripts are unaffected. A generated main.sa
/// beside a frontend entry (the frontend build/run output) does not
/// veto the entry signal; a project whose only entry is main.sa has
/// no frontend entry and keeps the host meaning.
pub fn routeProjectVerb(
    allocator: std.mem.Allocator,
    verb: Command,
    argv: []const []const u8,
    stdout: anytype,
    stderr: anytype,
) !?LanguageRoute {
    const frontend_cmd: []const u8 = switch (verb) {
        .build, .build_exe => "build-exe",
        .build_wasm => "build-wasm",
        .build_js => "build-js",
        .build_c => "build-c",
        .build_asm => "build-asm",
        .check => "check",
        .test_cmd => "test",
        // run has no frontend counterpart: stage one compiles the
        // project entry through the frontend `build` command, stage two
        // rewrites argv to run the generated .sa (same shape as the
        // file-extension build routing below).
        .run => "build",
        else => return null,
    };

    // Bare-verb scan: a positional token means the invocation names
    // something and keeps today's meaning. Values of flags that take a
    // separate value are skipped so `sa build -o app` stays bare.
    var i: usize = 2;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        if (isHelpFlag(arg)) return null;
        if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--out") or
            std.mem.eql(u8, arg, "--target") or std.mem.eql(u8, arg, "--package") or std.mem.eql(u8, arg, "-p") or
            std.mem.eql(u8, arg, "--project-root") or std.mem.eql(u8, arg, "--contract") or
            std.mem.eql(u8, arg, "--filter") or std.mem.eql(u8, arg, "--skip") or
            std.mem.eql(u8, arg, "--ref") or std.mem.eql(u8, arg, "--emit-sab") or
            std.mem.eql(u8, arg, "--kind") or std.mem.eql(u8, arg, "--format") or
            std.mem.eql(u8, arg, "--test-backend") or std.mem.eql(u8, arg, "--sab-out"))
        {
            i += 1;
            continue;
        }
        if (arg.len == 0 or arg[0] == '-') continue;
        return null;
    }

    var resolution = pkg_workspace.resolveFromCurrentDir(allocator, .{}) catch return null;
    defer resolution.deinit(allocator);
    const effective = resolution.effective_manifest orelse return null;

    var plugin_auth = try buildPluginRuntimeAuthorization(allocator, argv);
    defer plugin_auth.deinit(allocator);
    var plugin_runtime = try plugins.Runtime.initFromEnvWithAuthorization(allocator, plugin_auth.input);
    defer plugin_runtime.deinit();
    plugin_runtime.suppress_legacy_frontend_notice = true;

    const infos = try plugin_runtime.languageFrontendInfos(allocator);
    defer allocator.free(infos);
    if (infos.len == 0) return null;

    // Signal 1: the project entry source's extension. A generated
    // main.sa beside the frontend entry does not veto the signal (it
    // is the frontend's own build/run output); a project with only a
    // main.sa entry simply has no frontend entry.
    var ext_frontend: ?plugins.Runtime.LanguageFrontendInfo = null;
    var entry_path: ?[]u8 = null;
    defer if (entry_path) |path| allocator.free(path);
    const member_root = resolution.member_root;
    outer: for (infos) |info| {
        for (info.extensions) |ext| {
            const main_name = try std.fmt.allocPrint(allocator, "main{s}", .{ext});
            defer allocator.free(main_name);
            const src_candidate = try pathJoinAlloc(allocator, &.{ member_root, "src", main_name });
            if (projectPathExists(src_candidate)) {
                ext_frontend = info;
                entry_path = src_candidate;
                break :outer;
            }
            allocator.free(src_candidate);
            const root_candidate = try pathJoinAlloc(allocator, &.{ member_root, main_name });
            if (projectPathExists(root_candidate)) {
                ext_frontend = info;
                entry_path = root_candidate;
                break :outer;
            }
            allocator.free(root_candidate);
        }
    }

    // Signal 2: sa.mod require_plugin naming a language frontend.
    var decl_frontend: ?plugins.Runtime.LanguageFrontendInfo = null;
    for (effective.plugin_requires) |entry| {
        for (infos) |info| {
            if (pluginRequireNamesFrontend(entry.identity, info.name)) {
                decl_frontend = info;
                break;
            }
        }
        if (decl_frontend != null) break;
    }

    const frontend: plugins.Runtime.LanguageFrontendInfo = blk: {
        if (ext_frontend != null and decl_frontend != null) {
            if (!std.mem.eql(u8, ext_frontend.?.name, decl_frontend.?.name)) return null;
            break :blk ext_frontend.?;
        }
        if (ext_frontend) |found| break :blk found;
        if (decl_frontend) |found| break :blk found;
        return null;
    };

    const json_mode = hasJsonFlag(argv);

    if (verb == .run) {
        const source_path = entry_path orelse blk: {
            if (frontend.extensions.len == 0) return null;
            const main_name = try std.fmt.allocPrint(allocator, "main{s}", .{frontend.extensions[0]});
            defer allocator.free(main_name);
            const candidate = try pathJoinAlloc(allocator, &.{ member_root, "src", main_name });
            if (projectPathExists(candidate)) {
                entry_path = candidate;
                break :blk candidate;
            }
            allocator.free(candidate);
            return null;
        };
        const ext = std.fs.path.extension(source_path);
        const stem = source_path[0 .. source_path.len - ext.len];
        const sa_path = try std.fmt.allocPrint(allocator, "{s}.sa", .{stem});
        defer allocator.free(sa_path);

        var fwd = std.array_list.Managed([]const u8).init(allocator);
        defer fwd.deinit();
        try fwd.append(argv[0]);
        try fwd.append(frontend.name);
        try fwd.append("build");
        // DEF-BUILDEXE-NOINCREMENTAL: a host --no-incremental bypasses
        // the frontend freshness gate via the environment (the plugin
        // has no --no-cache flag); the source goes first so the
        // frontend option parser sees it.
        var bypass_old: ?[]u8 = null;
        if (frontendCacheBypassRequested(argv)) bypass_old = try setFrontendFreshnessBypass(allocator);
        defer restoreFrontendFreshnessBypass(allocator, bypass_old);
        try fwd.append(source_path);
        try fwd.append("--out");
        try fwd.append(sa_path);
        const code = (try plugin_runtime.dispatchCommand(fwd.items, stdout, stderr, json_mode)) orelse {
            try stderr.print("error[SA-LANGUAGE-FRONTEND]: language frontend {s} does not provide a build command\n", .{frontend.name});
            return .{ .handled = 1 };
        };
        if (code != 0) return .{ .handled = code };
        if (!projectPathExists(sa_path)) {
            try stderr.print("error[SA-LANGUAGE-FRONTEND]: language frontend {s} reported success but did not produce {s}\n", .{ frontend.name, sa_path });
            return .{ .handled = 1 };
        }

        var new_argv = std.array_list.Managed([]const u8).init(allocator);
        errdefer {
            for (new_argv.items) |arg| allocator.free(arg);
            new_argv.deinit();
        }
        try new_argv.append(try allocator.dupe(u8, argv[0]));
        try new_argv.append(try allocator.dupe(u8, "run"));
        try new_argv.append(try allocator.dupe(u8, sa_path));
        for (argv[2..]) |arg| try new_argv.append(try allocator.dupe(u8, arg));
        return .{ .rewritten = try new_argv.toOwnedSlice() };
    }

    var fwd = std.array_list.Managed([]const u8).init(allocator);
    defer fwd.deinit();
    try fwd.append(argv[0]);
    try fwd.append(frontend.name);
    try fwd.append(frontend_cmd);
    // DEF-BUILDEXE-NOINCREMENTAL: forward the whole command unchanged
    // (the plugin's option parser breaks at the first unrecognized
    // token, so any injected flag before the source would hide it;
    // and the plugin passes its passthrough back to a host build verb,
    // which rejects --no-cache). A host --no-incremental reaches the
    // frontend freshness gate via the environment instead.
    try fwd.appendSlice(argv[2..]);
    var bypass_old: ?[]u8 = null;
    if (frontendCacheBypassRequested(argv)) bypass_old = try setFrontendFreshnessBypass(allocator);
    defer restoreFrontendFreshnessBypass(allocator, bypass_old);
    if (try plugin_runtime.dispatchCommand(fwd.items, stdout, stderr, json_mode)) |code| {
        return .{ .handled = code };
    }
    try stderr.print("error[SA-LANGUAGE-FRONTEND]: language frontend {s} does not handle '{s}' for project sources\n", .{ frontend.name, commandName(verb) });
    return .{ .handled = 1 };
}

pub fn routeLanguageFrontend(
    allocator: std.mem.Allocator,
    verb: Command,
    argv: []const []const u8,
    stdout: anytype,
    stderr: anytype,
    exec_options: ExecuteOptions,
) !?LanguageRoute {
    const terminal = switch (verb) {
        .check, .test_cmd => true,
        .build, .build_exe, .build_wasm, .build_js, .build_c, .build_obj, .run => false,
        else => return null,
    };

    // Find positional source candidates: tokens that are not flags and
    // not the value of a flag that takes a separate value.
    var candidate_index: ?usize = null;
    var candidate_count: usize = 0;
    var i: usize = 2;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--out") or
            std.mem.eql(u8, arg, "--target") or std.mem.eql(u8, arg, "--package"))
        {
            i += 1;
            continue;
        }
        if (arg.len == 0 or arg[0] == '-') continue;
        const ext = std.fs.path.extension(arg);
        if (ext.len == 0) continue;
        if (std.mem.eql(u8, ext, ".sa") or std.mem.eql(u8, ext, ".sab")) continue;
        candidate_count += 1;
        if (candidate_index == null) candidate_index = i;
    }
    if (candidate_index == null) return null;
    const source_index = candidate_index.?;
    const source_path = argv[source_index];
    const ext = std.fs.path.extension(source_path);

    if (candidate_count > 1) {
        try stderr.print("error[SA-LANGUAGE-FRONTEND]: multiple language source files are not supported in one invocation yet\n", .{});
        return .{ .handled = 1 };
    }

    if (std.mem.eql(u8, ext, sa2_extension) and (verb == .check or verb == .build)) {
        const code = try routeSa2Expansion(allocator, verb, argv, source_index, source_path, stdout, stderr, exec_options);
        return .{ .handled = code };
    }

    var plugin_auth = try buildPluginRuntimeAuthorization(allocator, argv);
    defer plugin_auth.deinit(allocator);
    var plugin_runtime = try plugins.Runtime.initFromEnvWithAuthorization(allocator, plugin_auth.input);
    defer plugin_runtime.deinit();
    // This runtime only ever dispatches argv the host constructed
    // itself (`sa <frontend> build ...`); the legacy two-layer
    // deprecation notice is for user-typed invocations, not routing.
    plugin_runtime.suppress_legacy_frontend_notice = true;
    const frontend = plugin_runtime.languageFrontendForExtension(ext) orelse {
        // LINE-HOST-BUILDEXE-GOCHAN: a source file whose extension no
        // installed frontend owns must fail loudly here. Falling through
        // to the host pipeline feeds the file to the SA flattener, which
        // reports a misleading ForbiddenSyntax trap on the first `fn`
        // brace (DEF-SCI-HOST-BUILDEXE-GOCHAN-FORBIDDEN). The host can
        // only meaningfully consume .sa/.sab directly; anything else
        // reaching the flattener is a routing failure, not SA syntax.
        // (An installed frontend is visible only in dev mode
        // SA_PLUGIN_DEV=1; without it the extension is unowned too.)
        try stderr.print("error[SA-LANGUAGE-FRONTEND]: no installed language frontend owns {s} files; install a language frontend plugin for {s} sources (dev mode: SA_PLUGIN_DEV=1) or pass a .sa source\n", .{ ext, ext });
        return .{ .handled = 1 };
    };

    const json_mode = hasJsonFlag(argv);
    if (terminal) {
        // Forward the whole command: sa check app.sla -> frontend check.
        // The argv goes through unchanged (see the project-verb
        // forwarding note); a host --no-incremental reaches the
        // frontend freshness gate via the environment instead.
        var fwd = std.array_list.Managed([]const u8).init(allocator);
        defer fwd.deinit();
        try fwd.append(argv[0]);
        try fwd.append(frontend);
        try fwd.appendSlice(argv[1..]);
        var bypass_old: ?[]u8 = null;
        if (frontendCacheBypassRequested(argv)) bypass_old = try setFrontendFreshnessBypass(allocator);
        defer restoreFrontendFreshnessBypass(allocator, bypass_old);
        if (try plugin_runtime.dispatchCommand(fwd.items, stdout, stderr, json_mode)) |code| {
            return .{ .handled = code };
        }
        try stderr.print("error[SA-LANGUAGE-FRONTEND]: language frontend {s} does not handle '{s}' for {s} files\n", .{ frontend, commandName(verb), ext });
        return .{ .handled = 1 };
    }

    // Build verbs: compile through the frontend, then continue the
    // builtin pipeline on the generated .sa file. Compile-service
    // contract v1 (docs/language_frontend_contract.md): the host picks
    // the output path and passes it explicitly with --out; the frontend
    // must write the SA text there and report failure with a nonzero
    // exit code. v1 output placement is the sibling <name>.sa; the host
    // cache service will move it under the cache directory later.
    const stem = source_path[0 .. source_path.len - ext.len];
    const sa_path = try std.fmt.allocPrint(allocator, "{s}.sa", .{stem});
    defer allocator.free(sa_path);
    var fwd = std.array_list.Managed([]const u8).init(allocator);
    defer fwd.deinit();
    try fwd.append(argv[0]);
    try fwd.append(frontend);
    try fwd.append("build");
    // DEF-BUILDEXE-NOINCREMENTAL: a host --no-incremental bypasses the
    // frontend freshness gate via the environment; no flag is injected
    // before the source (the frontend option parser would stop at the
    // unknown token and never see the source). Without the bypass the
    // freshness gate could serve a stale broker entry and the host
    // would build an executable from poisoned input.
    var bypass_old: ?[]u8 = null;
    if (frontendCacheBypassRequested(argv)) bypass_old = try setFrontendFreshnessBypass(allocator);
    defer restoreFrontendFreshnessBypass(allocator, bypass_old);
    try fwd.append(source_path);
    try fwd.append("--out");
    try fwd.append(sa_path);
    const frontend_start = if (stageTimingEnabled()) std.Io.Clock.awake.now(sio.io()) else null;
    const code = (try plugin_runtime.dispatchCommand(fwd.items, stdout, stderr, json_mode)) orelse {
        try stderr.print("error[SA-LANGUAGE-FRONTEND]: language frontend {s} does not provide a build command\n", .{frontend});
        return .{ .handled = 1 };
    };
    if (frontend_start) |start| {
        stderr.print("[stage-timing] frontend: {d:.3}ms\n", .{@as(f64, @floatFromInt(elapsedNs(start))) / 1_000_000.0}) catch {};
    }
    if (code != 0) return .{ .handled = code };

    const generated = blk: {
        sio.cwd().access(sa_path, .{}) catch break :blk false;
        break :blk true;
    };
    if (!generated) {
        try stderr.print("error[SA-LANGUAGE-FRONTEND]: language frontend {s} reported success but did not produce {s}\n", .{ frontend, sa_path });
        return .{ .handled = 1 };
    }

    var new_argv = std.array_list.Managed([]const u8).init(allocator);
    errdefer {
        for (new_argv.items) |arg| allocator.free(arg);
        new_argv.deinit();
    }
    for (argv, 0..) |arg, idx| {
        if (idx == source_index) {
            try new_argv.append(try allocator.dupe(u8, sa_path));
        } else {
            try new_argv.append(try allocator.dupe(u8, arg));
        }
    }
    return .{ .rewritten = try new_argv.toOwnedSlice() };
}

pub fn freeRewrittenArgs(allocator: std.mem.Allocator, args: [][]const u8) void {
    for (args) |arg| allocator.free(arg);
    allocator.free(args);
}

/// True when a require_plugin identity names the given language
/// frontend: the identity itself, its basename, or the conventional
/// `sa_plugin_<name>` source-directory basename.
pub fn pluginRequireNamesFrontend(identity: []const u8, frontend_name: []const u8) bool {
    if (std.mem.eql(u8, identity, frontend_name)) return true;
    const base = std.fs.path.basename(identity);
    if (std.mem.eql(u8, base, frontend_name)) return true;
    const prefix = "sa_plugin_";
    if (std.mem.startsWith(u8, base, prefix) and std.mem.eql(u8, base[prefix.len..], frontend_name)) return true;
    return false;
}
