# stdx.log

A backend for `std.log`. You log with `std.log` as usual; this adds what its default output lacks.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub const std_options: std.Options = .{
    .log_level = .debug, // or std drops records before logFn sees them
    .logFn = stdx.log.logFn,
};

pub fn main(init: std.process.Init) !void {
    try stdx.log.exportTo(init.io, .cwd(), "app.log");
    defer stdx.log.closeExport();

    stdx.log.setLevel(.info);
    std.log.scoped(.net).warn("slow peer={s}", .{"a"});
}
```

```text
14:54:26Z warning(net): slow peer=a
```

## What it adds

- **A time on each line,** in UTC.
- **A level you can change at run time,** with `setLevel`. It starts at `std.log.default_level`.
- **Escaping.** Control bytes in a message cannot forge a line or send codes to the terminal. A message is always one line.
- **A copy in a file,** in the format picked at build time.

Levels, scopes and compile time filtering are those of `std.log`. Colour follows the same detection as the default, with `NO_COLOR` and `CLICOLOR_FORCE`.

## Lines that repeat

`stdx.log.Throttle` permits one line in each interval, and counts the others.

```zig
var throttle: stdx.log.Throttle = .default; // one second

if (throttle.admit(.now(io, .awake))) |held_back| {
    std.log.warn("accept failed, {d} more held back", .{held_back});
}
```

It is not safe for use from more than one thread. It is not a token bucket.

## The file

Build with `-Dlog_export=txt` or `zon`. The default is `none`, where `exportTo` does nothing. A project that depends on `stdx` passes the option on:

```zig
const stdx = b.dependency("stdx", .{ .target = target, .optimize = optimize, .log_export = log_export });
```

- `.txt` holds the same lines with the date and no colour. Use it to read, `tail` or attach to a report.
- `.zon` holds one list of `.{ .unix_s, .level, .scope, .message }`, which `std.zon` reads back. It is a `stdx.zon.ListFile`.
- Records are appended and flushed one at a time. There is no rotation.
- One process writes a file at a time; a second one waits.
- A crash during a `.zon` write can leave it unparseable. Use `.txt` to chase a crash.
- A record that cannot be written is counted in `stdx.log.dropped`.

## Limits

- No file and line: `std.log` does not pass them on.
- A message longer than 4 KB (`message_len_max`) is cut and ends in `...`.
- Each log call uses that 4 KB on the stack, which matters for threads with small stacks.
- A log call from inside a `format` method is written first, on its own line.
- Unicode C1 control characters are not escaped.

## Tracing and performance

This is not the place for them. A later module should record spans with `@src()` and monotonic nanosecond times, and could write the Chrome trace JSON format, which Perfetto opens.

## What was tested

On macOS (arm64), Zig 0.17.1: tests pass with all three `log_export` values, a program that depends on `stdx` logged to the terminal and both formats, and eight threads wrote 1600 whole lines. It compiles for x86_64 Linux and Windows but was not run there.
