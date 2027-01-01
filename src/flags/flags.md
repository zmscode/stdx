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
| `bind: std.Io.net.IpAddress`              | `--bind=127.0.0.1:8080`, `--bind=[::1]:80`      |
| `since: stdx.time.Date`                   | `--since=2027-01-31`                            |
| `positional: struct { path: []const u8 }` | arguments without a name, in field order        |

A `bool` value is one that [`stdx.fmt.parseBool`](../fmt/fmt.zig) accepts, such
as `true`, `1`, `false` or `0`.

A `std.Io.Duration` value is one that `stdx.fmt.parseDuration` accepts. A float
value is one that `stdx.fmt.parseFloat` accepts, so `nan` and `inf` are errors.
A `stdx.mem.ByteSize` value is one that `stdx.fmt.parseByteSize` accepts.

A list in `positional` must be last, and it takes all the arguments that remain.
After `--`, each argument is positional.

A `std.Io.net.IpAddress` value is one that `stdx.fmt.parseIpAddress` accepts.
The port is 0 when the value has none.

A `stdx.time.Date` value is one that `Date.parse` accepts.

A type with `parse` can also give two optional declarations. `value_hint` is the
text for a wrong value. `format` gives the default in `--help`.

## Help text and short names

Describe a flag with one `stdx.flags.Flag` in `flags`. Each entry and each part of
it is optional. A name that is not a field stops the build, and so does a wrong
part such as `.hlep`.

```zig
const Args = struct {
    port: u16 = 8080,
    force: bool = false,

    pub const about = "Serves a directory.";
    pub const flags = .{
        .port = stdx.flags.Flag{ .short = 'p', .help = "The port to listen on" },
        .force = stdx.flags.Flag{ .help = "Replace files", .confirm = true },
    };
};
```

| Part      | What it does                                                 |
| --------- | ------------------------------------------------------------ |
| `short`   | The short name, as in `-p`                                   |
| `help`    | The text in `--help` and in completions                      |
| `confirm` | A guess of this name always asks. See [Settings](#settings) |
| `count`   | The flag counts how often it occurs. See [below](#counts)   |

The name of a positional argument can be in `flags` too. It takes only `help`.

## Counts

A flag with `count` takes no value, and its field is an unsigned whole number.

```zig
const Args = struct {
    verbose: u8 = 0,

    pub const flags = .{ .verbose = stdx.flags.Flag{ .short = 'v', .count = true } };
};
```

`-vvv`, `-v -v -v` and `--verbose -vv` each give 3. `-vvv` does not need
`group_short`. The default applies only when the flag does not occur, and a count
that is too large for the field gives its largest value.

## Commands

Use a union. Each field is a command, and a `void` field has no flags. Describe a
command with one `stdx.flags.CommandInfo` in `commands`: `help` and `confirm`.

```zig
const Args = union(enum) {
    serve: struct { port: u16 = 8080 },
    version,

    pub const commands = .{
        .serve = stdx.flags.CommandInfo{ .help = "Serve a directory" },
    };
};
```

### Flags before a command

Give a struct a `command` field with a union. The other fields are the flags that
come before the name of the command.

```zig
const Args = struct {
    verbose: bool = false,
    command: union(enum) {
        serve: struct { port: u16 = 8080 },
        version,
    },
};
```

`tool --verbose serve --port=80` sets `verbose` and `command.serve.port`. A flag
of `Args` after the command is an error, with a hint to move it. The command is
necessary, unless the field has a default. Such a struct cannot have
`positional`. A command can have the same form, so the levels can go deeper.

### Help for a command

`tool help serve` shows the same text as `tool serve --help`. A command with the
name `help` in your union replaces this.

## Rules

- A value follows its name: `--port=8080`, not `--port 8080`. Thus a value
  cannot be confused with the next argument. `Options.assignment_separator`
  changes the `=`.
- A flag that is not a list or a count occurs one time at most.
- Short names do not group: `-v -x`, not `-vx`, unless `group_short` is on.
- `-h` and `--help` are reserved.

## Settings

`Options.settings` changes how the command line is read. Put it in your settings
type, so that the user controls it from `config.zon`.

```zig
const Config = struct { command_line: stdx.flags.Settings = .{} };
const App = stdx.config.File(Config,
    \\.{
    \\}
    \\
);

// Load the file first, then read the command line.
var parsed = try App.load(init.gpa, init.io, .cwd(), "config.zon", .{});
defer parsed.deinit();

const args = stdx.flags.parse(Args, init, .{ .settings = parsed.value.command_line });
```

| Setting       | Default | What it does                                             |
| ------------- | ------- | -------------------------------------------------------- |
| `closest`     | `.hint` | `.hint` stops, `.ask` asks, `.run` uses the closest name |
| `group_short` | `false` | `-vx` means `-v -x`, for flags without a value           |

### A wrong name

The guess is for command names and long flag names. Set `confirm` for each one
that changes or removes things. The parser then asks, also with `.run`.

```zig
const Args = union(enum) {
    delete: struct {},
    list: struct {},

    pub const commands = .{ .delete = stdx.flags.CommandInfo{ .confirm = true } };
};
```

```text
'delet' assumed to be the command 'delete'. Is that correct? [y/N]
```

Only `y` and `yes` mean yes. When stdin is not a terminal, the parser cannot ask,
so it stops with the hint. With `.run`, a script runs a guess that has no
`confirm`, and stderr gets a note.

## Fish completions

`writeFishCompletions` writes a completion file from the same type. It offers
the commands, the flags with their help text, and the values of an enum. A flag
with a value completes as `--name=`.

```zig
try stdx.flags.writeFishCompletions(Args, out, .{ .program = "serve" });
```

Each program that uses `parse` prints this file for `--completions=fish`. The
user saves it one time:

```bash
serve --completions=fish > ~/.config/fish/completions/serve.fish
```

A field with the name `completions` replaces this flag.

Only a flag with no value offers its short name. Fish puts a space after a short
name, and the parser needs `=`.

## Not included

Completion for bash and zsh.
