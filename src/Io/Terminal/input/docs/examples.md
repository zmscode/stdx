# Examples of stdx.Io.Terminal.Input

Each block is a complete program. `zig build test` compiles it.

## Show each key until Ctrl-C

A program shows the keys that the user presses. Run it in a terminal.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    // Each key comes at once, with no echo.
    const raw = try stdx.Io.Terminal.RawMode.enable(io, .stdin(), .{});
    defer raw.disable(io);

    var buffer: [256]u8 = undefined;
    var input: stdx.Io.Terminal.Input = .init(.stdin(), &buffer);
    while (try input.next(io)) |event| switch (event) {
        .key => |key| {
            if (key.is(.ctrl('c'))) break;
            std.debug.print("key: {t}\n", .{key.code});
        },
        .text => |text| std.debug.print("paste: {d} bytes\n", .{text.len}),
        .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => {},
    };
}
```

## Read the keys of a byte string

A test gives the parser the bytes of a terminal, with no terminal.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main() void {
    // The letter q, then the arrow up key with Ctrl.
    const bytes = "q\x1b[1;5A";
    var parser: stdx.Io.Terminal.Parser = .{};
    var start: usize = 0;
    while (parser.parse(bytes[start..])) |parsed| {
        start += parsed.len;
        const event = parsed.event orelse continue;
        switch (event) {
            .key => |key| std.debug.print("{t}, ctrl: {}\n", .{ key.code, key.mods.ctrl }),
            .mouse, .text, .resize, .focus, .colour_scheme, .unknown, .wake => {},
        }
    }
}
```
