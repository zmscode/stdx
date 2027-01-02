const std = @import("std");

/// The file format of `stdx.log` exports. `src/log/log.zig` has the same tags.
const LogExport = enum { none, txt, zon };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const log_export = b.option(LogExport, "log_export", "File format for exported logs") orelse .none;

    const snapshot_update = b.option(bool, "snapshot_update", "Write snapshot files") orelse false;
    const trace = b.option(bool, "trace", "Record the events of stdx.trace") orelse false;
    const settings: Settings = .{
        .log_export = log_export,
        .snapshot_update = snapshot_update,
        .trace = trace,
    };

    const module = b.addModule("stdx", .{
        .root_source_file = b.path("src/stdx.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addOptions("build_options", settings.options(b));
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

    addExampleTests(b, test_step, module, bench, target, optimize, settings);
    addBenchRunnerTest(b, test_step, bench, target, optimize);
    addTraceTests(b, test_step, bench, target, optimize, settings);

    const examples = [_]struct { step: []const u8, file: []const u8, description: []const u8 }{
        .{ .step = "demo", .file = "examples/tui.zig", .description = "Run the full screen demo" },
        .{ .step = "gallery", .file = "examples/gallery.zig", .description = "See each terminal widget" },
        .{ .step = "dashboard", .file = "examples/dashboard.zig", .description = "Run the dashboard example" },
        .{ .step = "browse", .file = "examples/browse.zig", .description = "Run the file browser" },
        .{ .step = "live", .file = "examples/live.zig", .description = "Run a command and watch its output" },
        .{ .step = "shell", .file = "examples/shell.zig", .description = "Run shells in two panels" },
        .{ .step = "trace-example", .file = "examples/trace.zig", .description = "Write an example trace" },
        .{ .step = "csv-speed", .file = "examples/csv_speed.zig", .description = "Measure stdx.grammars.csv" },
        .{ .step = "json-speed", .file = "examples/json_speed.zig", .description = "Measure stdx.json" },
        .{ .step = "simd-speed", .file = "examples/simd_speed.zig", .description = "Measure stdx.simd" },
        .{ .step = "sort-speed", .file = "examples/sort_speed.zig", .description = "Measure stdx.sort" },
        .{ .step = "zon-speed", .file = "examples/zon_speed.zig", .description = "Measure stdx.zon" },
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

/// The values that the code of `stdx` reads with `@import("build_options")`.
const Settings = struct {
    log_export: LogExport,
    snapshot_update: bool,
    trace: bool,

    fn options(settings: Settings, b: *std.Build) *std.Build.Step.Options {
        const step = b.addOptions();
        step.addOption(LogExport, "log_export", settings.log_export);
        step.addOption(bool, "snapshot_update", settings.snapshot_update);
        step.addOption(bool, "trace", settings.trace);
        return step;
    }
};

/// Runs the tests of tracing with it on and with it off, whatever `-Dtrace` says.
fn addTraceTests(
    b: *std.Build,
    test_step: *std.Build.Step,
    bench: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    settings: Settings,
) void {
    for ([_]bool{ false, true }) |trace| {
        var each = settings;
        each.trace = trace;
        addTraceTest(b, test_step, bench, target, optimize, each);
    }
}

/// Tests the crash dump with a child process that crashes, and, with tracing on,
/// the public API of `stdx.trace`.
fn addTraceTest(
    b: *std.Build,
    test_step: *std.Build.Step,
    bench: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    settings: Settings,
) void {
    const module = b.createModule(.{
        .root_source_file = b.path("src/stdx.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "bench", .module = bench }},
    });
    module.addOptions("build_options", settings.options(b));
    const imports: []const std.Build.Module.Import = &.{.{ .name = "stdx", .module = module }};

    const child = b.addExecutable(.{
        .name = "crash-child",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/trace/tests/crash_child.zig"),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        }),
    });
    const child_options = b.addOptions();
    child_options.addOptionPath("crash_child", child.getEmittedBin());
    child_options.addOption(bool, "trace", settings.trace);
    const crash_test = b.createModule(.{
        .root_source_file = b.path("src/trace/tests/crash_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
    });
    crash_test.addOptions("child_options", child_options);
    const run_crash_test = b.addRunArtifact(b.addTest(.{ .root_module = crash_test }));
    test_step.dependOn(&run_crash_test.step);

    if (!settings.trace) return;
    const api_test = b.createModule(.{
        .root_source_file = b.path("src/trace/tests/traced_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
    });
    const run_api_test = b.addRunArtifact(b.addTest(.{ .root_module = api_test }));
    test_step.dependOn(&run_api_test.step);
}

/// Compiles the programs of each `examples.md` and the examples of the doc
/// comments, and runs the program of `-Dexample`.
fn addExampleTests(
    b: *std.Build,
    test_step: *std.Build.Step,
    module: *std.Build.Module,
    bench: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    settings: Settings,
) void {
    const extract = b.addExecutable(.{
        .name = "doc-examples",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/doc_examples.zig"),
            .target = b.graph.host,
        }),
    });
    // The path of a copy changes with its content. Thus the tool runs again after a
    // change, and builds of different sources do not share an output directory.
    const sources = b.addWriteFiles();
    const run = b.addRunArtifact(extract);
    run.addDirectoryArg(sources.addCopyDirectory(b.path("src"), "src", .{}));
    const files = run.addOutputDirectoryArg("doc-examples");
    run.addDirectoryArg(sources.addCopyDirectory(b.path("examples"), "examples", .{}));
    // A copy of the library that also holds the examples.
    const documented = b.createModule(.{
        .root_source_file = files.path(b, "stdx.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "bench", .module = bench }},
    });
    documented.addOptions("build_options", settings.options(b));
    documented.addImport("stdx", documented);
    const tests = b.addTest(.{ .root_module = documented });
    // The examples are only compiled. Some of them need a terminal or files.
    test_step.dependOn(&tests.step);

    const name = b.option([]const u8, "example", "An example to run, such as uuid.examples.md.1") orelse
        return;
    const program = b.addExecutable(.{ .name = "doc-example", .root_module = b.createModule(.{
        .root_source_file = files.path(b, b.fmt("{s}.zig", .{name})),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "stdx", .module = module }},
    }) });
    const run_program = b.addRunArtifact(program);
    run_program.stdio = .inherit;
    b.step("doc-example", "Run the example of -Dexample").dependOn(&run_program.step);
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
