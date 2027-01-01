# Examples of stdx.os

Each block is a complete program. `zig build test` compiles it.

## Run a program with limits

Give a program its input, and stop it when it is too slow or too large.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    if (comptime builtin.os.tag == .windows) return error.UnsupportedSystem;

    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const input = if (arguments.len > 1) arguments[1] else "b\na\n";

    var result = try stdx.os.run(init.gpa, init.io, &.{"sort"}, .{
        .input = input,
        .timeout = .fromSeconds(30),
        .memory_size_max = .mib(256),
    });
    defer result.deinit(init.gpa);

    // A failed program is not an error. Its failure is in the status.
    if (!result.ok()) return error.SortFailed;
    std.debug.print("{s}", .{result.stdout});
}
```

## Read what a program shows on a terminal

Use `Pty` when the program must see a terminal.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    if (comptime builtin.os.tag == .windows) return error.UnsupportedSystem;

    var pty: stdx.os.Pty = try .spawn(init.gpa, .{
        .argv = &.{ "/bin/sh", "-c", "echo ready" },
        .environ = init.environ_map,
    });
    defer pty.deinit(init.io);

    var buffer: [256]u8 = undefined;
    var len: usize = 0;
    while (len < buffer.len) {
        const count = pty.read(init.io, buffer[len..], .fromSeconds(30)) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |other| return other,
        };
        if (count == 0) return error.Timeout;
        len += count;
    }
    std.debug.print("the program showed: {s}", .{buffer[0..len]});
}
```

## Put the terminal back when the program ends

The guard writes the reset codes one time. This program hides the cursor, and the
guard shows it again.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    if (comptime builtin.os.tag == .windows or builtin.os.tag == .wasi) {
        return error.UnsupportedSystem;
    } else {
        const stdout: std.Io.File = .stdout();
        // Write no codes into a file or a pipe.
        if (!try stdout.isTty(init.io)) {
            std.debug.print("the output is not a terminal\n", .{});
            return;
        }

        const show_cursor = "\x1b[?25h";
        const guard = try stdx.os.TerminalGuard.install(.{ .output = stdout, .reset = show_cursor });
        defer guard.uninstall();
        // A signal, a crash or your panic handler also does this.
        defer stdx.os.TerminalGuard.restore();

        try stdout.writeStreamingAll(init.io, "\x1b[?25lworking...\n");
        try init.io.sleep(.fromSeconds(1), .awake);
    }
}
```

## Write a full screen program

This program reads keys until you press Ctrl+C. It needs a terminal.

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

pub fn main(init: std.process.Init) !void {
    if (comptime builtin.os.tag == .windows) {
        return error.UnsupportedSystem;
    } else {
        const stdin: std.Io.File = .stdin();
        if (!try stdin.isTty(init.io)) {
            std.debug.print("run this program in a terminal\n", .{});
            return;
        }
        try fullScreen(init.io);
    }
}
```

## Find the folder for settings

`folderPathFor` takes the system, so you can also ask about another system.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const name = if (arguments.len > 1) arguments[1] else "notes";

    const path = try stdx.os.folderPathFor(
        init.gpa,
        builtin.os.tag,
        init.environ_map,
        .config,
        name,
    );
    defer init.gpa.free(path);
    std.debug.print("settings of {s}: {s}\n", .{ name, path });
}
```
