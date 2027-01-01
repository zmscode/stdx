//! The program that lists the benchmarks of the module `benchmarks`, or runs one
//! of them. It writes to the file that an argument names, because a benchmark can
//! print to standard output.
//!
//! ```text
//! runner list <file>
//! runner run <name> <file> [--size=N] [--samples=N] [--sample-ms=N] [--time-ms=N]
//! ```
//!
//! ```zig
//! // In build.zig, the module "benchmarks" holds the files to run.
//! const runner = b.addExecutable(.{ .name = "runner", .root_module = b.createModule(.{
//!     .root_source_file = bench_dependency.path("src/bench/runner.zig"),
//!     .target = target,
//!     .optimize = .ReleaseFast,
//!     .imports = &.{
//!         .{ .name = "bench", .module = bench_dependency.module("bench") },
//!         .{ .name = "benchmarks", .module = benchmarks },
//!     },
//! }) });
//! ```

const std = @import("std");
const Io = std.Io;
const bench = @import("bench");

const log = std.log.scoped(.runner);

const found = bench.cases(@import("benchmarks"));

const usage =
    \\Usage: runner list <file>
    \\       runner run <name> <file> [--size=N] [--samples=N] [--sample-ms=N] [--time-ms=N]
    \\
;

/// What the arguments ask for.
const Command = struct {
    /// The benchmark to run, or null for the list.
    name: ?[]const u8,
    /// The file to write.
    path: []const u8,
    size: ?usize = null,
    options: bench.Options = .{},
};

const UsageError = error{
    /// The arguments do not match the usage text, or a number is not correct.
    Usage,
};

/// Runs the command of the arguments.
///
/// ```text
/// runner run hash.benchHash samples.zon --size=1000
/// ```
///
/// Errors:
/// - `error.Usage`: wrong arguments, an unknown name, or no size for a file that
///   has `sizes`.
/// - The errors of `bench.run` and of the file.
pub fn main(
    /// The arguments and the system interface.
    init: std.process.Init,
) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const command = parse(args) catch |err| {
        log.err("{s}", .{usage});

        return err;
    };
    const name = command.name orelse {
        return writeFile(init.io, command.path, .list);
    };
    const case = for (found) |case| {
        if (std.mem.eql(u8, case.name, name)) break case;
    } else {
        log.err("no benchmark has the name '{s}'", .{name});

        return error.Usage;
    };
    if (command.size == null and case.sizes.len != 0) {
        log.err("'{s}' has sizes, so give --size", .{name});

        return error.Usage;
    }

    var options = command.options;
    options.size = command.size orelse 0;
    var result = try bench.run(init.gpa, init.io, case.function, options);
    defer result.deinit(init.gpa);
    try writeFile(init.io, command.path, .{ .result = .{ case.name, options.size, result } });
}

const Content = union(enum) {
    list,
    result: struct { []const u8, usize, bench.Result },
};

fn writeFile(io: Io, path: []const u8, content: Content) !void {
    const file = try Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io, &buffer);
    switch (content) {
        .list => try bench.writeCases(&writer.interface, found),
        .result => |result| try bench.writeResult(&writer.interface, result[0], result[1], result[2]),
    }
    try writer.interface.flush();
}

fn parse(args: []const [:0]const u8) UsageError!Command {
    if (args.len == 3 and std.mem.eql(u8, args[1], "list")) return .{ .name = null, .path = args[2] };
    if (args.len < 4 or !std.mem.eql(u8, args[1], "run")) return error.Usage;

    var command: Command = .{ .name = args[2], .path = args[3] };
    for (args[4..]) |arg| {
        const equals = std.mem.findScalar(u8, arg, '=') orelse return error.Usage;
        const flag = arg[0..equals];
        const number = std.fmt.parseInt(u32, arg[equals + 1 ..], 10) catch return error.Usage;
        if (std.mem.eql(u8, flag, "--size")) {
            command.size = number;
        } else if (std.mem.eql(u8, flag, "--samples") and number > 0) {
            command.options.sample_count = number;
        } else try parseTime(&command.options, flag, number);
    }

    return command;
}

fn parseTime(options: *bench.Options, flag: []const u8, milliseconds: u32) UsageError!void {
    if (std.mem.eql(u8, flag, "--sample-ms")) {
        options.sample_time_min = .fromMilliseconds(milliseconds);
    } else if (std.mem.eql(u8, flag, "--time-ms")) {
        options.time_max = .fromMilliseconds(milliseconds);
    } else return error.Usage;
}
