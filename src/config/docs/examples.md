# Examples of stdx.config

Each block is a complete program. `zig build test` compiles it.

## Settings from a file, then from flags

The program makes a new file if there is none, reads it, and puts the flags on top. A flag that the user did not give changes nothing.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct {
    interface: stdx.config.Interface = .{},
    port: u16 = 8080,
    log: stdx.log.Settings = .{},
};

const App = stdx.config.File(Settings,
    \\.{
    \\    // The port to listen on.
    \\    // .port = 8080,
    \\}
    \\
);

const Args = struct {
    port: ?u16 = null,
    log_level: ?std.log.Level = null,
};

pub fn main(init: std.process.Init) !void {
    const args = stdx.flags.parse(Args, init, .{});

    // 1. Make a new file. Keep a file that is there.
    App.writeDefault(init.io, .cwd(), "config.zon") catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };

    // 2. The defaults, then the file.
    var parsed = try App.load(init.gpa, init.io, .cwd(), "config.zon", .{});
    defer parsed.deinit();

    // 3. Then the flags.
    stdx.config.override(&parsed.value, args);

    // 4. Give the `log` and `interface` sections to their modules.
    try stdx.config.apply(init.io, .cwd(), parsed.value);
    defer stdx.log.closeExport();

    // 5. Show the settings in use.
    var buffer: [4096]u8 = undefined;
    var file_writer = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &file_writer.interface;
    try stdx.config.show(out, parsed.value);
    try out.flush();
}
```

## Check the text of a new file

The check fails when the text and the type do not agree. A program can run it in a build step or at the start of a debug build.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct { port: u16 = 8080 };

const App = stdx.config.File(Settings,
    \\.{
    \\    // The port to listen on.
    \\    // .port = 8080,
    \\}
    \\
);

pub fn main(init: std.process.Init) !void {
    try App.expectTemplate(init.gpa);
    std.debug.print("{s}", .{App.default_text});
}
```
