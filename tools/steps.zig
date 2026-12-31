//! The `lint`, `mutate` and `docs` steps for the `build.zig` of a project that
//! depends on `stdx`. The tool files stay in the `stdx` package. The steps run in
//! the directory of your project.
//!
//! ```
//! const tools = @import("stdx").tools;
//! const stdx = b.dependency("stdx", .{});
//! const paths: []const []const u8 = &@import("build.zig.zon").paths;
//!
//! _ = tools.addLint(b, stdx, .{ .paths = paths });
//! _ = tools.addMutate(b, stdx, .{ .paths = paths, .root = "src/root.zig" });
//! _ = tools.addDocs(b, stdx, .{ .name = "app", .module = module });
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
