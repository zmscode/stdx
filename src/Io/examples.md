# Examples of stdx.Io

Each block is a complete program. `zig build test` compiles it.

## Make a report with a limit and save it

A program collects a report in memory, saves it in one step and changes it later.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var paths: stdx.Io.Path = .init(init.io, init.environ_map);
    // The files go in a folder of the first argument, or of the temporary folder.
    const base = if (arguments.len > 1) arguments[1] else init.environ_map.get("TMPDIR") orelse "/tmp";
    const root = try paths.join(arena, &.{ base, "stdx-report" });
    const file = try paths.join(arena, &.{ root, "report.csv" });

    // The report can have at most 1 KiB.
    var report: stdx.Io.BoundedWriter = .init(gpa, .kib(1));
    defer report.deinit();
    for ([_][]const u8{ "reading", "writing" }, 1..) |name, number| {
        report.print("{d},{s}\n", .{ number, name }) catch |err| switch (err) {
            error.LimitExceeded => break,
            else => return err,
        };
    }

    try paths.writeFile(file, report.written());
    const count = try paths.replaceInFile(gpa, file, "writing", "closing", .kib(1));

    const text = try paths.readFileAlloc(arena, file, .kib(1));
    std.debug.print("{s}: {d} line changed\n{s}", .{ file, count, text });
}
```

## Send rows in pages

A program sends many rows to another writer, and no row is in two pages.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    // Each page has at most 16 bytes.
    var page: stdx.Io.BoundedWriter = .init(init.gpa, .b(16));
    defer page.deinit();
    for (1..6) |row| try page.printOrFlush(out, "row {d}\n", .{row});
    try page.flushTo(out);

    // A preview for a log ends in "..." when the message is long.
    var preview: stdx.Io.BoundedWriter = .initOptions(init.gpa, .{
        .size_max = .b(10),
        .on_full = .truncate,
    });
    defer preview.deinit();
    try preview.writeAll(if (arguments.len > 1) arguments[1] else "a long message from a client");
    try out.print("log: {s}\n", .{preview.written()});
    try out.flush();
}
```

## Copy the pictures of a folder

A program finds each picture by its file name, and copies it to a second folder.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var paths: stdx.Io.Path = .init(init.io, init.environ_map);

    // Without two arguments, make a small folder to copy from.
    var from_root: []const u8 = undefined;
    var to_root: []const u8 = undefined;
    if (arguments.len > 2) {
        from_root = arguments[1];
        to_root = arguments[2];
    } else {
        const base = init.environ_map.get("TMPDIR") orelse "/tmp";
        from_root = try paths.join(arena, &.{ base, "stdx-pictures", "in" });
        to_root = try paths.join(arena, &.{ base, "stdx-pictures", "out" });
        const cat = try paths.join(arena, &.{ from_root, "cat.PNG" });
        const notes = try paths.join(arena, &.{ from_root, "notes.txt" });
        try paths.writeFile(cat, "\x89PNG\r\n\x1a\n");
        try paths.writeFile(notes, "not a picture");
    }

    var listing = try paths.list(gpa, from_root, .{ .recursive = true });
    defer listing.deinit();
    for (listing.entries) |entry| {
        const kind = stdx.Io.FileType.fromPath(entry.path) orelse continue;
        if (kind.category() != .image) continue;

        const from = try paths.join(arena, &.{ from_root, entry.path });
        const to = try paths.join(arena, &.{ to_root, entry.path });
        if (std.fs.path.dirname(to)) |parent| try paths.createDirPath(parent);
        try paths.copy(gpa, from, to);

        // The first bytes show if the name tells the truth.
        const bytes = try paths.readFileAlloc(gpa, to, .mib(64));
        defer gpa.free(bytes);
        const found = stdx.Io.FileType.fromBytes(bytes);
        std.debug.print("copied {s}, contents agree: {}\n", .{ entry.path, found == kind });
    }
}
```

## Act when a file changes

A program watches a folder, and reads each change.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var paths: stdx.Io.Path = .init(init.io, init.environ_map);
    // The files go in a folder of the first argument, or of the temporary folder.
    const base = if (arguments.len > 1) arguments[1] else init.environ_map.get("TMPDIR") orelse "/tmp";
    const root = try paths.join(arena, &.{ base, "stdx-notes" });
    try paths.createDirPath(root);

    // These can come from the `watch` section of `config.zon`.
    const settings: stdx.Io.Watcher.Settings = .{ .interval_ms = 20 };
    var watcher = try paths.watch(init.gpa, &.{root}, settings.options());
    defer watcher.deinit();

    // Make one change, so that there is something to see.
    const file = try paths.join(arena, &.{ root, "today.txt" });
    try paths.appendFile(file, "one\n");

    // Stop when one second passes with no change.
    while (try watcher.next(.fromSeconds(1))) |change| {
        std.debug.print("{t}: {s}\n", .{ change.kind, change.path });
    }
}
```

## Test a question of your program

`select` needs a terminal, so this program drives a `Picker` with events in its place.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;
    const terminal: std.Io.Terminal = .{ .writer = out, .mode = .no_color };

    var picker: stdx.Io.Picker = .{
        .question = "Compare with",
        .items = &.{ .{ .label = "main" }, .{ .label = "last release" } },
    };
    try picker.write(terminal, .{ .rows = 24, .columns = 80 });

    // Each argument is one key: "up" or "down". The last key is enter.
    const keys = if (arguments.len > 1) arguments[1..] else &[_][:0]const u8{"down"};
    for (keys) |key| {
        const is_up = std.mem.eql(u8, key, "up");
        _ = try picker.take(.{ .key = if (is_up) .up else .down });
    }
    if (try picker.take(.{ .key = .enter })) try picker.finish(terminal, 80);

    try out.print("\nchosen: {s}\n", .{picker.items[picker.list.selected].label});
    try out.flush();
}
```
