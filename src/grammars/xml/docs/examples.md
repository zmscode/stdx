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
