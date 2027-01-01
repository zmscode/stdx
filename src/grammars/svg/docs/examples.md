# Examples of stdx.grammars.svg

Each block is a complete program. `zig build test` compiles it.

## Read the commands of a path

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main() !void {
    var path: stdx.grammars.svg.PathData = .init("M10 10h80v80h-80z");
    while (try path.next()) |step| {
        std.debug.print("{f}\n", .{step});
    }
}
```

## Move a point by a transform

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main() !void {
    const matrix = try stdx.grammars.svg.parseTransform("translate(10 20) scale(2)");
    const moved = matrix.apply(.{ 1, 1, 1 });

    std.debug.print("{d} {d}\n", .{ moved[0], moved[1] }); // 12 22
}
```

## Read the colours of each shape

A pair of `style` wins over the attribute with the same name.

```zig
const std = @import("std");
const stdx = @import("stdx");

const text =
    \\<svg>
    \\  <rect fill="red" style="fill: #336699"/>
    \\  <circle fill="rebeccapurple"/>
    \\</svg>
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var open: [16][]const u8 = undefined;
    var reader: stdx.grammars.xml.Reader = .init(text, .{ .open = &open }, .{});

    while (try reader.next()) |event| {
        const element = switch (event) {
            .element_start => |element| element,
            .element_end, .text, .cdata, .comment => continue,
        };
        var fill = element.attribute("fill");
        if (element.attribute("style")) |raw| {
            const value = try stdx.grammars.xml.decodeAlloc(arena, raw, .attribute);
            var style: stdx.grammars.svg.Style = .init(value);
            while (style.next()) |declaration| {
                if (std.mem.eql(u8, declaration.name, "fill")) fill = declaration.value;
            }
        }
        const paint: stdx.grammars.svg.Paint = try .parse(fill orelse continue);
        std.debug.print("{s}: {f}\n", .{ element.name, paint });
    }
}
```

## Read the shapes of a file

`Document` gives each element, its shape and its properties.

```zig
const std = @import("std");
const stdx = @import("stdx");

const text =
    \\<svg viewBox="0 0 24 24">
    \\  <rect x="1" y="1" width="22" height="22" fill="teal"/>
    \\  <circle cx="12" cy="12" r="6" style="fill: gold"/>
    \\</svg>
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var document: stdx.grammars.svg.Document = try .parse(arena, text, .{});

    var children = document.elements(document.root());
    while (children.next()) |element| {
        const shape = try document.shape(arena, element) orelse continue;
        const fill = try document.property(arena, element, "fill") orelse "black";
        switch (shape) {
            .rect => |rect| std.debug.print("{d} by {d}, {s}\n", .{ rect.width, rect.height, fill }),
            .circle => |circle| std.debug.print("radius {d}, {s}\n", .{ circle.r, fill }),
            .ellipse, .line, .polyline, .polygon, .path => {},
        }
    }
}
```

## Write a drawing

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main() !void {
    var buffer: [2048]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    var open: [8]stdx.grammars.xml.Writer.Open = undefined;
    var names: [16][]const u8 = undefined;
    var xml: stdx.grammars.xml.Writer = .init(&out, .{ .open = &open, .attributes = &names }, .{ .indent = 2 });
    var svg: stdx.grammars.svg.Writer = .init(&xml);

    try svg.begin(.{ .view_box = .{ .width = 100, .height = 50 } });
    try svg.title("Two shapes");
    try svg.rect(.{ .x = 1, .y = 1, .width = 8, .height = 4 }, .{ .fill = .none, .stroke = .current_colour });

    var path = try svg.path(.{ .stroke_width = 0.5 });
    try path.command(.{ .move_to = .{ .x = 0, .y = 0 } });
    try path.command(.{ .line_to = .{ .x = 10, .y = 5 } });
    try path.command(.close);
    try path.end();

    try svg.end();
    std.debug.print("{s}", .{out.buffered()});
}
```
