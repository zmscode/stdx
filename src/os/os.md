# stdx.os

Things that depend on the operating system, and that `std.os` does not have.

## When to use it

- A full screen program must give the terminal back when something ends it.
- A program must draw again when the window changes.
- You need the folder for settings, cache or data.
- You want to open a file or a URL for the user.
- You run a different program, and want its output, time or memory.

## What is in it

### Terminal

- [`TerminalGuard`](TerminalGuard.zig): puts the terminal back on a signal, a
  crash or a panic.
- [`ResizeWatcher`](ResizeWatcher.zig): tells when the window size changed.

### Programs

- [`runStreaming`](process.zig): as `run`, and gives the output as it comes, for
  a screen that shows a build while it works.
- [`run`](process.zig): runs a program, with input, captured output, a time limit
  and a memory limit. It reports the time, the processor time and the peak memory.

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
    .mouse, .text, .focus, .colour_scheme, .unknown, .wake => {},
};
```

## Design

`run` returns a result for each program that started. A failure of the program is
in `status`, and an error means that `run` could not do its work.

A signal handler belongs to the whole process. Thus `install` and `uninstall` of
the guard and the watcher are explicit, and there is one of each kind.

`run` is the one exception. With a limit, the program needs its own process
group, so that its children stop with it. Ctrl-C in a terminal does not reach
that group, and the program would continue after the caller ends. Thus `run`
handles the signals that interrupt a program, only while such a program runs. It
kills the group, and then the signal has its earlier effect. A handler for all of
the process was the only way that needs no second process. A second process would
also stop the group after `SIGKILL`, but it changes the times that `run` measures.

`TerminalGuard` takes data, not a function of yours, because very few functions
are safe in a signal handler.

`Input` looks for a new size ten times each second while no key comes.

## Limits

- No handler can run for `SIGKILL`. After it, a program with a limit continues.
- Ctrl-Z stops the caller, and does not stop a program with a limit.
- A panic leaves the terminal as it is, unless the root file declares
  `pub const panic = stdx.os.TerminalGuard.panic;`. Without it, only the message
  is lost, because the abort still puts the terminal back.
- A stack overflow can leave the terminal as it is.
- `run` works on macOS and Linux only. Its memory limit does not count the
  children of the program.
- The Windows code compiles, but did not run on Windows.
