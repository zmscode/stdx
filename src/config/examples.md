# Examples of stdx.config

Each block is a complete test. `zig build test` compiles and runs it.

## Settings from a file, then from flags

The program makes a new file, reads it, and puts the flags on top. A flag that the user did not give changes nothing. The test uses a temporary directory. A program uses `.cwd()`.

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

test "settings from a file, then from flags" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();

    // 1. The user asks for a new file.
    try App.writeDefault(io, tmp.dir, "config.zon");

    // 2. The defaults, then the file.
    var parsed = try App.load(gpa, io, tmp.dir, "config.zon", .{});
    defer parsed.deinit();

    // 3. Then the flags.
    const args = try stdx.flags.parseSlice(Args, arena.allocator(), &.{"--log-level=warn"}, .{});
    stdx.config.override(&parsed.value, args);

    try std.testing.expectEqual(8080, parsed.value.port);
    try std.testing.expectEqual(.warn, parsed.value.log.level);

    // 4. Give the `log` and `interface` sections to their modules.
    const level = stdx.log.getLevel();
    defer stdx.log.setLevel(level);
    const stream = stdx.log.getStream();
    defer stdx.log.setStream(stream);
    try stdx.config.apply(io, tmp.dir, parsed.value);
    try std.testing.expectEqual(.warn, stdx.log.getLevel());

    // 5. Show the settings in use.
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try stdx.config.show(&out.writer, parsed.value);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), ".port = 8080,") != null);
}

// This fails when the text and the type do not agree.
test "the text of a new file agrees with the type" {
    try App.expectTemplate(std.testing.allocator);
}
```
