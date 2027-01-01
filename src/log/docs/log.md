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

## Defaults

- `level`: `std.log.default_level`. Change it with `setLevel`.
- `stream`: `.stderr`. Change it with `setStream`.
- `export_format`: `none`, so there is no file. Build with `-Dlog_export`.
- `message_len_max`: 4,096 bytes. You cannot change it.
- `Settings.level`: `.info`. Set it in `config.zon`.
- `Settings.path`: `null`, which sends the records to stdout. Set it in `config.zon`.
- `Throttle.default`: one line each 1 second. Make another with `Throttle.init`.

## Configuration

The program selects the name of the section. [`config.zon`](config.zon) shows the
keys. `Settings.apply`, or `stdx.config.apply`, puts them to use.

- `level`: `.err`, `.warn`, `.info` or `.debug`. Default `.info`. It hides the
  records that matter less.
- `path`: a text or `null`. Default `null`. A path sends the records to that file,
  and `null` sends them to stdout.

The build option `-Dlog_export` is `none`, `txt` or `zon`. Default `none`. It
selects the format of the log file. A project that depends on `stdx` passes it
on:

```zig
const stdx = b.dependency("stdx", .{ .target = target, .optimize = optimize, .log_export = log_export });
```

To use the backend, set it in the root file of the program. Without
`.log_level = .debug`, `std` drops records before `logFn` sees them.

```zig
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = stdx.log.logFn };
```

## Behaviour

- `logFn` allocates no memory. It uses a buffer of 4,096 bytes on the stack.
- The message is ready before the lock on stderr. Thus a `format` method can log,
  and its line comes first.
- `logFn` holds the lock on stderr while it writes, and blocks until the write
  ends.
- The level, the stream and `dropped` are atomic, so all threads can use them.
- `Throttle` is not safe for use from more than one thread.
- `exportTo` takes an exclusive lock on the file. It blocks while another process
  has it.
- A cancel request does not stop a write to stdout or to the file.
- `logFn` reports no error. A failed write to the file adds 1 to `dropped`.
- After `closeExport`, a stream of `.file` sends the records to stdout.
- The tests passed with all three `log_export` values on macOS (arm64). A program
  that depends on `stdx` wrote to the terminal and both formats. Eight threads
  wrote 1600 whole lines. It compiled for x86_64 Linux and Windows, but did not
  run there.

## Design

Levels, scopes and the filter at compile time are those of `std.log`. The colour
follows the same detection as the default, with `NO_COLOR` and `CLICOLOR_FORCE`.

The format of the file is a build option, so a program has the code of one format
only. A `.txt` file has the same lines with the date, for `tail` or a report. A
`.zon` file is one list that `std.zon` reads back. It is a `stdx.zon.ListFile`.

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
