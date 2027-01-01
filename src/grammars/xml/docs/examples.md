# Examples of stdx.grammars.xml

Each block is a complete program. `zig build test` compiles it.

## Read the elements and their attributes

The reader gives each part in order. Decode a value before you show it.

```zig
const std = @import("std");
const stdx = @import("stdx");

const text =
    \\<library>
    \\  <book year="1984">Neuromancer</book>
    \\  <book year="1969">Ubik &amp; others</book>
    \\</library>
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var open: [16][]const u8 = undefined;
    var diagnostic: stdx.syntax.Diagnostic = .{};
    var reader: stdx.grammars.xml.Reader = .init(text, .{ .open = &open }, .{ .diagnostic = &diagnostic });

    while (reader.next() catch |err| {
        std.debug.print("line {d}: expected {s}\n", .{ diagnostic.place.line, diagnostic.expected });
        return err;
    }) |event| switch (event) {
        .element_start => |element| {
            if (element.attribute("year")) |year| std.debug.print("{s}: ", .{year});
        },
        .text => |raw| {
            const title = try stdx.grammars.xml.decodeAlloc(arena, raw, .text);
            if (std.mem.trim(u8, title, " \n").len > 0) std.debug.print("{s}\n", .{title});
        },
        .element_end, .cdata, .comment => {},
    };
}
```

## Write a document

The writer escapes each text. `finish` checks that each element ended.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);

    var open: [8]stdx.grammars.xml.Writer.Open = undefined;
    var names: [8][]const u8 = undefined;
    var writer: stdx.grammars.xml.Writer = .init(
        &stdout.interface,
        .{ .open = &open, .attributes = &names },
        .{ .indent = 2 },
    );

    try writer.declaration();
    try writer.start("library");
    try writer.start("book");
    try writer.attribute("year", "1969");
    try writer.text("Ubik & others");
    try writer.end();
    try writer.end();
    try writer.finish();
    try stdout.interface.flush();
}
```

## Search the tree of a document

`Document` reads the whole file. Each node has its children after it.

```zig
const std = @import("std");
const stdx = @import("stdx");

const text =
    \\<library>
    \\  <book year="1984"/>
    \\  <book year="1969"/>
    \\</library>
;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var document: stdx.grammars.xml.Document = try .parse(gpa, text, .{});
    defer document.deinit(gpa);

    var children = document.tree.children(document.root());
    while (children.next()) |child| {
        if (document.tree.get(child).kind != .element) continue;
        const year = document.attribute(child, "year") orelse "?";
        std.debug.print("{s} from {s}\n", .{ document.content(child), year });
    }
}
```
