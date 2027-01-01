# stdx.flags

Command line flags from a type. The type is the only declaration: it gives the
names, the types, the defaults and the `--help` text.

The models are [TigerBeetle `flags`](https://github.com/tigerbeetle/tigerbeetle/blob/main/src/stdx/flags.zig),
[zml `flags`](https://github.com/zml/zml/blob/master/stdx/flags.zig) and
[zig-clap](https://github.com/Hejsil/zig-clap).

## Use it

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const args = stdx.flags.parse(struct {
        port: u16 = 8080,
        verbose: bool = false,
    }, init, .{});

    _ = args;
}
```

`parse` shows the message and ends the process for bad input. Use `parseSlice`
to receive an error instead.

## Bad input

Each message says what is wrong, and shows how to correct it when the parser
knows how.

```text
error: unknown flag '--prot'
hint: did you mean '--port'?
Use 'greet --help' for more.
```

## Fields

| Field                                     | On the command line                             |
| ----------------------------------------- | ----------------------------------------------- |
| `verbose: bool = false`                   | `--verbose`, `--verbose=false`                  |
| `port: u16 = 8080`                        | `--port=9000`, optional                         |
| `name: []const u8`                        | `--name=a`, necessary because it has no default |
| `ratio: ?f32 = null`                      | `--ratio=0.5`                                   |
| `mode: enum { fast, safe }`               | `--mode=safe`                                   |
| `header: []const []const u8 = &.{}`       | `--header=a --header=b`                         |
| `version: std.SemanticVersion`            | each type with `parse([]const u8)`              |
| `port: stdx.math.Bounded(u16, 1, 65535)`  | `--port=80`, and the message gives the range    |
| `dry_run: bool = false`                   | `--dry-run`                                     |
| `timeout: std.Io.Duration`                | `--timeout=1m30s`                               |
| `memory: stdx.mem.ByteSize`               | `--memory=64MiB`                                |
| `positional: struct { path: []const u8 }` | arguments without a name, in field order        |

A `bool` value is one that [`stdx.fmt.parseBool`](../fmt/fmt.zig) accepts, such
as `true`, `1`, `false` or `0`.

A `std.Io.Duration` value is one that `stdx.fmt.parseDuration` accepts. A float
value is one that `stdx.fmt.parseFloat` accepts, so `nan` and `inf` are errors.
A `stdx.mem.ByteSize` value is one that `stdx.fmt.parseByteSize` accepts.

A list in `positional` must be last, and it takes all the arguments that remain.
After `--`, each argument is positional.

A type with `parse` can also give two optional declarations. `value_hint` is the
text for a wrong value. `format` gives the default in `--help`.

## Help text and short names

Add these declarations. Each is optional. A name that is not a field stops the
build.

```zig
const Args = struct {
    port: u16 = 8080,

    pub const about = "Serves a directory.";
    pub const short = .{ .port = 'p' };
    pub const help = .{ .port = "The port to listen on" };
};
```

## Commands

Use a union. Each field is a command, and a `void` field has no flags.

```zig
const Args = union(enum) {
    serve: struct { port: u16 = 8080 },
    version,

    pub const help = .{ .serve = "Serve a directory" };
};
```

## Rules

- A value follows its name: `--port=8080`, not `--port 8080`. Thus a value
  cannot be confused with the next argument. `Options.assignment_separator`
  changes the `=`.
- A flag that is not a list occurs one time at most.
- Short names do not group: `-v -x`, not `-vx`.
- `-h` and `--help` are reserved.

## Fish completions

`writeFishCompletions` writes a completion file from the same type. It offers
the commands, the flags with their help text, and the values of an enum. A flag
with a value completes as `--name=`.

```zig
try stdx.flags.writeFishCompletions(Args, out, .{ .program = "serve" });
```

A program can print the file from a command of its own. The user saves it one
time:

```bash
serve completions > ~/.config/fish/completions/serve.fish
```

Only a flag with no value offers its short name. Fish puts a space after a short
name, and the parser needs `=`.

## Not included

Flags before a command, and completion for bash and zsh.
