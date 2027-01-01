# Examples of stdx.colour

Each block is a complete program. `zig build test` compiles it.

## Check a theme from a person

A person gives two colours. The text must be possible to read.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const text_colour = if (arguments.len > 1) arguments[1] else "#fff";
    const background_colour = if (arguments.len > 2) arguments[2] else "#202020";

    const text: stdx.colour.Rgb = try .parse(text_colour);
    const background: stdx.colour.Rgb = try .parse(background_colour);
    const ratio = text.contrast(background);

    std.debug.print("{f} on {f}: contrast {d:.1}\n", .{ text, background, ratio });
    // WCAG asks for 4.5 or more for normal text.
    if (ratio < 4.5) return error.LowContrast;
}
```

## Show a colour on an old terminal

Put a half-clear colour on the background. Then take the nearest terminal colour.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const text = if (arguments.len > 1) arguments[1] else "#ff880080";

    const background: stdx.colour.Rgb = .black;
    const highlight: stdx.colour.Rgba = try .parse(text);
    // A terminal cell has no transparency.
    const shown = highlight.over(background);

    // For true colour, for 256 colours, and for 16 colours.
    std.debug.print("true colour: {f}\n", .{shown});
    std.debug.print("256 colours: {d}\n", .{shown.toIndexed()});
    std.debug.print("16 colours: {any}\n", .{shown.toBasic()});
}
```

## Make a gradient

Mix two colours in equal steps.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const from: stdx.colour.Rgb = try .parse(if (arguments.len > 1) arguments[1] else "#ff0000");
    const to: stdx.colour.Rgb = try .parse(if (arguments.len > 2) arguments[2] else "#0000ff");

    var buffer: [4096]u8 = undefined;
    var file_writer = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &file_writer.interface;

    var steps: [5]stdx.colour.Rgb = undefined;
    for (&steps, 0..) |*step, index| {
        // The ends do not change.
        step.* = from.mix(to, @as(f32, @floatFromInt(index)) / (steps.len - 1));
        try out.print("{f}\n", .{step.*});
    }
    try out.flush();
}
```
