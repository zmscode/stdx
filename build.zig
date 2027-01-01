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
    // A project adds this module for its benchmark files. It depends only on std.
    const bench = b.addModule("bench", .{
        .root_source_file = b.path("src/bench/bench.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addImport("bench", bench);

    const tests = b.addRunArtifact(b.addTest(.{ .root_module = module }));

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&tests.step);

    addBenchRunnerTest(b, test_step, bench, target, optimize);

    const examples = [_]struct { step: []const u8, file: []const u8, description: []const u8 }{
        .{ .step = "demo", .file = "examples/tui.zig", .description = "Run the full screen demo" },
        .{ .step = "browse", .file = "examples/browse.zig", .description = "Run the file browser" },
        .{ .step = "live", .file = "examples/live.zig", .description = "Run a command and watch its output" },
    };
    for (examples) |example| {
        const program = b.addExecutable(.{
            .name = example.step,
            .root_module = b.createModule(.{
                .root_source_file = b.path(example.file),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "stdx", .module = module }},
            }),
        });
        // The tests also compile each example, so that none goes out of date.
        test_step.dependOn(&program.step);
        const run = b.addRunArtifact(program);
        run.addPassthruArgs();
        // An example reads keys, so it needs the terminal of the user.
        run.stdio = .inherit;
        b.step(example.step, example.description).dependOn(&run.step);
    }
}

/// Runs the benchmark runner on the example benchmarks, so that it cannot go out
/// of date.
fn addBenchRunnerTest(
    b: *std.Build,
    test_step: *std.Build.Step,
    bench: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const benchmarks = b.createModule(.{
        .root_source_file = b.path("examples/benchmarks.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "bench", .module = bench }},
    });
    const runner = b.addExecutable(.{
        .name = "bench-runner",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bench/runner.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "bench", .module = bench },
                .{ .name = "benchmarks", .module = benchmarks },
            },
        }),
    });

    const list = b.addRunArtifact(runner);
    list.addArg("list");
    _ = list.addOutputFileArg("list.zon");
    const run = b.addRunArtifact(runner);
    run.addArgs(&.{ "run", "benchHash" });
    _ = run.addOutputFileArg("samples.zon");
    run.addArgs(&.{ "--size=1000", "--samples=2", "--sample-ms=1" });
    test_step.dependOn(&list.step);
    test_step.dependOn(&run.step);
}
