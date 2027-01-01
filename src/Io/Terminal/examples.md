# Examples of stdx.Io.Terminal

Each block is a complete program. `zig build test` compiles it.

## Report a failure with colour and a link

A tool prints one line. A pipe gets the same words with no codes.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const url = if (arguments.len > 1) arguments[1] else "https://ci.example/run/7";

    var buffer: [256]u8 = undefined;
    const file: std.Io.File = .stdout();
    var out = file.writerStreaming(init.io, &buffer);
    const terminal: std.Io.Terminal = .{
        .writer = &out.interface,
        .mode = try Terminal.detectMode(init.io, file),
    };

    try Terminal.writeStyled(terminal, .{ .foreground = .{ .basic = .red }, .bold = true }, "failed: ");
    try Terminal.writeHyperlink(terminal, url, "run 7");
    try terminal.writer.writeByte('\n');
    try out.interface.flush();
}
```

## Draw a frame and read the keys

A `Screen` holds the frame. A `Parser` turns bytes into events, so this needs no terminal.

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

/// Prints the text of a frame to standard output.
fn show(io: std.Io, screen: *const Terminal.Screen) !void {
    var buffer: [512]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    try screen.writeText(&out.interface);
    try out.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    // The bytes that a terminal sends for keys. The default is arrow down.
    var bytes: []const u8 = if (arguments.len > 1) arguments[1] else "\x1b[B";

    var screen: Terminal.Screen = try .init(init.gpa, .{ .rows = 4, .columns = 12 });
    defer screen.deinit(init.gpa);
    var list: Terminal.ListState = .{};
    var parser: Terminal.Parser = .{};

    while (parser.parse(bytes)) |parsed| {
        bytes = bytes[parsed.len..];
        const event = parsed.event orelse continue;
        if (event == .key) _ = list.handle(event.key, names.len);
    }
    draw(&screen, &list);
    try show(init.io, &screen);
}
```

## A full screen program

A `Session` sets up the terminal and puts it back. Without a terminal, the program says so and ends.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

pub const panic = Terminal.panic;

pub fn main(init: std.process.Init) !void {
    const session = Terminal.Session.start(init.io, init.gpa, .{
        .environ = init.environ_map,
    }) catch |err| switch (err) {
        error.NotATerminal => {
            std.debug.print("run this in a terminal\n", .{});
            return;
        },
        else => return err,
    };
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
```
