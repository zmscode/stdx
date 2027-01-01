# Examples of stdx.zon

Each block is a complete test. `zig build test` compiles and runs it.

## Make a config, change it and load it

A tool makes a default file one time. Later it changes one setting. The comments
of the person stay.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Config = struct { lines_max: u32 = 60, include: []const []const u8 = &.{} };

test "make a config, change it and load it" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const template =
        \\.{
        \\    // The longest function, in lines.
        \\    .lines_max = 60,
        \\    .include = .{"src"},
        \\}
        \\
    ;
    try stdx.zon.writeTemplate(io, tmp.dir, "tool.zon", template);
    // A second run does not replace the file of the person.
    try std.testing.expectError(
        error.PathAlreadyExists,
        stdx.zon.writeTemplate(io, tmp.dir, "tool.zon", template),
    );

    var document: stdx.zon.Document = try .open(gpa, io, tmp.dir, "tool.zon");
    defer document.deinit();
    try document.set("lines_max", 80);
    try document.append("include", "bench");
    try document.save(io, tmp.dir, "tool.zon");
    try std.testing.expect(std.mem.find(u8, document.bytes(), "// The longest") != null);

    const parsed = try stdx.zon.read(Config, gpa, io, tmp.dir, "tool.zon", .{});
    defer parsed.deinit(); // frees everything that the value points into
    try std.testing.expectEqual(80, parsed.value.lines_max);
    try std.testing.expectEqualStrings("bench", parsed.value.include[1]);
}
```

## Keep a record that grows

Each run adds events to one file. A later run reads them all.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Event = struct { id: u32, what: []const u8 };

test "keep a record that grows" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    // Two runs of a program. The second one adds to the same file.
    for ([_]Event{ .{ .id = 1, .what = "started" }, .{ .id = 2, .what = "stopped" } }) |event| {
        var list: stdx.zon.ListFile = try .open(io, tmp.dir, "events.zon");
        defer list.close(io);
        try list.append(io, event);
    }

    const parsed = try stdx.zon.read([]const Event, gpa, io, tmp.dir, "events.zon", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(2, parsed.value.len);
    try std.testing.expectEqualStrings("stopped", parsed.value[1].what);
}
```

## Save a state and load it if it is there

The first run has no file. `readIfExists` then returns null.

```zig
const std = @import("std");
const stdx = @import("stdx");

const State = struct { runs: u32 };

test "save a state and load it" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const first = try stdx.zon.readIfExists(State, gpa, io, tmp.dir, "state.zon", .{});
    try std.testing.expect(first == null);

    // A reader sees the old file or the new file, never a half of it.
    try stdx.zon.write(gpa, io, tmp.dir, "state.zon", State{ .runs = 1 });

    const second = (try stdx.zon.readIfExists(State, gpa, io, tmp.dir, "state.zon", .{})).?;
    defer second.deinit();
    try std.testing.expectEqual(1, second.value.runs);
}
```
