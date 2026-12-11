const std = @import("std");
const CompileOptions = @import("types.zig").CompileOptions;
const DceMode = @import("../emit_options.zig").DceMode;
const AsmOptMode = @import("../emit_options.zig").AsmOptMode;
const AsmSecurityFlag = @import("../emit_options.zig").AsmSecurityFlag;

pub fn consumeCompileOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    if (try consumeJobsOption(arg, args, index, options)) return true;
    if (try consumeFnSizeOption(arg, args, index, options)) return true;
    if (try consumeDceOption(arg, args, index, options)) return true;
    if (try consumeAsmOptOption(arg, args, index, options)) return true;
    if (try consumeAsmSecurityOption(arg, args, index, options)) return true;
    if (try consumePackageOption(arg, args, index, options)) return true;
    if (consumeProfileOption(arg, options)) return true;
    if (consumeMemReportOption(arg, options)) return true;
    if (try consumePermissionSetOption(arg, args, index, options)) return true;
    if (consumeAllowOption(arg, options)) return true;
    if (std.mem.eql(u8, arg, "--fast-math")) {
        options.fast_math = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--offline")) {
        options.offline = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--no-incremental")) {
        // Skip the *project* build cache only (executeBuildExe etc.
        // consult options.incremental_cache). The toolchain warm caches
        // (tree-digest + expanded-import + verdict) are keyed by content
        // fingerprints and are safe on a fresh build; disabling them here
        // forced a full sa_std tree hash (~110-160 ms) on every
        // --no-incremental build (SEG-89). Callers that need the
        // process-wide bypass still set it explicitly via
        // warm_cache_bypass.setWarmCacheBypass() (tests, explicit no-cache
        // paths); those semantics are unchanged.
        options.incremental_cache = false;
        return true;
    }
    if (std.mem.startsWith(u8, arg, "--project-root=")) {
        options.project_root = arg["--project-root=".len..];
        if (options.project_root.?.len == 0) return error.InvalidPath;
        return true;
    }
    if (std.mem.eql(u8, arg, "--project-root")) {
        if (index.* + 1 >= args.len) return error.InvalidPath;
        options.project_root = args[index.* + 1];
        if (options.project_root.?.len == 0) return error.InvalidPath;
        index.* += 1;
        return true;
    }
    if (std.mem.eql(u8, arg, "--ci")) {
        options.ci = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--default-immutable")) {
        options.default_immutable = true;
        // No cache bypass is needed here anymore: the mutability mode is
        // part of the project build cache key (see computeProjectBuildKey),
        // so a cached artifact from the mutable mode can never be reused
        // for the immutable mode — the two modes simply key differently.
        return true;
    }
    if (std.mem.startsWith(u8, arg, "--target=")) {
        const triple = arg["--target=".len..];
        if (triple.len == 0) return error.InvalidTarget;
        options.target_triple = triple;
        return true;
    }
    if (std.mem.eql(u8, arg, "--target")) {
        if (index.* + 1 >= args.len) return error.InvalidTarget;
        const triple = args[index.* + 1];
        if (triple.len == 0) return error.InvalidTarget;
        options.target_triple = triple;
        index.* += 1;
        return true;
    }
    if (std.mem.eql(u8, arg, "--allow-unaudited-risks")) {
        options.allow_unaudited_risks = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--yes") or std.mem.eql(u8, arg, "--auto-approve")) {
        options.auto_approve_requested = true;
        return true;
    }
    return false;
}

pub fn consumePackageOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    if (std.mem.startsWith(u8, arg, "--package=")) {
        options.package_name = arg["--package=".len..];
        if (options.package_name.?.len == 0) return error.UnknownPackage;
        return true;
    }
    if (std.mem.eql(u8, arg, "--package") or std.mem.eql(u8, arg, "-p")) {
        if (index.* + 1 >= args.len) return error.UnknownPackage;
        options.package_name = args[index.* + 1];
        if (options.package_name.?.len == 0) return error.UnknownPackage;
        index.* += 1;
        return true;
    }
    if (std.mem.startsWith(u8, arg, "-p=")) {
        options.package_name = arg["-p=".len..];
        if (options.package_name.?.len == 0) return error.UnknownPackage;
        return true;
    }
    return false;
}

pub fn consumeDceOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    if (std.mem.startsWith(u8, arg, "--dce=")) {
        options.dce = try parseDceValue(arg["--dce=".len..]);
        return true;
    }
    if (std.mem.eql(u8, arg, "--dce")) {
        if (index.* + 1 >= args.len) return error.MissingDceMode;
        options.dce = try parseDceValue(args[index.* + 1]);
        index.* += 1;
        return true;
    }
    if (std.mem.eql(u8, arg, "--no-dce")) {
        options.dce = .no;
        return true;
    }
    return false;
}

/// `--asm-opt=off|roundtrip|basic` / `--asm-opt off|roundtrip|basic`. A bare
/// `--asm-opt` or an unknown spelling is an error, never a silent fallback
/// (CB 57, SEG70).
pub fn consumeAsmOptOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    if (std.mem.startsWith(u8, arg, "--asm-opt=")) {
        options.asm_opt = try parseAsmOptValue(arg["--asm-opt=".len..]);
        return true;
    }
    if (std.mem.eql(u8, arg, "--asm-opt")) {
        if (index.* + 1 >= args.len) return error.MissingAsmOptMode;
        options.asm_opt = try parseAsmOptValue(args[index.* + 1]);
        index.* += 1;
        return true;
    }
    return false;
}

fn parseAsmOptValue(text: []const u8) !AsmOptMode {
    return AsmOptMode.parse(text) orelse error.InvalidAsmOptMode;
}

/// SEG105 Phase 3: `--asm-retpoline=off|on` / `--asm-cet=off|on` and their
/// space-separated forms. A missing or unknown value is an error, never a
/// silent fallback to off. Both flags are off unless explicitly enabled.
pub fn consumeAsmSecurityOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    if (std.mem.eql(u8, arg, "--asm-loop-homes") or std.mem.startsWith(u8, arg, "--asm-loop-homes=")) {
        const value = if (std.mem.eql(u8, arg, "--asm-loop-homes")) blk: {
            if (index.* + 1 >= args.len) return error.MissingAsmLoopHomesValue;
            index.* += 1;
            break :blk args[index.*];
        } else arg["--asm-loop-homes=".len..];
        options.asm_loop_homes = (AsmSecurityFlag.parse(value) orelse return error.InvalidAsmLoopHomesValue).enabled();
        return true;
    }
    if (std.mem.eql(u8, arg, "--asm-index-loads") or std.mem.startsWith(u8, arg, "--asm-index-loads=")) {
        const value = if (std.mem.eql(u8, arg, "--asm-index-loads")) blk: {
            if (index.* + 1 >= args.len) return error.MissingAsmIndexLoadsValue;
            index.* += 1;
            break :blk args[index.*];
        } else arg["--asm-index-loads=".len..];
        options.asm_index_loads = (AsmSecurityFlag.parse(value) orelse return error.InvalidAsmIndexLoadsValue).enabled();
        return true;
    }
    const specs = [_]struct {
        prefix: []const u8,
        bare: []const u8,
        missing: anyerror,
        invalid: anyerror,
        field: *AsmSecurityFlag,
    }{
        .{ .prefix = "--asm-retpoline=", .bare = "--asm-retpoline", .missing = error.MissingAsmRetpolineValue, .invalid = error.InvalidAsmRetpolineValue, .field = &options.asm_retpoline },
        .{ .prefix = "--asm-cet=", .bare = "--asm-cet", .missing = error.MissingAsmCetValue, .invalid = error.InvalidAsmCetValue, .field = &options.asm_cet_endbr64 },
    };
    for (specs) |spec| {
        if (std.mem.startsWith(u8, arg, spec.prefix)) {
            spec.field.* = AsmSecurityFlag.parse(arg[spec.prefix.len..]) orelse return spec.invalid;
            return true;
        }
        if (std.mem.eql(u8, arg, spec.bare)) {
            if (index.* + 1 >= args.len) return spec.missing;
            spec.field.* = AsmSecurityFlag.parse(args[index.* + 1]) orelse return spec.invalid;
            index.* += 1;
            return true;
        }
    }
    return false;
}

pub fn consumePermissionSetOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    if (std.mem.startsWith(u8, arg, "--permission-set=")) {
        options.permission_set = arg["--permission-set=".len..];
        if (options.permission_set.?.len == 0) return error.InvalidPermissionSet;
        return true;
    }
    if (std.mem.eql(u8, arg, "--permission-set")) {
        if (index.* + 1 >= args.len) return error.MissingPermissionSet;
        options.permission_set = args[index.* + 1];
        index.* += 1;
        return true;
    }
    if (std.mem.startsWith(u8, arg, "-P=")) {
        options.permission_set = arg["-P=".len..];
        if (options.permission_set.?.len == 0) return error.InvalidPermissionSet;
        return true;
    }
    if (std.mem.eql(u8, arg, "-P")) {
        options.permission_set = "default";
        return true;
    }
    return false;
}

pub fn consumeAllowOption(arg: []const u8, options: *CompileOptions) bool {
    if (std.mem.eql(u8, arg, "--allow-env") or std.mem.startsWith(u8, arg, "--allow-env=")) {
        options.allow_env_requested = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--allow-net") or std.mem.startsWith(u8, arg, "--allow-net=")) {
        options.allow_net_requested = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--allow-read") or std.mem.startsWith(u8, arg, "--allow-read=")) {
        options.allow_read_requested = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--allow-write") or std.mem.startsWith(u8, arg, "--allow-write=")) {
        options.allow_write_requested = true;
        return true;
    }
    if (std.mem.eql(u8, arg, "--allow-run") or std.mem.startsWith(u8, arg, "--allow-run=")) {
        options.allow_run_requested = true;
        return true;
    }
    return false;
}

/// `--fn-size-info|warn|error N` (and the `=` form) override one tier of the
/// 2000/3000/10000 defaults. Positivity is checked here; the monotonicity of
/// the merged triple is checked by the guard itself so flag order is
/// irrelevant and an illegal spec can never silently fall back to defaults.
pub fn consumeFnSizeOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    const fields = [_]struct { flag: []const u8, which: u8 }{
        .{ .flag = "--fn-size-info", .which = 0 },
        .{ .flag = "--fn-size-warn", .which = 1 },
        .{ .flag = "--fn-size-error", .which = 2 },
    };
    for (fields) |field| {
        var value: ?[]const u8 = null;
        if (std.mem.eql(u8, arg, field.flag)) {
            if (index.* + 1 >= args.len) return error.MissingFnSizeThreshold;
            index.* += 1;
            value = args[index.*];
        } else if (arg.len > field.flag.len and std.mem.startsWith(u8, arg, field.flag) and arg[field.flag.len] == '=') {
            value = arg[field.flag.len + 1 ..];
        } else {
            continue;
        }
        const parsed = std.fmt.parseInt(u32, value.?, 10) catch return error.InvalidFnSizeThreshold;
        if (parsed == 0) return error.InvalidFnSizeThreshold;
        switch (field.which) {
            0 => options.fn_size.info = parsed,
            1 => options.fn_size.warn = parsed,
            else => options.fn_size.err = parsed,
        }
        options.fn_size.custom = true;
        return true;
    }
    return false;
}

pub fn consumeJobsOption(arg: []const u8, args: []const []const u8, index: *usize, options: *CompileOptions) !bool {
    if (!std.mem.eql(u8, arg, "--jobs")) return false;
    if (index.* + 1 >= args.len) return error.MissingJobs;
    options.jobs = try parseJobsValue(args[index.* + 1]);
    options.jobs_explicit = true;
    index.* += 1;
    return true;
}

pub fn consumeProfileOption(arg: []const u8, options: *CompileOptions) bool {
    if (!std.mem.eql(u8, arg, "--profile")) return false;
    options.profile = true;
    return true;
}

pub fn consumeMemReportOption(arg: []const u8, options: *CompileOptions) bool {
    if (!std.mem.eql(u8, arg, "--mem-report")) return false;
    options.mem_report = true;
    return true;
}

pub fn parseDceValue(text: []const u8) !DceMode {
    return DceMode.parse(text) orelse error.InvalidDceMode;
}

pub fn parseJobsValue(text: []const u8) !?usize {
    if (std.mem.eql(u8, text, "auto")) return null;
    const jobs = std.fmt.parseInt(usize, text, 10) catch return error.InvalidJobs;
    if (jobs == 0) return error.InvalidJobs;
    return jobs;
}
