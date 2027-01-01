# Examples of stdx.grammars.env

Each block is a complete program. `zig build test` compiles it.

## Load the settings of a program

The environment wins over the `.env` file.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct { database_url: []const u8 = "db://local", port: u16 = 8080, debug: bool = false };

pub fn main(init: std.process.Init) !void {
    var diagnostic: stdx.syntax.Diagnostic = .{};
    // A missing `.env` file is not an error.
    const settings = try stdx.grammars.env.load(Settings, init.arena.allocator(), init.io, init.environ_map, .{
        .file = ".env",
        .diagnostic = &diagnostic,
    });

    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;
    try out.print("database {s}, port {d}, debug {}\n", .{
        settings.database_url, settings.port, settings.debug,
    });
    try out.flush();
}
```

## Tell the user where a value is wrong

The diagnostic has the name and the place, but never the value.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct { port: u16 = 8080 };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const file = if (arguments.len > 1) arguments[1] else ".env";

    var diagnostic: stdx.syntax.Diagnostic = .{};
    const settings = stdx.grammars.env.load(Settings, arena, init.io, init.environ_map, .{
        .file = file,
        .diagnostic = &diagnostic,
    }) catch |err| {
        // Line 0 means that the value is not from the file.
        std.debug.print("{s}: line {d}: {s}: {s}\n", .{
            file, diagnostic.place.line, diagnostic.name, @errorName(err),
        });
        std.process.exit(1);
    };

    std.debug.print("port {d}\n", .{settings.port});
}
```

## Write a `.env` file

`write` puts quotes around a value that needs them. A `null` field gives no line.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    try stdx.grammars.env.write(out, .{
        .database_url = "db://local",
        .port = @as(u16, 8080),
        .owner = "Ada Lovelace",
        .token = @as(?[]const u8, null),
    });
    try out.flush();
}
```
