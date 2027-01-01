# Examples of stdx.grammars.ini

Each block is a complete program. `zig build test` compiles it.

## Read settings with sections

A field with a struct type is a section.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct {
    name: []const u8,
    server: struct { port: u16 = 8080, wait: std.Io.Duration = .fromSeconds(30) } = .{},
};

const text =
    \\name = demo
    \\
    \\[server]
    \\wait = 1m30s
;

pub fn main(init: std.process.Init) !void {
    var diagnostic: stdx.syntax.Diagnostic = .{};
    const settings = stdx.grammars.ini.parse(Settings, init.arena.allocator(), text, .{
        .diagnostic = &diagnostic,
    }) catch |err| {
        std.debug.print("line {d}, column {d}: expected {s}\n", .{
            diagnostic.place.line, diagnostic.place.column, diagnostic.expected,
        });
        return err;
    };

    std.debug.print("{s}: port {d}\n", .{ settings.name, settings.server.port });
}
```

## Write settings

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    try stdx.grammars.ini.write(out, .{
        .name = "demo",
        .server = .{ .port = @as(u16, 8080), .host = "localhost" },
    });
    try out.flush();
}
```
