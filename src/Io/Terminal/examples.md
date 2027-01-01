# Examples of stdx.Io.Terminal

Each block is a complete test. `zig build test` compiles and runs it.

## Report a failure with colour and a link

A tool prints one line. A pipe gets the same words with no codes.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

fn report(terminal: std.Io.Terminal) !void {
    try Terminal.writeStyled(terminal, .{ .foreground = .{ .basic = .red }, .bold = true }, "failed: ");
    try Terminal.writeHyperlink(terminal, "https://ci.example/run/7", "run 7");
    try terminal.writer.writeByte('\n');
}

test "report in a pipe" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();

    try report(.{ .writer = &out.writer, .mode = .no_color });
    try std.testing.expectEqualStrings("failed: run 7\n", out.written());
}
```

## Draw a frame and read the keys

A `Screen` holds the frame. A `Parser` turns bytes into events, so a test needs no terminal.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

const names = [_][]const u8{ "build", "test", "docs" };

fn draw(screen: *Terminal.Screen, list: *Terminal.ListState) void {
    screen.clear();
    const header, const body = screen.area().splitRows(.{ .{ .fixed = 1 }, .fill });
    header.print("tasks", .{ .bold = true });
    Terminal.draw.writeList(body, &names, list, .{ .marker = "> " });
}

test "arrow down, then draw" {
    const gpa = std.testing.allocator;
    var screen: Terminal.Screen = try .init(gpa, .{ .rows = 4, .columns = 12 });
    defer screen.deinit(gpa);
    var list: Terminal.ListState = .{};
    var parser: Terminal.Parser = .{};

    // The bytes that a terminal sends for the arrow down key.
    const parsed = parser.parse("\x1b[B").?;
    _ = list.handle(parsed.event.?.key, names.len);
    draw(&screen, &list);

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try screen.writeText(&out.writer);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "> test") != null);
}
```

## A full screen program

A `Session` sets up the terminal and puts it back. The test compiles `run` but does not call it, because it needs a real terminal.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

pub const panic = Terminal.panic;

fn run(io: std.Io, gpa: std.mem.Allocator, environ: *const std.process.Environ.Map) !void {
    const session: *Terminal.Session = try .start(io, gpa, .{ .environ = environ });
    defer session.stop();

    var is_open = true;
    while (is_open) {
        const area = try session.frame();
        area.print("q quits", .{});
        try session.render();

        // Wake 10 times each second, to move a spinner.
        const event = try session.next(.fromMilliseconds(100)) orelse continue;
        is_open = !(event == .key and event.key.is(.char('q')));
    }
}

test "the program compiles" {
    _ = &run;
}
```
