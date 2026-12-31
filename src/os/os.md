# stdx.os

Things that depend on the operating system, and that `std.os` does not have.

## When to use it

- A full screen program must give the terminal back when something ends it.
- A program must draw again when the window changes.
- You need the folder for settings, cache or data.
- You want to open a file or a URL for the user.

## What is in it

### Terminal

- [`TerminalGuard`](TerminalGuard.zig): puts the terminal back on a signal.
- [`ResizeWatcher`](ResizeWatcher.zig): tells when the window size changed.

### Files

- [`folderPath` and `folderPathFor`](folders.zig): the folders of a program.
- [`openWithDefaultApp`](open.zig): as a double click.

## Example

```zig
const Terminal = stdx.Io.Terminal;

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
    .resize => try draw(try Terminal.windowSizeOr(io, .stdout(), .standard)),
    .mouse, .text, .unknown => {},
};
```

## Design

A signal handler belongs to the whole process. Thus nothing installs one for you:
`install` and `uninstall` are explicit, and there is one of each kind.

`TerminalGuard` takes data, not a function of yours, because very few functions
are safe in a signal handler.

`Input` looks for a new size ten times each second while no key comes.

## Limits

- No handler can run for `SIGKILL`.
- A panic leaves the terminal as it is.
- The Windows code compiles, but did not run on Windows.
