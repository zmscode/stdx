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

- [`TerminalGuard`](../TerminalGuard.zig): puts the terminal back on a signal or a
  crash, and on a panic with its handler.
- [`ResizeWatcher`](../ResizeWatcher.zig): tells when the window size changed.

### Programs

- [`run`](../process.zig): runs a program, with input, captured output and limits,
  and reports its time and memory.
- [`Pty`](../Pty.zig): runs a program on a pseudo-terminal, such as a shell. Use it
  when the program must see a terminal. macOS and Linux only.
- [`runStreaming`](../process.zig): gives the output as it comes, for a screen that
  shows a build while it works.
- [`RunOptions`](../process.zig): the input, the output and the limits.
- [`RunResult`](../process.zig): the captured text, the times and the peak memory.
- [`Status`](../process.zig): how the program ended.
- [`Output`](../process.zig): where one stream of the program goes.

### Files

- [`folderPath`](../folders.zig): a folder of your program on this system.
- [`folderPathFor`](../folders.zig): the same for a system that you give, for tests.
- [`openWithDefaultApp`](../open.zig): opens a file or a URL, as a double click does.

## Defaults

- `RunOptions.stdout` and `RunOptions.stderr`: `.capture`. Set an `Output`.
- `RunOptions.capture_size_max`: 16 MiB for each captured stream. Set a `ByteSize`.
- `RunOptions.timeout`: `null`, no time limit. Set an `Io.Duration`.
- `RunOptions.memory_size_max`: `null`, no memory limit. Set a `ByteSize`.
- `RunOptions.stop_children`: `false`. Set `true`, or set a limit.
- `RunOptions.input`: `null`, no input.
- `RunOptions.cwd` and `RunOptions.environ_map`: `null`, as this program.
- The time between two looks at a program with a limit: 5 ms. You cannot change it.
- The most programs with their own process group at one time: 256. You cannot change it.
- `Pty.Options.size`: 24 rows by 80 columns.
- `Pty.Options.term`: `xterm-256color`.
- `Pty.Options.cwd`: `null`, as this program.
- The search path of `Pty.spawn`, when the environment has no `PATH`:
  `/usr/local/bin:/usr/bin:/bin`. Set `PATH` to change it.
- `Pty.deinit` waits 300 ms after `SIGHUP`, and then sends `SIGKILL`. You cannot
  change it.
- `TerminalGuard.Options.raw`: `null`, no raw mode to leave.
- `TerminalGuard.Options.reset`: `TerminalGuard.reset_all`, which undoes each
  change that `stdx.Io.Terminal` can make.

## Behaviour

### Memory

- `folderPath` returns a path that you free.
- `run` and `runStreaming` return text that you free with `RunResult.deinit`.
- `Pty.spawn` uses the allocator only during the call.
- `TerminalGuard` and `ResizeWatcher` do not allocate.
- `TerminalGuard.Options.reset` must stay valid until `uninstall`.

### Threads

- Call `install` of `TerminalGuard` and of `ResizeWatcher` from one thread.
- A process has at most one guard and one watcher.
- Many tasks can call `run` at the same time.
- `Pty.read` blocks its thread while it waits. It looks for a cancel each 50 ms.
- `Pty.write` does not block. It can take only a part of the bytes.

### Platforms

| Part | macOS and Linux | Windows |
| --- | --- | --- |
| `run`, `runStreaming` | Yes | Do not compile |
| `Pty` | Yes | `error.Unsupported` |
| `TerminalGuard` | Signals and crashes | Console events only |
| `ResizeWatcher` | `SIGWINCH` | Compares the sizes |
| `folderPath`, `openWithDefaultApp` | Yes | Yes |

### Signals

- `TerminalGuard` handles `SIGINT`, `SIGTERM`, `SIGHUP`, `SIGQUIT`, `SIGABRT`,
  `SIGSEGV`, `SIGBUS`, `SIGILL` and `SIGFPE`.
- `run` handles `SIGINT`, `SIGTERM`, `SIGHUP` and `SIGQUIT`, only while a program
  with its own group runs.
- `ResizeWatcher` takes `SIGWINCH`.
- A signal that the program ignores stays ignored by the guard and by `run`.

### Panics

`run` needs one argument or more. With none, `std` panics in a safe build.

### Cost

- `run` starts one process. A limit or an input needs one more task for each.
- `ResizeWatcher.changed` reads one flag. On Windows it reads the window size.

## Design

A program that fails is not an error: its failure is in `status`. An error means
that `run` could not do its work, for example when a stream is too long.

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
- A panic message goes to the alternate screen and is lost, unless the root
  file declares `pub const panic = stdx.os.TerminalGuard.panic;`. On macOS and
  Linux, the abort still puts the terminal back. On Windows, only the handler
  does.
- On Windows, the guard does not handle a crash.
- A stack overflow can leave the terminal as it is.
- `run` waits until each captured or discarded pipe closes. A program in the
  background that keeps a pipe open delays it. With a time limit, the result is
  then `.timed_out`.
- A `SIGSEGV`, `SIGBUS`, `SIGILL` or `SIGFPE` that a different program sends does
  not end a program with a guard. A second one gets the earlier action.
- After `TerminalGuard.restore`, call `uninstall` before you call `install` again.
- `run` works on macOS and Linux only. Its memory limit does not count the
  children of the program.
- The Windows code compiles, but did not run on Windows.
