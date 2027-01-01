# Examples of stdx.os

Each block is a complete test. `zig build test` compiles and runs it.

## Run a program with limits

Give a program its input, and stop it when it is too slow or too large.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

test "run a program with limits" {
    if (comptime builtin.os.tag == .windows) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    var result = try stdx.os.run(gpa, std.testing.io, &.{"sort"}, .{
        .input = "b\na\n",
        .timeout = .fromSeconds(30),
        .memory_size_max = .mib(256),
    });
    defer result.deinit(gpa);

    // A failed program is not an error. Its failure is in the status.
    try std.testing.expect(result.ok());
    try std.testing.expectEqualStrings("a\nb\n", result.stdout);
}
```

## Read what a program shows on a terminal

Use `Pty` when the program must see a terminal.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

test "read what a program shows on a terminal" {
    if (comptime builtin.os.tag == .windows) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var environ: std.process.Environ.Map = .init(gpa);
    defer environ.deinit();

    var pty: stdx.os.Pty = try .spawn(gpa, .{
        .argv = &.{ "/bin/sh", "-c", "echo ready" },
        .environ = &environ,
    });
    defer pty.deinit(io);

    var buffer: [256]u8 = undefined;
    var len: usize = 0;
    while (len < buffer.len) {
        const count = pty.read(io, buffer[len..], .fromSeconds(30)) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |other| return other,
        };
        if (count == 0) return error.Timeout;
        len += count;
    }
    try std.testing.expect(std.mem.find(u8, buffer[0..len], "ready") != null);
}
```

## Put the terminal back when the program ends

The guard writes the reset codes one time. This test gives it a file, not a
terminal.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

test "the guard writes the reset codes" {
    if (comptime builtin.os.tag == .windows or builtin.os.tag == .wasi) return error.SkipZigTest;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(io, "terminal", .{});
    defer file.close(io);

    const guard = try stdx.os.TerminalGuard.install(.{ .output = file, .reset = "reset" });
    defer guard.uninstall();
    // A signal, a crash or your panic handler does this.
    stdx.os.TerminalGuard.restore();

    var buffer: [16]u8 = undefined;
    try std.testing.expectEqualStrings("reset", try tmp.dir.readFile(io, "terminal", &buffer));
}
```

## Write a full screen program

This test compiles the loop, but does not run it, because it needs a terminal.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

fn fullScreen(io: std.Io) !void {
    const raw = try Terminal.RawMode.enable(io, .stdin(), .{});
    defer raw.disable(io);
    // `defer` covers a normal end, and the guard covers `kill`.
    const guard = try stdx.os.TerminalGuard.install(.{ .raw = raw, .output = .stdout() });
    defer guard.uninstall();

    var watcher = try stdx.os.ResizeWatcher.install(io, .stdout());
    defer watcher.uninstall();

    var buffer: [256]u8 = undefined;
    var input: Terminal.Input = .init(.stdin(), &buffer);
    input.resize = &watcher;
    while (try input.next(io)) |event| switch (event) {
        .key => |key| if (key.is(.ctrl('c'))) break,
        // Draw again at the new size.
        .resize => _ = try Terminal.windowSizeOr(io, .stdout(), .standard),
        .mouse, .text, .focus, .colour_scheme, .unknown, .wake => {},
    };
}

test "a full screen program compiles" {
    if (comptime builtin.os.tag == .windows) return error.SkipZigTest;
    _ = &fullScreen;
}
```

## Find the folder for settings

`folderPathFor` takes the system, so a test gives the same result on each one.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "find the folder for settings" {
    const gpa = std.testing.allocator;
    var environ: std.process.Environ.Map = .init(gpa);
    defer environ.deinit();
    try environ.put("HOME", "/home/ada");

    const path = try stdx.os.folderPathFor(gpa, .linux, &environ, .config, "notes");
    defer gpa.free(path);
    try std.testing.expectEqualStrings("/home/ada/.config/notes", path);
}
```
