# Examples of the stdx.Io.Terminal widgets

Each block is a complete test. `zig build test` compiles and runs it.

## Print a build report

The draw functions write at the cursor, so the report also works in a pipe.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;

fn report(terminal: std.Io.Terminal) !void {
    try draw.writeRule(terminal, 40, .{ .title = "Build" });
    try draw.writeProgressBar(terminal, 0.5, .{ .width = 30, .percent = true });
    try terminal.writer.writeByte('\n');
    try draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
}

test "report" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();

    try report(.{ .writer = &out.writer, .mode = .no_color });
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "3 tests passed") != null);
}
```

## Filter a list of files

The user types, and the list shows the matches. A `TextField` edits the query and a `Filter` finds the items.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

const files = [_][]const u8{ "build.zig", "README.md", "src/main.zig" };

test "filter the files" {
    const gpa = std.testing.allocator;
    var screen: Terminal.Screen = try .init(gpa, .{ .rows = 6, .columns = 30 });
    defer screen.deinit(gpa);

    var buffer: [64]u8 = undefined;
    var field: Terminal.TextField = .init(&buffer);
    var matches: [files.len]u32 = undefined;
    var filter: Terminal.Filter = .{ .matches = &matches };

    // The user types "main".
    for ("main") |byte| _ = field.handle(.char(byte));
    filter.update(&files, field.text());

    const query, const body = screen.area().splitRows(.{ .{ .fixed = 1 }, .fill });
    field.draw(query, .{ .placeholder = "file" });
    filter.draw(body, &files, field.text(), .{});

    try std.testing.expectEqual(2, filter.selectedItem().?);
}
```

## Ask for settings with a form

A `Form` moves the focus, runs the checks and gives the result.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

test "submit with an empty name" {
    const gpa = std.testing.allocator;
    var screen: Terminal.Screen = try .init(gpa, .{ .rows = 8, .columns = 50 });
    defer screen.deinit(gpa);

    var buffer: [64]u8 = undefined;
    var name: Terminal.TextField = .init(&buffer);
    var wrap: Terminal.Toggle = .{};
    var fields = [_]Terminal.Form.Field{
        .{ .label = "Name", .control = .{ .text = .{ .field = &name } }, .check = .required },
        .{ .label = "Wrap lines", .control = .{ .toggle = &wrap } },
    };
    var form: Terminal.Form = .{ .fields = &fields };

    form.draw(screen.area(), .{});
    name.insert("release");
    try std.testing.expectEqualStrings("release", name.text());
    try std.testing.expectEqual(null, fields[0].problem());
}
```

## Show the output of a command

An `Emulator` reads the bytes of a program. A `TerminalView` draws it in a region. No code reaches the real terminal.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

test "coloured output" {
    const gpa = std.testing.allocator;
    var emulator: Terminal.Emulator = try .init(gpa, .{ .rows = 4, .columns = 20 }, .{ .input = .piped });
    defer emulator.deinit();
    var screen: Terminal.Screen = try .init(gpa, .{ .rows = 4, .columns = 20 });
    defer screen.deinit(gpa);

    emulator.feed("\x1b[32mpassed\x1b[0m\n");
    var view: Terminal.TerminalView = .{};
    view.draw(screen.area(), &emulator, .{ .focused = false });

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try screen.writeText(&out.writer);
    try std.testing.expect(std.mem.startsWith(u8, out.written(), "passed\n"));
}
```

## Watch a job with a log and a message

`Progress` holds the jobs, `LogView` the lines and `Toasts` the short messages.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

test "one frame of a dashboard" {
    const gpa = std.testing.allocator;
    var screen: Terminal.Screen = try .init(gpa, .{ .rows = 10, .columns = 60 });
    defer screen.deinit(gpa);

    var nodes: [8]Terminal.Progress.Node = undefined;
    var progress: Terminal.Progress = .{ .nodes = &nodes };
    const compile = progress.add("compile", .{ .total = 2, .unit = "files" });
    var lines: [16]Terminal.LogView.Line = undefined;
    var log: Terminal.LogView = .{ .lines = &lines };
    var slots: [2]Terminal.Toasts.Slot = undefined;
    var toasts: Terminal.Toasts = .{ .slots = &slots };

    compile.advance(2);
    compile.setState(.done);
    log.push(.info, "12:04:31", "compiled 2 files");
    _ = toasts.push(0, .success, "Build passed", .{});

    const top, const bottom = screen.area().splitRows(.{ .{ .fixed = 3 }, .fill });
    _ = progress.draw(top, 0, .{});
    log.draw(bottom, .{});
    toasts.draw(screen.area(), 0, .{});

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try screen.writeText(&out.writer);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "Build passed") != null);
}
```
