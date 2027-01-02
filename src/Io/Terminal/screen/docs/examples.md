# Examples of stdx.Io.Terminal.Screen

Each block is a complete program. `zig build test` compiles it.

## Print a panel as lines of a report

A program draws two panels in memory. It then writes them as lines, with no codes
that move the cursor.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var screen: stdx.Io.Terminal.Screen = try .init(init.gpa, .{ .rows = 3, .columns = 40 });
    defer screen.deinit(init.gpa);

    // The left panel takes 12 cells, and the right one takes the rest.
    const names, const results = screen.area().splitColumns(.{ .{ .fixed = 12 }, .fill });
    names.row(0).print("build", .{ .bold = true });
    names.row(1).print("test", .{ .bold = true });
    results.row(0).print("ok", .{ .foreground = .{ .basic = .green } });
    results.row(1).print("2 failed", .{ .foreground = .{ .basic = .red } });

    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const terminal: std.Io.Terminal = .{
        .writer = &stdout.interface,
        .mode = try stdx.Io.Terminal.detectMode(init.io, .stdout()),
    };
    try screen.writeLines(terminal);
    try stdout.interface.flush();
}
```

## Keep the colours of a program in a log

A tool keeps the output of a program and draws it in a region.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var log: stdx.Io.Terminal.StyledText = .{};
    defer log.deinit(gpa);
    try log.append(gpa, "$ zig build\n", .{ .bold = true });
    // The style codes of the program become styles.
    try log.appendAnsi(gpa, "\x1b[31merror:\x1b[0m no main\n");

    var screen: stdx.Io.Terminal.Screen = try .init(gpa, .{ .rows = 4, .columns = 40 });
    defer screen.deinit(gpa);
    var view: stdx.Io.Terminal.TextView = .{};
    view.draw(screen.area(), log.text(), .{ .spans = log.spans.items });

    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try screen.writeText(&stdout.interface);
    try stdout.interface.flush();
}
```
