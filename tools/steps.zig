//! The `lint`, `mutate`, `docs`, `unrun-tests`, `fmt-check` and `check` steps for
//! the `build.zig` of a project that depends on `stdx`. The tool files stay in the `stdx` package. The
//! steps run in the directory of your project.
//!
//! ```
//! const tools = @import("stdx").tools;
//! const stdx = b.dependency("stdx", .{});
//! const paths: []const []const u8 = &@import("build.zig.zon").paths;
//!
//! const lint = tools.addLint(b, stdx, .{ .paths = paths });
//! _ = tools.addMutate(b, stdx, .{ .paths = paths, .root = "src/root.zig" });
//! _ = tools.addDocs(b, stdx, .{ .name = "app", .module = module });
//! // Last, after each `test_step.dependOn`.
//! const unrun = tools.addUnrunTests(b, stdx, .{ .test_step = test_step, .paths = paths });
//! const format = tools.addFmtCheck(b, .{ .paths = paths });
//! _ = tools.addCheck(b, &.{ format, lint, unrun, test_step });
//! ```

const std = @import("std");
const LazyPath = std.Build.LazyPath;

pub const LintOptions = struct {
    /// The `.paths` of your `build.zig.zon`. Files that are not `.zig` are skipped.
    paths: []const []const u8,
    /// Your rules. An `include` list in this file replaces `paths`. When null, the
    /// step reads `lint.zon` in your project, or has the default rules if there
    /// is none. `zig build lint -- --init` makes that file.
    config: ?LazyPath = null,
};

/// Adds the `lint` step.
pub fn addLint(b: *std.Build, stdx: *std.Build.Dependency, options: LintOptions) *std.Build.Step {
    const module = b.createModule(.{
        .root_source_file = stdx.path("tools/lint/lint.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    // The linter reads `.zon` files with `stdx`.
    module.addImport("stdx", hostStdx(b, stdx));

    const run = b.addRunArtifact(b.addExecutable(.{ .name = "lint", .root_module = module }));
    if (options.config) |config| run.addFileArg(config) else run.addArg("-");
    for (options.paths) |path| run.addArgs(&.{ "--default", path });
    run.addPassthruArgs();
    run.setCwd(b.path("."));
    // The files it reads are not inputs that the build system tracks.
    run.has_side_effects = true;

    const step = b.step("lint", "Check the source");
    step.dependOn(&run.step);

    return step;
}

pub const Module = struct { name: []const u8, path: LazyPath };

pub const MutateOptions = struct {
    /// The `.paths` of your `build.zig.zon`. The tool mutates the `.zig` files.
    paths: []const []const u8,
    /// The root file of your tests, relative to your project.
    root: []const u8,
    /// Each module that `root` imports. Such a module cannot import another.
    modules: []const Module = &.{},
    /// Your settings. When null, the step reads `mutate.zon` in your project, if
    /// there is one. `zig build mutate -- --init` makes that file.
    config: ?LazyPath = null,
};

/// Adds the `mutate` step.
pub fn addMutate(b: *std.Build, stdx: *std.Build.Dependency, options: MutateOptions) *std.Build.Step {
    const module = b.createModule(.{
        .root_source_file = stdx.path("tools/mutate/mutate.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });

    const run = b.addRunArtifact(b.addExecutable(.{ .name = "mutate", .root_module = module }));
    run.addArgs(&.{ "--zig", b.graph.zig_exe });
    for (options.modules) |imported| {
        run.addArg("--module");
        run.addPrefixedFileArg(b.fmt("{s}=", .{imported.name}), imported.path);
    }
    if (options.config) |config| {
        run.addArg("--config");
        run.addFileArg(config);
    }
    for (options.paths) |path| run.addArgs(&.{ "--package-path", path });
    run.addArg(options.root);
    run.addPassthruArgs();
    run.setCwd(b.path("."));
    run.has_side_effects = true;

    const step = b.step("mutate", "Run mutation tests");
    step.dependOn(&run.step);

    return step;
}

pub const DocsOptions = struct {
    /// The name of the module on the pages, such as the name of your project.
    name: []const u8,
    /// The module that the pages describe.
    module: *std.Build.Module,
};

/// Adds the `docs` step, which makes the API pages, serves them on this computer
/// and opens them.
pub fn addDocs(b: *std.Build, stdx: *std.Build.Dependency, options: DocsOptions) *std.Build.Step {
    const object = b.addObject(.{ .name = options.name, .root_module = options.module });

    const module = b.createModule(.{
        .root_source_file = stdx.path("tools/docs/docs.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    module.addImport("stdx", hostStdx(b, stdx));

    const run = b.addRunArtifact(b.addExecutable(.{ .name = "docs", .root_module = module }));
    run.addPrefixedDirectoryArg("--dir=", object.getEmittedDocs());
    if (options.module.root_source_file) |root| {
        run.addPrefixedDirectoryArg("--source=", root.dirname());
    }
    run.addPassthruArgs();
    // The server runs until Ctrl-C, so its output cannot wait for the end.
    run.stdio = .inherit;

    const step = b.step("docs", "Build the API pages, serve them and open them");
    step.dependOn(&run.step);

    return step;
}

pub const UnrunTestsOptions = struct {
    /// Your `test` step. The tool checks each test program that it runs, also
    /// through a step that it depends on. Call `addUnrunTests` after the last
    /// `dependOn` of this step.
    test_step: *std.Build.Step,
    /// The `.paths` of your `build.zig.zon`. The tool checks the `.zig` files.
    paths: []const []const u8,
};

/// Adds the `unrun-tests` step, which fails when a `test` block never runs.
pub fn addUnrunTests(
    b: *std.Build,
    stdx: *std.Build.Dependency,
    options: UnrunTestsOptions,
) *std.Build.Step {
    return addUnrunTestsFrom(b, stdx.builder, options);
}

/// The same as `addUnrunTests`, where `owner` builds the package with the tool
/// files. The `build.zig` of `stdx` uses it, because `stdx` is not a dependency
/// of itself.
pub fn addUnrunTestsFrom(
    b: *std.Build,
    owner: *std.Build,
    options: UnrunTestsOptions,
) *std.Build.Step {
    const module = b.createModule(.{
        .root_source_file = owner.path("tools/unrun_tests/unrun_tests.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    const run = b.addRunArtifact(b.addExecutable(.{ .name = "unrun_tests", .root_module = module }));

    for (testModules(b, options.test_step)) |tested| {
        const root = tested.root_source_file orelse continue;
        // The same module, with a runner that only writes the names of its tests.
        const names = b.addRunArtifact(b.addTest(.{
            .root_module = tested,
            .test_runner = .{ .path = owner.path("tools/unrun_tests/runner.zig"), .mode = .simple },
        }));
        run.addArg("--program");
        run.addFileArg(root);
        run.addFileArg(names.captureStdOut(.{}));
    }
    for (options.paths) |path| run.addArgs(&.{ "--path", path });
    run.setCwd(b.path("."));
    // The files it reads are not inputs that the build system tracks.
    run.has_side_effects = true;

    const step = b.step("unrun-tests", "Fail when a test never runs");
    step.dependOn(&run.step);

    return step;
}

/// The root modules of the test programs that `first` runs, itself or through a
/// step that it depends on.
fn testModules(b: *std.Build, first: *std.Build.Step) []const *std.Build.Module {
    const arena = b.graph.arena;
    var steps: std.ArrayList(*std.Build.Step) = .empty;
    var modules: std.ArrayList(*std.Build.Module) = .empty;
    steps.append(arena, first) catch @panic("OOM");

    var index: usize = 0;
    while (index < steps.items.len) : (index += 1) {
        const step = steps.items[index];
        for (step.dependencies.items) |dependency| {
            if (std.mem.findScalar(*std.Build.Step, steps.items, dependency) != null) continue;
            steps.append(arena, dependency) catch @panic("OOM");
        }

        const run = step.cast(std.Build.Step.Run) orelse continue;
        const program = run.producer orelse continue;
        if (program.kind != .@"test") continue;
        if (std.mem.findScalar(*std.Build.Module, modules.items, program.root_module) != null) continue;
        modules.append(arena, program.root_module) catch @panic("OOM");
    }

    return modules.items;
}

pub const FmtCheckOptions = struct {
    /// The `.paths` of your `build.zig.zon`. The step checks the directories and
    /// the `.zig` and `.zon` files. It skips the other files.
    paths: []const []const u8,
};

/// Adds the `fmt-check` step, which fails when a file does not have the format of
/// `zig fmt`. It changes no file.
pub fn addFmtCheck(b: *std.Build, options: FmtCheckOptions) *std.Build.Step {
    var paths: std.ArrayList(LazyPath) = .empty;
    for (options.paths) |entry| {
        const path = if (entry.len == 0) "." else entry;
        if (isZigSource(b, path)) paths.append(b.graph.arena, b.path(path)) catch @panic("OOM");
    }
    const format = b.addFmt(.{ .paths = paths.items, .check = true });

    const step = b.step("fmt-check", "Check the format of the source");
    step.dependOn(&format.step);

    return step;
}

/// True for a directory, and for a `.zig` or `.zon` file. `zig fmt` reads each file
/// that you name as Zig, so a file such as `README.md` would fail.
fn isZigSource(b: *std.Build, path: []const u8) bool {
    if (std.mem.endsWith(u8, path, ".zig") or std.mem.endsWith(u8, path, ".zon")) return true;
    const stat = b.root.statFile(b.graph.io, path) catch return false;

    return stat.kind == .directory;
}

/// Adds the `check` step, which runs each of `steps`. The Zig language server runs
/// a step with this name, and all that it depends on, when you save a file.
pub fn addCheck(b: *std.Build, steps: []const *std.Build.Step) *std.Build.Step {
    const check = b.step("check", "Run each check before a commit");
    for (steps) |step| check.dependOn(step);

    return check;
}

/// The `stdx` module for a tool, with its build options.
fn hostStdx(b: *std.Build, stdx: *std.Build.Dependency) *std.Build.Module {
    const build_options = b.addOptions();
    build_options.addOption(enum { none, txt, zon }, "log_export", .none);
    build_options.addOption(bool, "snapshot_update", false);
    const module = b.createModule(.{
        .root_source_file = stdx.path("src/stdx.zig"),
        .target = b.graph.host,
    });
    module.addOptions("build_options", build_options);

    return module;
}
