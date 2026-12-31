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
}
