# Examples of stdx.json

Each block is a complete test. `zig build test` compiles and runs it.

## Load settings that a person wrote

The file has comments. A wrong value must show its line.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct { port: u16 = 8080, name: []const u8 };

test "load settings that a person wrote" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var diagnostic: stdx.json.Diagnostic = .{};
    const settings = try stdx.json.parse(Settings, arena.allocator(),
        \\{
        \\  "name": "lamp", // A comment and a trailing comma are permitted.
        \\}
    , .{ .diagnostic = &diagnostic });
    try std.testing.expectEqualStrings("lamp", settings.name);
    try std.testing.expectEqual(8080, settings.port);

    // The port on line 2 is too large for a `u16`.
    const wrong = stdx.json.parse(Settings, arena.allocator(),
        \\{ "name": "lamp",
        \\  "port": 70000 }
    , .{ .diagnostic = &diagnostic });
    try std.testing.expectError(error.Overflow, wrong);
    try std.testing.expectEqual(2, diagnostic.line);
}
```

## Read one value on each line

A log has one JSON value on each line. One arena serves all lines.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Event = struct { user: []const u8, ms: u32 };

test "read one value on each line" {
    const log =
        \\{"user":"ada","ms":12}
        \\{"user":"alan","ms":30}
        \\
    ;
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();

    var total: u32 = 0;
    var lines = std.mem.tokenizeScalar(u8, log, '\n');
    while (lines.next()) |line| {
        // The arena keeps its memory, so later lines do not allocate from the system.
        _ = scratch.reset(.retain_capacity);
        // `event` is valid until the next turn. Its strings can point into `log`.
        const event = try stdx.json.parseBorrowed(Event, scratch.allocator(), line, .{});
        total += event.ms;
    }
    try std.testing.expectEqual(42, total);
}
```

## Give a JSON5 file to a tool that reads only JSON

`fromJson5` makes JSON text. `std.json` then reads it.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "turn JSON5 into JSON" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const json = try stdx.json.fromJson5(arena.allocator(), "{ size: 0x10, unit: 'px', }", null);
    const value = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), json, .{});
    try std.testing.expectEqual(16, value.object.get("size").?.integer);
    try std.testing.expectEqualStrings("px", value.object.get("unit").?.string);
}
```
