const std = @import("std");
const BuildCtx = @import("ctx.zig").BuildCtx;
const pathFromRoot = @import("paths.zig").pathFromRoot;
const targetSaStdAsmArchivePath = @import("paths.zig").targetSaStdAsmArchivePath;

/// Build the asm route's std archive (libsa_std_asm.a) from this tree and
/// install it next to libsa_std.a. The archive is the asm driver's std
/// link set beyond the embedded runtime stub: freestanding C runtime
/// objects (experiments/asm_exp/sa_rtnet.c, sa_rtrest.c) + one object per
/// sa_std/*.sa module emitted with the just-built `sa build-asm --lib`.
/// Generation runs through scripts/prep_asm_std_archive.py (mirrors
/// experiments/asm_exp/link_model.py --prep); the driver defaults to the
/// installed archive when SA_ASM_STD_ARCHIVE is unset (see
/// src/cli/build_asm_link.zig:asmStdArchive).
///
/// The prep step has no declared outputs, so it runs on every build that
/// reaches the install step (~5 s, parallel) and the archive can never go
/// stale when a sa_std module changes. Objects live in a per-run temp dir
/// inside the script; only the final archive + manifest are published.
///
/// Host Linux x86-64 only: the archive is x86-64 asm + freestanding C.
/// Other targets keep today's env-only behaviour (no step, no archive).
pub fn buildAsmStdArchive(ctx: *BuildCtx) void {
    const b = ctx.b;
    const target = ctx.target;
    if (target.result.os.tag != .linux or target.result.cpu.arch != .x86_64) return;
    const exe = ctx.exe;

    const prep = b.addSystemCommand(&.{"python3"});
    prep.addFileArg(b.path("scripts/prep_asm_std_archive.py"));
    prep.addArg("--sa");
    prep.addFileArg(exe.getEmittedBin());
    prep.addArg("--root");
    prep.addArg(pathFromRoot(b, "."));
    prep.addArg("--out");
    prep.addArg(pathFromRoot(b, "artifacts/sa_std_asm"));
    prep.addArg("--jobs");
    prep.addArg("8");

    const archive = b.path("artifacts/sa_std_asm/libsa_std_asm.a");
    const install_archive = b.addInstallFile(archive, "lib/libsa_std_asm.a");
    install_archive.step.dependOn(&prep.step);
    const modules = b.path("artifacts/sa_std_asm/libsa_std_asm_modules.a");
    const install_modules = b.addInstallFile(modules, "lib/libsa_std_asm_modules.a");
    install_modules.step.dependOn(&prep.step);
    const sync_archive = b.addUpdateSourceFiles();
    sync_archive.addCopyFileToSource(modules, "artifacts/sa_std/libsa_std_asm_modules.a");
    sync_archive.addCopyFileToSource(archive, targetSaStdAsmArchivePath());
    sync_archive.step.dependOn(&prep.step);
    b.getInstallStep().dependOn(&install_modules.step);
    b.getInstallStep().dependOn(&install_archive.step);
    b.getInstallStep().dependOn(&sync_archive.step);

    const archive_step = b.step("asm-std-archive", "Build and install the asm route's std archive (libsa_std_asm.a)");
    archive_step.dependOn(&install_modules.step);
    archive_step.dependOn(&install_archive.step);
    archive_step.dependOn(&sync_archive.step);
}
