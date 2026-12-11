const std = @import("std");
const builtin = @import("builtin");
const BuildCtx = @import("ctx.zig").BuildCtx;
const targetSaStdSyncPath = @import("paths.zig").targetSaStdSyncPath;
const addHostThreadShimToModule = @import("llvm.zig").addHostThreadShimToModule;
const addTaskCtxToModule = @import("llvm.zig").addTaskCtxToModule;
const addB64SwizzleToModule = @import("llvm.zig").addB64SwizzleToModule;

/// ISA ceiling for the shipped sa_std archive (muse 48197).
///
/// The archive is linked into every user program, and sa_std only
/// assumes x86-64-v3 (AVX2). Building it for the build host's native
/// CPU (the standardTargetOptions default) bakes EVEX/AVX-512 into
/// libsa_std.a on an AVX512 host (measured zmm=2425), and every
/// program linking it then SIGILLs on a v3-only machine. Pin any
/// x86_64 archive target -- native or cross, whatever -Dcpu said --
/// to x86_64_v3, mirroring the zigcc (47937) and LLVM shim (48081)
/// caps. Non-x86_64 targets are returned unchanged. The sync path
/// still derives from the original target, so the archive lands in
/// the same artifacts/sa_std location as before.
fn cappedSaStdTarget(b: *std.Build, target: std.Build.ResolvedTarget) std.Build.ResolvedTarget {
    if (target.result.cpu.arch != .x86_64) return target;
    // Start from the original query, not fromTarget: a native query
    // must stay native (arch/os unset) or zig stops searching the
    // host paths for the ICU system libraries the archive links.
    // Only the CPU model and feature sets are overridden -- the same
    // shape as a manual -Dcpu=x86_64_v3 build.
    var query = target.query;
    query.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 };
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    return b.resolveTargetQuery(query);
}

/// ICU is a host system library: only a linux target identical to the
/// build host (arch + abi) can resolve icuuc/icudata from host paths.
/// Cross linux archives (musl, aarch64, ...) must not link it here --
/// zig fails the whole archive build with "unable to find dynamic
/// system library icuuc" when no target sysroot is configured, even
/// though a static archive does not resolve symbols. The archive
/// keeps its undefined unorm2_* references; the final user link
/// satisfies them from the target sysroot (muse 48388 patrol).
fn linksHostIcu(target: std.Build.ResolvedTarget) bool {
    return target.result.os.tag == .linux and
        target.result.cpu.arch == builtin.target.cpu.arch and
        target.result.abi == builtin.target.abi;
}

/// build.zig lines 135-220.
pub fn buildSaStd(ctx: *BuildCtx) void {
    const b = ctx.b;
    const target = ctx.target;
    const optimize = ctx.optimize;
    const sio_module = ctx.sio_module;
    const sa_net_primitives_module = ctx.sa_net_primitives_module;
    const sa_ws_stream_module = ctx.sa_ws_stream_module;
    const sa_std_root = ctx.sa_std_root;
    const archive_target = cappedSaStdTarget(b, target);
    // The shared import modules were created for the (possibly native)
    // build target; the archive must compile its copies of sio / net
    // primitives / ws stream under the same ISA ceiling, so it gets
    // its own module instances rooted at the capped target. When the
    // target is not x86_64 the cap is a no-op and the shared modules
    // are reused as before.
    const capped = target.result.cpu.arch == .x86_64;
    const archive_sio_module = if (capped) b.createModule(.{
        .root_source_file = b.path("src/sa_io.zig"),
        .target = archive_target,
        .optimize = optimize,
    }) else sio_module;
    const archive_net_module = if (capped) b.createModule(.{
        .root_source_file = b.path("src/runtime/sa_net_primitives.zig"),
        .target = archive_target,
        .optimize = optimize,
    }) else sa_net_primitives_module;
    const archive_ws_module = if (capped) blk: {
        const m = b.createModule(.{
            .root_source_file = b.path("src/runtime/sa_ws_stream.zig"),
            .target = archive_target,
            .optimize = optimize,
        });
        m.addImport("sa_net_primitives", archive_net_module);
        break :blk m;
    } else sa_ws_stream_module;

    // wasm32-wasi baseline has no atomics. The archive's forced export set
    // retains host-thread code whose Zig std.Thread.join emits
    // memory.atomic.wait32; in a Debug build that instruction is codegen'd
    // even though no wasm cell reaches it, and the baseline CPU rejects it.
    // Optimizing the wasm archive drops that unreachable code before codegen.
    // The pthread host source itself takes a no-threads stance on wasi (see
    // sa_pthread_host.c). Native archives keep Debug info and the real shims.
    const lib_optimize: std.builtin.OptimizeMode = if (target.result.os.tag == .wasi) .ReleaseFast else optimize;
    const sa_std_static_module = b.createModule(.{
        .root_source_file = b.path(sa_std_root),
        .target = archive_target,
        .optimize = lib_optimize,
        .link_libc = true,
        // The wasm sa_std archive is a single 8009-function object; ~4.4 MB
        // (32%) of its Debug-mode 14 MB is DWARF that consumers never use
        // (a program's own debug info lives in its .sa.bc, emitted
        // separately). Stripping at build time keeps the runtime object small
        // so `sa build-wasm`'s link step does not have to parse/relocate it.
        // Native archives keep debug info for debugger-friendly dev builds.
        .strip = if (target.result.os.tag == .wasi) true else null,
    });
    sa_std_static_module.addImport("sio", archive_sio_module);
    sa_std_static_module.addImport("sa_net_primitives", archive_net_module);
    sa_std_static_module.addImport("sa_ws_stream", archive_ws_module);
    addHostThreadShimToModule(b, sa_std_static_module, target.result.os.tag);
    addB64SwizzleToModule(b, sa_std_static_module);
    addTaskCtxToModule(b, sa_std_static_module, target.result);
    if (linksHostIcu(target)) {
        // Unicode normalization (ICU) for sa_unicode_normalize.
        sa_std_static_module.linkSystemLibrary("icuuc", .{});
        sa_std_static_module.linkSystemLibrary("icudata", .{});
    }
    const sa_std_static = b.addLibrary(.{
        .name = "sa_std",
        .root_module = sa_std_static_module,
        .linkage = .static,
    });
    ctx.sa_std_static = sa_std_static;
    // The runtime compiles as a single compilation-unit object; without
    // per-function/per-data sections, one anchor reference (every program
    // main calls sa_install_sigpipe_ignore) forces the linker to take the
    // entire runtime object into every executable. Section splitting lets
    // --gc-sections executable links keep only the reachable runtime.
    sa_std_static.link_function_sections = true;
    sa_std_static.link_data_sections = true;
    const install_sa_std_static = b.addInstallArtifact(sa_std_static, .{});
    ctx.install_sa_std_static = install_sa_std_static;
    const sync_sa_std_artifact = b.addUpdateSourceFiles();
    ctx.sync_sa_std_artifact = sync_sa_std_artifact;
    sync_sa_std_artifact.addCopyFileToSource(sa_std_static.getEmittedBin(), targetSaStdSyncPath(b, target));

    const sa_std_shared_module = b.createModule(.{
        .root_source_file = b.path(sa_std_root),
        .target = archive_target,
        .optimize = optimize,
        .link_libc = true,
    });
    sa_std_shared_module.addImport("sio", archive_sio_module);
    sa_std_shared_module.addImport("sa_net_primitives", archive_net_module);
    sa_std_shared_module.addImport("sa_ws_stream", archive_ws_module);
    addHostThreadShimToModule(b, sa_std_shared_module, target.result.os.tag);
    addB64SwizzleToModule(b, sa_std_shared_module);
    addTaskCtxToModule(b, sa_std_shared_module, target.result);
    if (linksHostIcu(target)) {
        // Unicode normalization (ICU) for sa_unicode_normalize.
        sa_std_shared_module.linkSystemLibrary("icuuc", .{});
        sa_std_shared_module.linkSystemLibrary("icudata", .{});
    }
    const sa_std_shared = b.addLibrary(.{
        .name = "sa_std",
        .root_module = sa_std_shared_module,
        .linkage = .dynamic,
    });
    const install_sa_std_shared = b.addInstallArtifact(sa_std_shared, .{});

    const install_sa_std_header = b.addInstallHeaderFile(b.path("src/runtime/sa_std.h"), "sa_std.h");
    ctx.install_sa_std_header = install_sa_std_header;
    // Install the static runtime and public header for both supported hosts.
    // Windows is a bootstrap runtime today, but its .lib is still required by
    // native build-exe and release packaging. The shared runtime remains a
    // Linux artifact until the Windows DLL ABI is promoted beyond bootstrap.
    b.getInstallStep().dependOn(&install_sa_std_static.step);
    b.getInstallStep().dependOn(&sync_sa_std_artifact.step);
    b.getInstallStep().dependOn(&install_sa_std_header.step);
    if (target.result.os.tag != .windows) {
        b.getInstallStep().dependOn(&install_sa_std_shared.step);
    }

    const sa_std_static_step = b.step("sa-std-static", "Build and install the static SA standard runtime library");
    sa_std_static_step.dependOn(&install_sa_std_static.step);
    sa_std_static_step.dependOn(&sync_sa_std_artifact.step);
    sa_std_static_step.dependOn(&install_sa_std_header.step);

    const sa_std_shared_step = b.step("sa-std-shared", "Build and install the shared SA standard runtime library");
    sa_std_shared_step.dependOn(&install_sa_std_shared.step);
    sa_std_shared_step.dependOn(&install_sa_std_header.step);

    const test_step = b.step("test", "Run unit tests");
    ctx.test_step = test_step;
}
