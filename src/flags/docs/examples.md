# Examples of stdx.flags

Each block is a complete program. `zig build test` compiles it.

## Read the command line of a server

The tool has one flag before the command, and two commands. With no arguments, the program reads a sample command line.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Args = struct {
    verbose: u8 = 0,
    command: union(enum) {
        serve: struct { port: u16 = 8080, header: []const []const u8 = &.{} },
        version,

        pub const commands = .{
            .serve = stdx.flags.CommandInfo{ .help = "Serve a directory" },
        };
    },

    pub const flags = .{ .verbose = stdx.flags.Flag{ .short = 'v', .count = true } };
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);

    // `parse` ends the process for `--help` and for bad input.
    const args = if (arguments.len > 1)
        stdx.flags.parse(Args, init, .{})
    else
        try stdx.flags.parseSlice(Args, arena, &.{
            "-vv", "serve", "--port=9000", "--header=a: 1", "--header=b: 2",
        }, .{});

    switch (args.command) {
        .serve => |serve| {
            std.debug.print("serve on port {d}, verbose {d}\n", .{ serve.port, args.verbose });
            for (serve.header) |header| std.debug.print("header {s}\n", .{header});
        },
        .version => std.debug.print("1.0.0\n", .{}),
    }
}
```

## Show a message for bad input

`parseSlice` returns an error and writes the message to `output`. `parse` shows the same message and ends the process.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Args = struct { port: u16 = 8080 };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const argv: []const [:0]const u8 = if (arguments.len > 1) arguments[1..] else &.{"--prot=80"};

    var output: std.Io.Writer.Allocating = .init(arena);
    const args = stdx.flags.parseSlice(Args, arena, argv, .{
        .program = "greet",
        .output = &output.writer,
    }) catch |err| switch (err) {
        // The program can show the message in its own place.
        error.Help, error.InvalidArguments => {
            std.debug.print("{s}", .{output.written()});
            return;
        },
        else => return err,
    };

    std.debug.print("port {d}\n", .{args.port});
}
```

## Ask about a wrong name, and write completions

The settings say to ask. The answer comes from stdin. With no arguments, a fixed text gives the answer. The same type gives the completion file for fish.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Args = union(enum) {
    delete: struct {},
    list: struct {},

    pub const commands = .{ .delete = stdx.flags.CommandInfo{ .confirm = true } };
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const sample = arguments.len <= 1;
    const argv: []const [:0]const u8 = if (sample) &.{"delet"} else arguments[1..];

    var answer_buffer: [64]u8 = undefined;
    var stdin = std.Io.File.stdin().readerStreaming(init.io, &answer_buffer);
    var fixed: std.Io.Reader = .fixed("y\n");
    var prompt = std.Io.File.stderr().writerStreaming(init.io, &.{});

    const args = try stdx.flags.parseSlice(Args, arena, argv, .{
        .settings = .{ .closest = .ask },
        .answers = if (sample) &fixed else &stdin.interface,
        .prompt = &prompt.interface,
    });
    std.debug.print("\ncommand: {s}\n", .{@tagName(args)});

    var buffer: [4096]u8 = undefined;
    var file_writer = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &file_writer.interface;
    try stdx.flags.writeFishCompletions(Args, out, .{ .program = "todo" });
    try out.flush();
}
```
