# Examples of stdx.json

Each block is a complete program. `zig build test` compiles it.

## Load settings that a person wrote

The file has comments. A wrong value must show its line.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct { port: u16 = 8080, name: []const u8 };

const example =
    \\{
    \\  "name": "lamp", // A comment and a trailing comma are permitted.
    \\}
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const text = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(1024 * 1024))
    else
        example;

    var diagnostic: stdx.json.Diagnostic = .{};
    const settings = stdx.json.parse(Settings, arena, text, .{ .diagnostic = &diagnostic }) catch |err| {
        std.debug.print("line {d}: {s}\n", .{ diagnostic.line, @errorName(err) });
        std.process.exit(1);
    };

    std.debug.print("{s} on port {d}\n", .{ settings.name, settings.port });
}
```

## Read one value on each line

A log has one JSON value on each line. One arena serves all lines.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Event = struct { user: []const u8, ms: u32 };

const example =
    \\{"user":"ada","ms":12}
    \\{"user":"alan","ms":30}
    \\
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const log = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(16 * 1024 * 1024))
    else
        example;

    var scratch: std.heap.ArenaAllocator = .init(init.gpa);
    defer scratch.deinit();

    var total: u64 = 0;
    var lines = std.mem.tokenizeScalar(u8, log, '\n');
    while (lines.next()) |line| {
        // The arena keeps its memory, so later lines do not allocate from the system.
        _ = scratch.reset(.retain_capacity);
        // `event` is valid until the next turn. Its strings can point into `log`.
        const event = try stdx.json.parseBorrowed(Event, scratch.allocator(), line, .{});
        total += event.ms;
    }
    std.debug.print("{d} ms in total\n", .{total});
}
```

## Give a JSON5 file to a tool that reads only JSON

`fromJson5` makes JSON text. The program writes it, so pipe it to the tool.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const json5 = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(1024 * 1024))
    else
        "{ size: 0x10, unit: 'px', }";

    const json = try stdx.json.fromJson5(arena, json5, null);

    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;
    try out.print("{s}\n", .{json});
    try out.flush();
}
```
