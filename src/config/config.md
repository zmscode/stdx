# stdx.config

The settings of a program, in a `config.zon` file that a person can edit.

## When to use it

- A program has settings that a user can change without a new build.
- A new file must show each setting with its default, and change nothing.
- A command line flag must win over the file.

## What is in it

### The file

- [`File`](config.zig): the functions for your own settings type.
- `File.load`: reads the settings, and gives the defaults with no file.
- `File.writeDefault`: makes a new file, and does not replace one.
- `File.expectTemplate`: fails a test when the text and the type do not agree.
- `TemplateError`: what that test can return.

### The settings in use

- `override`: puts the flags that the user gave on top of the settings.
- `apply`: gives the log and interface sections to their modules.
- `show`: writes the settings in use.

### Chunks

A chunk is a section that `stdx` owns. `File` adds its text to a new file. The
chunks of other modules are `stdx.log.Settings`, `stdx.flags.Settings` and
`stdx.Io.Watcher.Settings`.

- `Interface`: the interface section, which is at the top of a new file.

## Example

```zig
const Settings = struct {
    // The colour of the output.
    interface: stdx.config.Interface = .{},
    port: u16 = 8080,
    // The section of `stdx.log`: `level` and `path`.
    log: stdx.log.Settings = .{},
};

const App = stdx.config.File(Settings,
    \\.{
    \\    // The port to listen on.
    \\    // .port = 8080,
    \\}
    \\
);

const Args = struct {
    // Optional, so that a flag changes a setting only when the user gives it.
    port: ?u16 = null,
    // `--log-level` changes `log.level`.
    log_level: ?std.log.Level = null,
    // `--colour` changes `interface.colour`.
    colour: ?stdx.Io.Terminal.ColourMode = null,
    // Makes a new file.
    init: bool = false,
    // Shows the settings in use.
    show: bool = false,
};

pub fn main(init: std.process.Init) !void {
    const args = stdx.flags.parse(Args, init, .{});
    if (args.init) return App.writeDefault(init.io, .cwd(), "config.zon");

    // 1. The defaults, then the file.
    var parsed = try App.load(init.gpa, init.io, .cwd(), "config.zon", .{});
    defer parsed.deinit();

    // 2. Then the flags.
    stdx.config.override(&parsed.value, args);
    try stdx.config.apply(init.io, .cwd(), parsed.value);
    defer stdx.log.closeExport();

    if (args.show) {
        var buffer: [1024]u8 = undefined;
        var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
        try stdx.config.show(&stdout.interface, parsed.value);
        try stdout.interface.flush();
    }
}

// Fails when the text and the type do not agree.
test {
    try App.expectTemplate(std.testing.allocator);
}
```

## Defaults

- `Interface.colour`: `.auto`. Set `.always` or `.never` in `config.zon`.

The other defaults are those of your settings type and of each chunk.

## Design

- You write the text of a new file by hand, so that you control its comments.
  `expectTemplate` then finds a text that does not agree with the type.
- Each setting is a comment in that text. A later change of a default then
  reaches each user who did not change the setting.
- A chunk is in the module that uses it. A program can make its own: a struct
  with a `template`. `File` adds its text, and the program applies it.
- For colour, a flag wins over `.always` or `.never` in the file. Those win over
  `NO_COLOR` and `CLICOLOR_FORCE`. With `.auto`, those and the terminal decide.
- A flag must be optional. The default of a flag would hide the value of the file.

## Limits

- Each commented setting is on one line. `expectTemplate` cannot read a list
  that is on more than one line.
- `override` reads the top level and one level of sections.
- `apply` applies only `stdx.log.Settings` and `Interface`. The program applies
  each other chunk.
- A program cannot change the defaults of a chunk. The build stops, because a
  section in the file would give back the default of the chunk.
- Only a field of the settings type can be a chunk, not a field of a section.
