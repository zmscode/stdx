# Examples of stdx.zon

Each block is a complete program. `zig build test` compiles it.

## Make a config, change it and load it

A tool makes a default file one time. Later it changes one setting. The comments
of the person stay. Give a directory for the file.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Config = struct { lines_max: u32 = 60, include: []const []const u8 = &.{} };

const template =
    \\.{
    \\    // The longest function, in lines.
    \\    .lines_max = 60,
    \\    .include = .{"src"},
    \\}
    \\
;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const path = if (arguments.len > 1) arguments[1] else ".";
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);

    // A later run does not replace the file of the person.
    stdx.zon.writeTemplate(io, dir, "tool.zon", template) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };

    var document: stdx.zon.Document = try .open(gpa, io, dir, "tool.zon");
    defer document.deinit();
    try document.set("lines_max", 80);
    try document.append("include", "bench");
    try document.save(io, dir, "tool.zon");

    const parsed = try stdx.zon.read(Config, gpa, io, dir, "tool.zon", .{});
    defer parsed.deinit(); // frees everything that the value points into
    std.debug.print("{s}lines_max is {d}\n", .{ document.bytes(), parsed.value.lines_max });
}
```

## Keep a record that grows

Each run adds an event to one file, then reads them all.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Event = struct { id: u64, what: []const u8 };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const what = if (arguments.len > 1) arguments[1] else "started";
    const dir: std.Io.Dir = .cwd();

    {
        var list: stdx.zon.ListFile = try .open(io, dir, "events.zon");
        defer list.close(io);
        const now = std.Io.Timestamp.now(io, .real);
        try list.append(io, Event{ .id = @intCast(now.toMilliseconds()), .what = what });
    }

    const parsed = try stdx.zon.read([]const Event, gpa, io, dir, "events.zon", .{});
    defer parsed.deinit();
    for (parsed.value) |event| std.debug.print("{d} {s}\n", .{ event.id, event.what });
}
```

## Save a state and load it if it is there

The first run has no file. `readIfExists` then returns null.

```zig
const std = @import("std");
const stdx = @import("stdx");

const State = struct { runs: u32 };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const dir: std.Io.Dir = .cwd();

    var runs: u32 = 1;
    if (try stdx.zon.readIfExists(State, gpa, io, dir, "state.zon", .{})) |last| {
        defer last.deinit();
        runs = last.value.runs + 1;
    }

    // A reader sees the old file or the new file, never a half of it.
    try stdx.zon.write(gpa, io, dir, "state.zon", State{ .runs = runs });
    std.debug.print("run {d}\n", .{runs});
}
```
