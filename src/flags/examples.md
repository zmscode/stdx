# Examples of stdx.flags

Each block is a complete test. `zig build test` compiles and runs it.

## Read the command line of a server

The tool has one flag before the command, and two commands. A test gives the arguments itself. A program calls `stdx.flags.parse(Args, init, .{})`.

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

test "read the command line of a server" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const args = try stdx.flags.parseSlice(Args, arena.allocator(), &.{
        "-vv", "serve", "--port=9000", "--header=a: 1", "--header=b: 2",
    }, .{});

    try std.testing.expectEqual(2, args.verbose);
    try std.testing.expectEqual(9000, args.command.serve.port);
    try std.testing.expectEqual(2, args.command.serve.header.len);
}
```

## Show a message for bad input

`parseSlice` returns an error and writes the message to `output`. `parse` shows the same message and ends the process.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Args = struct { port: u16 = 8080 };

test "show a message for bad input" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const result = stdx.flags.parseSlice(Args, arena.allocator(), &.{"--prot=80"}, .{
        .program = "greet",
        .output = &output.writer,
    });

    try std.testing.expectError(error.InvalidArguments, result);
    try std.testing.expectEqualStrings(
        \\error: unknown flag '--prot'
        \\hint: did you mean '--port'?
        \\Use 'greet --help' for more.
        \\
    , output.written());
}
```

## Ask about a wrong name, and write completions

The settings say to ask. The answer comes from a reader, here a fixed text. The same type gives the completion file for fish.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Args = union(enum) {
    delete: struct {},
    list: struct {},

    pub const commands = .{ .delete = stdx.flags.CommandInfo{ .confirm = true } };
};

test "ask about a wrong name, and write completions" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var answers: std.Io.Reader = .fixed("y\n");
    var prompt: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer prompt.deinit();

    const args = try stdx.flags.parseSlice(Args, arena.allocator(), &.{"delet"}, .{
        .settings = .{ .closest = .ask },
        .answers = &answers,
        .prompt = &prompt.writer,
    });
    try std.testing.expect(args == .delete);

    var script: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer script.deinit();
    try stdx.flags.writeFishCompletions(Args, &script.writer, .{ .program = "todo" });
    try std.testing.expect(std.mem.indexOf(u8, script.written(), "delete") != null);
}
```
