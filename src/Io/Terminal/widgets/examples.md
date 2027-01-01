# Examples of the stdx.Io.Terminal widgets

Each block is a complete program. `zig build test` compiles it.

## Print a build report

The draw functions write at the cursor, so the report also works in a pipe.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;

pub fn main(init: std.process.Init) !void {
    var buffer: [1024]u8 = undefined;
    const file: std.Io.File = .stdout();
    var out = file.writerStreaming(init.io, &buffer);
    const terminal: std.Io.Terminal = .{
        .writer = &out.interface,
        .mode = try Terminal.detectMode(init.io, file),
    };

    try draw.writeRule(terminal, 40, .{ .title = "Build" });
    try draw.writeProgressBar(terminal, 0.5, .{ .width = 30, .percent = true });
    try terminal.writer.writeByte('\n');
    try draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
    try out.interface.flush();
}
```

## Filter a list of files

The user types, and the list shows the matches. A `TextField` edits the query and a `Filter` finds the items.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

const files = [_][]const u8{ "build.zig", "README.md", "src/main.zig" };

/// Prints the text of a frame to standard output.
fn show(io: std.Io, screen: *const Terminal.Screen) !void {
    var buffer: [512]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    try screen.writeText(&out.interface);
    try out.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const typed = if (arguments.len > 1) arguments[1] else "main";

    var screen: Terminal.Screen = try .init(init.gpa, .{ .rows = 6, .columns = 30 });
    defer screen.deinit(init.gpa);

    var buffer: [64]u8 = undefined;
    var field: Terminal.TextField = .init(&buffer);
    var matches: [files.len]u32 = undefined;
    var filter: Terminal.Filter = .{ .matches = &matches };

    // Each byte is one key that the user types.
    for (typed) |byte| _ = field.handle(.char(byte));
    filter.update(&files, field.text());

    const query, const body = screen.area().splitRows(.{ .{ .fixed = 1 }, .fill });
    field.draw(query, .{ .placeholder = "file" });
    filter.draw(body, &files, field.text(), .{});
    try show(init.io, &screen);

    if (filter.selectedItem()) |item| std.debug.print("open {s}\n", .{files[item]});
}
```

## Ask for settings with a form

A `Form` moves the focus, runs the checks and gives the result.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

/// Prints the text of a frame to standard output.
fn show(io: std.Io, screen: *const Terminal.Screen) !void {
    var buffer: [512]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    try screen.writeText(&out.interface);
    try out.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());

    var screen: Terminal.Screen = try .init(init.gpa, .{ .rows = 8, .columns = 50 });
    defer screen.deinit(init.gpa);

    var buffer: [64]u8 = undefined;
    var name: Terminal.TextField = .init(&buffer);
    name.insert(if (arguments.len > 1) arguments[1] else "release");
    var wrap: Terminal.Toggle = .{};
    var fields = [_]Terminal.Form.Field{
        .{ .label = "Name", .control = .{ .text = .{ .field = &name } }, .check = .required },
        .{ .label = "Wrap lines", .control = .{ .toggle = &wrap } },
    };
    var form: Terminal.Form = .{ .fields = &fields };

    form.draw(screen.area(), .{});
    try show(init.io, &screen);

    for (fields) |field| {
        if (field.problem()) |problem| std.debug.print("{s}: {s}\n", .{ field.label, problem });
    }
}
```

## Show the output of a command

An `Emulator` reads the bytes of a program. A `TerminalView` draws it in a region. No code reaches the real terminal.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

/// Prints the text of a frame to standard output.
fn show(io: std.Io, screen: *const Terminal.Screen) !void {
    var buffer: [512]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    try screen.writeText(&out.interface);
    try out.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    // A file with saved output of a command, or a sample.
    const output = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], init.arena.allocator(), .limited(1 << 20))
    else
        "\x1b[32mpassed\x1b[0m\n";

    var emulator: Terminal.Emulator = try .init(init.gpa, .{ .rows = 4, .columns = 20 }, .{ .input = .piped });
    defer emulator.deinit();
    var screen: Terminal.Screen = try .init(init.gpa, .{ .rows = 4, .columns = 20 });
    defer screen.deinit(init.gpa);

    emulator.feed(output);
    var view: Terminal.TerminalView = .{};
    view.draw(screen.area(), &emulator, .{ .focused = false });
    try show(init.io, &screen);
}
```

## Watch a job with a log and a message

`Progress` holds the jobs, `LogView` the lines and `Toasts` the short messages.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

/// Prints the text of a frame to standard output.
fn show(io: std.Io, screen: *const Terminal.Screen) !void {
    var buffer: [512]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    try screen.writeText(&out.interface);
    try out.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    var screen: Terminal.Screen = try .init(init.gpa, .{ .rows = 10, .columns = 60 });
    defer screen.deinit(init.gpa);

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
    try show(init.io, &screen);
}
```
