# stdx.flags

Command line flags from a type. The type is the only declaration: it gives the
names, the types, the defaults and the `--help` text.

## When to use it

Use it when a program reads its command line:

- You want flags, commands and arguments without a second description of them.
- You want `--help` text and fish completions that agree with the parser.
- You want a message that says how to correct a wrong command line.

## What is in it

### Functions

- `parse`: the arguments of this process. It ends the process for bad input.
- `parseSlice`: the arguments of a list, with an error for bad input.
- `writeHelp`: the text that `--help` shows.
- `writeFishCompletions`: a completion file for fish.
- `closest`: the name that is nearest to a wrong word.

### Types

- `Flag`: the short name, help text and marks of one flag.
- `CommandInfo`: the help text and the mark of one command.
- `Options`: the program name, the writers and the settings of one call.
- `Settings`: what a wrong name does, and short names in one group.
- `Closest`: the three things that a wrong name can do.
- `ParseError`: why `parseSlice` gave no result.
- `CompletionError`: why `writeFishCompletions` failed.

### Fields

- `verbose: bool = false`: written as --verbose or --verbose=false.
- `port: u16 = 8080`: written as --port=9000, and optional.
- `name: []const u8`: written as --name=a, and necessary without a default.
- `ratio: ?f32 = null`: written as --ratio=0.5.
- `mode: enum { fast, safe }`: written as --mode=safe.
- `header: []const []const u8 = &.{}`: written as --header=a --header=b.
- `version: std.SemanticVersion`: each type with a parse function for text.
- `port: stdx.math.Bounded(u16, 1, 65535)`: the message for a wrong value gives the range.
- `dry_run: bool = false`: written as --dry-run.
- `timeout: std.Io.Duration`: written as --timeout=1m30s.
- `memory: stdx.mem.ByteSize`: written as --memory=64MiB.
- `bind: std.Io.net.IpAddress`: written as --bind=127.0.0.1:8080 or --bind=[::1]:80.
- `since: stdx.time.Date`: written as --since=2027-01-31.
- `positional: struct { path: []const u8 }`: arguments without a name, in field order.

### Values

A `bool` value is one that [`stdx.fmt.parseBool`](../../fmt/fmt.zig) accepts, such
as `true`, `1`, `false` or `0`.

A whole number is digits, with one `-` in front for a signed type. A
`std.Io.Duration` value is one that `stdx.fmt.parseDuration` accepts. A float
value is one that `stdx.fmt.parseFloat` accepts, so `nan` and `inf` are errors.
A `stdx.mem.ByteSize` value is one that `stdx.fmt.parseByteSize` accepts.

A `std.Io.net.IpAddress` value is one that `stdx.fmt.parseIpAddress` accepts.
The port is 0 when the value has none.

A `stdx.time.Date` value is one that `Date.parse` accepts.

A type with `parse` can also give two optional declarations. `value_hint` is the
text for a wrong value. `format` gives the default in `--help`.

A list in `positional` must be last, and it takes all the arguments that remain.
After `--`, each argument is positional.

### Bad input

Each message says what is wrong, and shows how to correct it when the parser
knows how.

```text
error: unknown flag '--prot'
hint: did you mean '--port'?
Use 'greet --help' for more.
```

### Help text and short names

Describe a flag with one `stdx.flags.Flag` in `flags`. Each entry and each part of
it is optional. A name that is not a field stops the build, and so does a wrong
part such as `.hlep`. <!-- docs:allow overview_names: a wrong name on purpose -->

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

The parts of a `Flag` are these:

- `short`: the short name, as in `-p`.
- `help`: the text in `--help` and in completions.
- `confirm`: a guess of this name always asks. Refer to [Settings](#settings).
- `count`: the flag counts how often it occurs. Refer to [Counts](#counts).

The name of a positional argument can be in `flags` too. It takes only `help`.

### Counts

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

### Commands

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

### Settings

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

The settings are these:

- `closest`: `.hint` stops, `.ask` asks and `.run` uses the closest name.
- `group_short`: `-vx` means `-v -x`, for flags without a value.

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

Only `y` and `yes` mean yes, in upper or lower case. When stdin is not a
terminal, the parser cannot ask, so it stops with the hint. With `.run`, a script
runs a guess that has no `confirm`, and stderr gets a note.

### Fish completions

`writeFishCompletions` writes a completion file from the same type. It offers
the commands, the flags with their help text, and the values of an enum. A flag
with a value completes as `--name=`.

```zig
try stdx.flags.writeFishCompletions(Args, out, .{ .program = "serve" });
```

Each program that uses `parse` prints this file for `--completions=fish`, when
that is the only argument. The user saves it one time:

```bash
serve --completions=fish > ~/.config/fish/completions/serve.fish
```

A field with the name `completions` replaces this flag.

Only a flag with no value offers its short name. Fish puts a space after a short
name, and the parser needs `=`.

## Defaults

The defaults of `Options`, which you change in the third argument of a call:

- `program`: "program". `parse` uses the name of the executable.
- `assignment_separator`: the byte =.
- `output`: null, so `parseSlice` writes no text.
- `settings`: the defaults of `Settings`, below.
- `answers`: null, so the parser cannot ask.
- `prompt`: null, so no question or note appears.

The defaults of `Settings`, which you change in `Options.settings`:

- `closest`: `.hint`.
- `group_short`: `false`.

The defaults of `Flag` and `CommandInfo`, which you change in `flags` and `commands`:

- `short`: no short name.
- `help`: empty text.
- `confirm`: `false`.
- `count`: `false`.

A field of your type gives its own default. A count without one starts at 0.

The limits of the parser, which you cannot change:

- A wrong name gets a guess when at most 2 edits correct it.
- A guess also needs fewer edits than half the bytes of the correct name.
- A word or a name of more than 64 bytes gets no guess.
- A flag name with its values in the help text has at most 128 bytes.

## Configuration

`stdx.flags` reads `Settings` when the program puts it in `Options.settings`. The
program selects the name of the section. [`config.zon`](config.zon) shows the
keys.

- `closest`: `.hint`, `.ask` or `.run`. Default `.hint`. It sets what a wrong
  command or flag name does.
- `group_short`: `bool`. Default `false`. With `true`, `-vx` means `-v -x`.

There is no build option.

## Behaviour

- `parseSlice` allocates lists and temporary memory in `arena`. It does not free
  them one by one. Strings in the result point into `argv`.
- `parse` uses `init.arena`, so the result lives as long as the process.
- `parse` ends the process with code 0 for help and completions. It ends with
  code 2 for bad input, a failed write or no memory.
- The parser keeps no global state.
- A question about a wrong name blocks until an answer comes.
- A mistake in the type of the arguments stops the build.
- `parse` asks only when stdin is a terminal.

## Design

The models are [TigerBeetle `flags`](https://github.com/tigerbeetle/tigerbeetle/blob/main/src/stdx/flags.zig),
[zml `flags`](https://github.com/zml/zml/blob/master/stdx/flags.zig) and
[zig-clap](https://github.com/Hejsil/zig-clap).

These rules keep the command line clear:

- A value follows its name: `--port=8080`, not `--port 8080`. Thus a value
  cannot be confused with the next argument. `Options.assignment_separator`
  changes the `=`.
- A flag that is not a list or a count occurs one time at most.
- Short names do not group: `-v -x`, not `-vx`, unless `group_short` is on.
- `-h` and `--help` are reserved.

## Limits

- There is no completion for bash and zsh.
- Fish completions need `=` between a name and its value.
- An argument that starts with `-` is a flag, unless a digit follows. Write `--`
  before such an argument.
- A name gets a guess only when at most 2 edits change it into a correct name, and
  fewer edits than half its bytes. A name of more than 64 bytes gets none.
- A flag name and its values in the help text have at most 128 bytes. A longer
  one gives `error.WriteFailed`.
- The build does not find two flags with one short name.
- When `--completions...` is the only argument, the parser reads it as a request
  for completions. Thus a flag such as `--completions-dir=x` fails alone, unless a
  field has the name `completions`.
