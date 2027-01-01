# Examples of stdx.Io

Each block is a complete test. `zig build test` compiles and runs it.

## Make a report with a limit and save it

A program collects a report in memory, saves it in one step and changes it later.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "make a report with a limit and save it" {
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var environ: std.process.Environ.Map = .init(gpa);
    defer environ.deinit();
    var paths: stdx.Io.Path = .init(std.testing.io, &environ);
    // Work in a temporary folder, and not in the current one.
    paths.dir = tmp.dir;

    // The report can have at most 1 KiB.
    var report: stdx.Io.BoundedWriter = .init(gpa, .kib(1));
    defer report.deinit();
    for ([_][]const u8{ "reading", "writing" }, 1..) |name, number| {
        try report.print("{d},{s}\n", .{ number, name });
    }
    try std.testing.expectError(error.LimitExceeded, report.writeAll(&@as([2048]u8, @splat('a'))));

    try paths.writeFile("out/report.csv", report.written());
    const count = try paths.replaceInFile(gpa, "out/report.csv", "writing", "closing", .kib(1));
    try std.testing.expectEqual(1, count);

    const text = try paths.readFileAlloc(gpa, "out/report.csv", .kib(1));
    defer gpa.free(text);
    try std.testing.expectEqualStrings("1,reading\n2,closing\n", text);
}
```

## Send rows in pages

A program sends many rows to another writer, and no row is in two pages.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "send rows in pages" {
    const gpa = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();

    var page: stdx.Io.BoundedWriter = .init(gpa, .b(16));
    defer page.deinit();
    for (1..6) |row| try page.printOrFlush(&output.writer, "row {d}\n", .{row});
    try page.flushTo(&output.writer);
    try std.testing.expectEqualStrings("row 1\nrow 2\nrow 3\nrow 4\nrow 5\n", output.written());

    // A preview for a log ends in "..." when the message is long.
    var preview: stdx.Io.BoundedWriter = .initOptions(gpa, .{ .size_max = .b(10), .on_full = .truncate });
    defer preview.deinit();
    try preview.writeAll("a long message from a client");
    try std.testing.expectEqualStrings("a long ...", preview.written());
}
```

## Copy the pictures of a folder

A program finds each picture by its file name, and copies it to a second folder.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "copy the pictures of a folder" {
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var environ: std.process.Environ.Map = .init(gpa);
    defer environ.deinit();
    var paths: stdx.Io.Path = .init(std.testing.io, &environ);
    paths.dir = tmp.dir;

    try paths.writeFile("in/cat.PNG", "\x89PNG\r\n\x1a\n");
    try paths.writeFile("in/notes.txt", "not a picture");

    var listing = try paths.list(gpa, "in", .{ .recursive = true });
    defer listing.deinit();
    for (listing.entries) |entry| {
        const kind = stdx.Io.FileType.fromPath(entry.path) orelse continue;
        if (kind.category() != .image) continue;

        const from = try paths.join(gpa, &.{ "in", entry.path });
        defer gpa.free(from);
        const to = try paths.join(gpa, &.{ "pictures", entry.path });
        defer gpa.free(to);
        try paths.createDirPath("pictures");
        try paths.copy(gpa, from, to);
    }

    try std.testing.expect(try paths.exists("pictures/cat.PNG"));
    try std.testing.expect(!try paths.exists("pictures/notes.txt"));

    // The first bytes agree with the name.
    const head = try paths.readFileAlloc(gpa, "pictures/cat.PNG", .kib(1));
    defer gpa.free(head);
    try std.testing.expectEqual(.png, stdx.Io.FileType.fromBytes(head).?);

    try paths.deleteTree(gpa, "in");
    try std.testing.expect(!try paths.exists("in"));
}
```

## Act when a file changes

A program watches a folder, and reads each change.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "act when a file changes" {
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var environ: std.process.Environ.Map = .init(gpa);
    defer environ.deinit();
    var paths: stdx.Io.Path = .init(std.testing.io, &environ);
    paths.dir = tmp.dir;
    try paths.createDirPath("notes");

    // These can come from the `watch` section of `config.zon`.
    const settings: stdx.Io.Watcher.Settings = .{ .interval_ms = 20 };
    var watcher = try paths.watch(gpa, &.{"notes"}, settings.options());
    defer watcher.deinit();

    // A limit of 0 looks one time, and does not wait.
    const now: std.Io.Duration = .fromMilliseconds(0);
    try std.testing.expectEqual(null, try watcher.next(now));

    try paths.writeFile("notes/today.txt", "one");
    try std.testing.expectEqual(.created, (try watcher.next(now)).?.kind);

    try paths.appendFile("notes/today.txt", " two");
    try std.testing.expectEqual(.modified, (try watcher.next(now)).?.kind);

    try paths.deleteFile("notes/today.txt");
    const change = (try watcher.next(now)).?;
    try std.testing.expectEqual(.removed, change.kind);
    try std.testing.expect(std.mem.endsWith(u8, change.path, "today.txt"));
}
```

## Test a question of your program

`select` needs a terminal, so a test drives a `Picker` with events in its place.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "test a question of your program" {
    const gpa = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .escape_codes };

    var picker: stdx.Io.Picker = .{
        .question = "Compare with",
        .items = &.{ .{ .label = "main" }, .{ .label = "last release" } },
    };
    try picker.write(terminal, .{ .rows = 24, .columns = 80 });
    try std.testing.expect(!try picker.take(.{ .key = .down }));
    try std.testing.expect(try picker.take(.{ .key = .enter }));
    try picker.finish(terminal, 80);

    try std.testing.expectEqual(1, picker.list.selected);
    try std.testing.expect(std.mem.find(u8, output.written(), "last release") != null);
}
```
