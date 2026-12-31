# stdx.config

The settings of a program, in a `config.zon` file that a person can edit.

## When to use it

- A program has settings that a user can change without a new build.
- A new file must show each setting with its default, and change nothing.
- A command line flag must win over the file.

## What is in it

- [`File`](config.zig) makes the functions for your own settings type:
  `writeDefault`, `load` and `expectTemplate`.
- `override` puts the flags that the user gave on top of the settings.
- `show` writes the settings in use.
- `apply` gives the log level to `stdx.log`.
- `Config`, `default_zon` and `writeDefault` are for the settings of `stdx` only.

## Example

```zig
const Settings = struct {
    port: u16 = 8080,
    log_level: std.log.Level = .info,
};

const App = stdx.config.File(Settings,
    \\.{
    \\    // The port to listen on.
    \\    // .port = 8080,
    \\
    \\    // .err, .warn, .info or .debug.
    \\    // .log_level = .info,
    \\}
    \\
);

const Args = struct {
    // Optional, so that a flag changes a setting only when the user gives it.
    port: ?u16 = null,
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
    stdx.config.apply(parsed.value);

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

## Design

- You write the text of a new file by hand, so that you control its comments.
  `expectTemplate` then finds a text that does not agree with the type.
- Each setting is a comment in that text. A later change of a default then
  reaches each user who did not change the setting.
- A flag must be optional. The default of a flag would hide the value of the file.

## Limits

- Each commented setting is on one line. `expectTemplate` cannot read a list
  that is on more than one line.
- `override` reads only the top level of the settings.
- `apply` sets the log level and nothing else.
- `Config` has no setting for `stdx.flags`. The program selects how its command
  line works, not a file of the user.
