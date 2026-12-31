const std = @import("std");

/// The file format of `stdx.log` exports. `src/log/log.zig` has the same tags.
const LogExport = enum { none, txt, zon };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const log_export = b.option(LogExport, "log_export", "File format for exported logs") orelse .none;

    const options = b.addOptions();
    options.addOption(LogExport, "log_export", log_export);
    const snapshot_update = b.option(bool, "snapshot_update", "Write snapshot files") orelse false;
    options.addOption(bool, "snapshot_update", snapshot_update);

    const module = b.addModule("stdx", .{
        .root_source_file = b.path("src/stdx.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addOptions("build_options", options);

    const tests = b.addRunArtifact(b.addTest(.{ .root_module = module }));

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&tests.step);
    test_step.dependOn(addLint(b, options));

    test_step.dependOn(addMutate(b, options));
}

/// Adds the `lint` step and returns the step that tests the linter.
fn addLint(b: *std.Build, options: *std.Build.Step.Options) *std.Build.Step {
    // The linter runs on the machine that builds, whatever the target is.
    const lint_module = b.createModule(.{
        .root_source_file = b.path("tools/lint/lint.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });

    const stdx_module = b.createModule(.{
        .root_source_file = b.path("src/stdx.zig"),
        .target = b.graph.host,
    });
    stdx_module.addOptions("build_options", options);
    lint_module.addImport("stdx", stdx_module);

    const lint_exe = b.addExecutable(.{
        .name = "lint",
        .root_module = lint_module,
    });

    const lint_cmd = b.addRunArtifact(lint_exe);
    lint_cmd.addFileArg(b.path("tools/lint/lint.zon"));
    lint_cmd.addPassthruArgs();
    lint_cmd.setCwd(b.path("."));
    // The files it reads are not inputs that the build system tracks.
    lint_cmd.has_side_effects = true;

    const lint_step = b.step("lint", "Check the source against tools/lint/lint.zon");
    lint_step.dependOn(&lint_cmd.step);

    const tests = b.addRunArtifact(b.addTest(.{ .root_module = lint_module }));

    return &tests.step;
}

/// Adds the `mutate` step, which runs mutation tests on `src/stdx.zig`. Returns
/// the step that tests the config file of the tool.
fn addMutate(b: *std.Build, options: *std.Build.Step.Options) *std.Build.Step {
    // The tool runs on the machine that builds, whatever the target is.
    const mutate_exe = b.addExecutable(.{
        .name = "mutate",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/mutate/mutate.zig"),
            .target = b.graph.host,
            .optimize = .safe,
        }),
    });

    const mutate_cmd = b.addRunArtifact(mutate_exe);
    mutate_cmd.addArgs(&.{ "--zig", b.graph.zig_exe, "--module" });
    mutate_cmd.addPrefixedFileArg("build_options=", options.getOutput());
    mutate_cmd.addArgs(&.{ "--config", "tools/mutate/mutate.zon" });
    mutate_cmd.addArg("src/stdx.zig");
    mutate_cmd.addPassthruArgs();
    mutate_cmd.setCwd(b.path("."));
    // The files it reads are not inputs that the build system tracks.
    mutate_cmd.has_side_effects = true;

    const mutate_step = b.step("mutate", "Run mutation tests on src/stdx.zig");
    mutate_step.dependOn(&mutate_cmd.step);

    const tests = b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tools/mutate/config.zig"),
        .target = b.graph.host,
    }) }));

    return &tests.step;
}
