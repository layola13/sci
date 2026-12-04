const BuildCtx = @import("ctx.zig").BuildCtx;

pub fn buildFnSize(ctx: *BuildCtx) void {
    const b = ctx.b;
    const module = b.createModule(.{
        .root_source_file = b.path("fn_size_census.zig"),
        .target = ctx.target,
        .optimize = ctx.optimize,
        .link_libc = true,
    });
    module.addImport("sio", ctx.sio_module);
    module.addOptions("build_options", ctx.build_options);
    const exe = b.addExecutable(.{
        .name = "fn-size-census",
        .root_module = module,
    });
    const install = b.addInstallArtifact(exe, .{});
    const step = b.step("fn-size-census", "Build the flattened function-size census tool");
    step.dependOn(&install.step);
}
