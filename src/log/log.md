# stdx.log

A `std.log` backend that adds what the default output does not have.

You log with `std.log` as usual.

## When to use it

- You want a time on each log line.
- You want to change the level while the program runs.
- Messages can have text from another person, and it must not forge a line.
- You want a copy of the log in a file.
- One condition can write the same line many times each second.

## What is in it

### Lines

- `logFn`: the backend, which `std.log` then uses.
- `setLevel`: selects the level while the program runs.
- `getLevel`: the level that is in use.
- `setStream`: selects stderr, stdout or the file only.
- `getStream`: the stream that is in use.
- `message_len_max`: the longest message.

### The copy in a file

- `exportTo`: adds each later record to a file also.
- `closeExport`: closes that file.
- `export_format`: the file format of this build.
- `Format`: the formats that a build can have.
- `dropped`: the number of records that the file did not get.

### Settings and repeats

- `Settings`: the log section of the config file.
- `Throttle`: one line in each interval, with a count of the others.

## Example

```zig
// In the root file of the program, this line goes outside each function:
// pub const std_options: std.Options = .{ .log_level = .debug, .logFn = stdx.log.logFn };

// Keep a copy of the log, and show only what matters.
try stdx.log.exportTo(io, .cwd(), "server.log");
defer stdx.log.closeExport();
const before = stdx.log.getLevel();
defer stdx.log.setLevel(before);
stdx.log.setLevel(.info);

// The line on stderr is like: 14:54:26Z warning(net): slow peer=a
std.log.scoped(.net).warn("slow peer={s}", .{"a"});

// A failure that repeats gets one line each second.
var throttle: stdx.log.Throttle = .default;
if (throttle.admit(.now(io, .awake))) |held_back| {
    std.log.warn("accept failed, {d} more held back", .{held_back});
}
```

To select a file format, build with `-Dlog_export=txt` or `-Dlog_export=zon`. The
default is `none`. A project that depends on `stdx` passes the option on:

```zig
const stdx = b.dependency("stdx", .{ .target = target, .optimize = optimize, .log_export = log_export });
```

## Defaults

- `level`: `std.log.default_level`. Change it with `setLevel`.
- `stream`: `.stderr`. Change it with `setStream`.
- `export_format`: `none`, so there is no file. Build with `-Dlog_export`.
- `message_len_max`: 4,096 bytes. You cannot change it.
- `Settings.level`: `.info`. Set it in `config.zon`.
- `Settings.path`: `null`, which sends the records to stdout. Set it in `config.zon`.
- `Throttle.default`: one line each 1 second. Make another with `Throttle.init`.

## Design

Levels, scopes and the filter at compile time are those of `std.log`. The colour
follows the same detection as the default, with `NO_COLOR` and `CLICOLOR_FORCE`.

The format of the file is a build option, so a program has the code of one format
only. A `.txt` file has the same lines with the date, for `tail` or a report. A
`.zon` file is one list that `std.zon` reads back. It is a `stdx.zon.ListFile`.

The message is ready before the lock on stderr. Thus a `format` method can log, and
its line comes first.

The tests passed with all three `log_export` values on macOS (arm64). A program
that depends on `stdx` wrote to the terminal and both formats. Eight threads wrote
1600 whole lines. It compiled for x86_64 Linux and Windows, but did not run there.

## Limits

- There is no file name or line number, because `std.log` does not pass them on.
- A message longer than 4,096 bytes is cut and ends in `...`.
- Each log call uses 4 KB of stack, which matters for a thread with a small stack.
- It does not escape the Unicode C1 control characters.
- The file has no rotation. One process writes it at a time.
- A crash during a `.zon` write can leave the file unparseable. Use `.txt` to find a
  crash.
- There is one export at a time.
- On stdout, the records mix with the output of the program.
- `Settings.path` needs a build with `-Dlog_export=txt` or `zon`.
- With a `path`, the screen shows no record, also no error. A record that the file
  does not get goes to stdout.
- `Throttle` is for one thread. It is not a token bucket.
- There is no span timer for tracing.
