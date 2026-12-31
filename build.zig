const std = @import("std");

/// The `lint` and `mutate` steps for a project that depends on `stdx`.
pub const tools = @import("tools/steps.zig");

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
    const lint_step = b.step("lint", "Check the source");
    test_step.dependOn(addLint(b, options, lint_step));

    test_step.dependOn(addMutate(b, options));

    test_step.dependOn(addDocs(b, options, module));
    test_step.dependOn(addUnrunToolTests(b));

    // Last, because it checks each test program that the `test` step runs.
    const paths: []const []const u8 = &@import("build.zig.zon").paths;
    const unrun_step = tools.addUnrunTestsFrom(b, b, .{ .test_step = test_step, .paths = paths });
    const format_step = tools.addFmtCheck(b, .{ .paths = paths });
    _ = tools.addCheck(b, &.{ format_step, lint_step, unrun_step, test_step });
}

/// Returns the step that tests the `unrun-tests` tool.
fn addUnrunToolTests(b: *std.Build) *std.Build.Step {
    const tests = b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/unrun_tests/unrun_tests.zig"),
            .target = b.graph.host,
        }),
    }));

    return &tests.step;
}

/// Adds the `docs` step, which makes the API pages from the doc comments and
/// serves them. Returns the step that tests the server.
fn addDocs(b: *std.Build, options: *std.Build.Step.Options, module: *std.Build.Module) *std.Build.Step {
    const object = b.addObject(.{ .name = "stdx", .root_module = module });
    const install = b.addInstallDirectory(.{
        .source_dir = object.getEmittedDocs(),
        .install_dir = .prefix,
        .install_subdir = "docs",
    });

    const server_module = b.createModule(.{
        .root_source_file = b.path("tools/docs/docs.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    server_module.addImport("stdx", hostStdx(b, options));

    const server = b.addRunArtifact(b.addExecutable(.{ .name = "docs", .root_module = server_module }));
    server.addPrefixedDirectoryArg("--dir=", object.getEmittedDocs());
    server.addPrefixedDirectoryArg("--source=", b.path("src"));
    server.addPassthruArgs();
    // The server runs until Ctrl-C, so its output cannot wait for the end.
    server.stdio = .inherit;
    server.step.dependOn(&install.step);

    b.step("docs", "Build the API pages, serve them and open them").dependOn(&server.step);

    const tests_module = b.createModule(.{
        .root_source_file = b.path("tools/docs/docs.zig"),
        .target = b.graph.host,
    });
    tests_module.addImport("stdx", hostStdx(b, options));

    return &b.addRunArtifact(b.addTest(.{ .root_module = tests_module })).step;
}

/// The `stdx` module for a tool. The tool runs on the machine that builds.
fn hostStdx(b: *std.Build, options: *std.Build.Step.Options) *std.Build.Module {
    const stdx_module = b.createModule(.{
        .root_source_file = b.path("src/stdx.zig"),
        .target = b.graph.host,
    });
    stdx_module.addOptions("build_options", options);

    return stdx_module;
}

/// Adds the linter to `lint_step` and returns the step that tests the linter.
fn addLint(b: *std.Build, options: *std.Build.Step.Options, lint_step: *std.Build.Step) *std.Build.Step {
    // The linter runs on the machine that builds, whatever the target is.
    const lint_module = b.createModule(.{
        .root_source_file = b.path("tools/lint/lint.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });

    lint_module.addImport("stdx", hostStdx(b, options));

    const lint_exe = b.addExecutable(.{
        .name = "lint",
        .root_module = lint_module,
    });

    const lint_cmd = b.addRunArtifact(lint_exe);
    // `-` reads `lint.zon` if there is one, and has the default rules if not.
    lint_cmd.addArg("-");
    const paths: []const []const u8 = &@import("build.zig.zon").paths;
    for (paths) |path| lint_cmd.addArgs(&.{ "--default", path });
    lint_cmd.addPassthruArgs();
    lint_cmd.setCwd(b.path("."));
    // The files it reads are not inputs that the build system tracks.
    lint_cmd.has_side_effects = true;

    lint_step.dependOn(&lint_cmd.step);

    const tests = b.addRunArtifact(b.addTest(.{ .root_module = lint_module }));

    return &tests.step;
}

/// Adds the `mutate` step, which runs mutation tests on `src/stdx.zig`. Returns
/// the step that tests the parts of the tool.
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
    mutate_cmd.addArg("src/stdx.zig");
    mutate_cmd.addPassthruArgs();
    mutate_cmd.setCwd(b.path("."));
    // The files it reads are not inputs that the build system tracks.
    mutate_cmd.has_side_effects = true;

    const mutate_step = b.step("mutate", "Run mutation tests on src/stdx.zig");
    mutate_step.dependOn(&mutate_cmd.step);

    const tests = b.step("test-mutate", "Test the parts of the mutate tool");
    const run_tests = b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/mutate/mutate.zig"),
            .target = b.graph.host,
            // `tests/memory_test.zig` asks the C library for the process id.
            .link_libc = true,
        }),
    }));
    tests.dependOn(&run_tests.step);

    return tests;
}
