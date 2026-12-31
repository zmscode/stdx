# Standard config chunks

_A proposal for review, written 2027-01-01. It is now built, with these changes:_

- `apply` takes `io` and a directory, and opens the file of `path` itself.
- With `apply`, records go to stdout. `path` adds a file.
- The other decisions are those of "My advice", at the end.

_The text below is the proposal as it was. See [config.md](../src/config/config.md)._

A chunk is a settings struct that `stdx` owns. A program puts it in its own
settings type, as one section of `config.zon`. The program takes only the chunks
that it needs.

## What the program writes

```zig
const Settings = struct {
    port: u16 = 8080,
    log: stdx.log.Settings = .{},
};

// Only the text of the settings of the program. `File` adds the chunks.
const App = stdx.config.File(Settings,
    \\.{
    \\    // The port to listen on.
    \\    // .port = 8080,
    \\}
    \\
);
```

The new file that the user gets:

```zig
.{
    // The port to listen on.
    // .port = 8080,
    .log = .{
        // The least important level to log: .err, .warn, .info or .debug.
        // .level = .info,
        // The file that also gets each record. null writes no file.
        // .path = null,
    },
}
```

## What a chunk is

- A struct in which each field has a default.
- A `pub const template`: the lines inside its section, with their comments.
- A standard field name, such as `log`. The name is advice. `stdx` finds a chunk
  by its type.

```zig
/// In `src/log/log.zig`.
pub const Settings = struct {
    level: std.log.Level = .info,
    path: ?[]const u8 = null,

    pub const template =
        \\// The least important level to log: .err, .warn, .info or .debug.
        \\// .level = .info,
        \\// The file that also gets each record. null writes no file.
        \\// .path = null,
        \\
    ;
};
```

The chunk is in the module that uses it, not in `stdx.config`. A program can make
its own chunk in the same way.

## What `stdx.config` does with it

- `File` joins the text at comptime. It adds each section before the last `}` of
  the text of the program. A text with no chunk does not change.
- `expectTemplate` checks the joined text, as it does now.
- `apply` finds each field with the type of a chunk, and gives it to its module.
  Two fields of one chunk type stop the build.
- `show` needs no change.

## The log chunk

| Field   | Default | Effect                               |
| ------- | ------- | ------------------------------------ |
| `level` | `.info` | `apply` calls `stdx.log.setLevel`    |
| `path`  | `null`  | The program opens the export with it |

`apply` has no `Io` and cannot fail, so it cannot open a file. A second call does
that:

```zig
stdx.config.apply(parsed.value);
try parsed.value.log.open(io, .cwd());
defer stdx.log.closeExport();
```

Two facts need a decision:

- The build option `log_export` selects the file format. With `.none`, the default,
  `exportTo` does nothing. A user can set `path` and get no file and no message.
  I advise that `open` returns an error in this condition.
- A person who can edit `config.zon` then selects a file that the program writes to.

## Problems

### A default of the program is lost

A program wants `.warn` as its default level:

```zig
log: stdx.log.Settings = .{ .level = .warn },
```

This does not work. When the file has a `.log` section, each field that the
section leaves out gets the default of `stdx.log.Settings`. I tested this with
Zig 0.17.1: `.{}` gives `.warn`, and `.{ .log = .{} }` gives `.info`. A new file
always has the section.

| Choice                                                                 | Cost                                     |
| ---------------------------------------------------------------------- | ---------------------------------------- |
| A. Stop the build when the program changes the default of a chunk      | A program cannot select its defaults     |
| B. A function makes the type: `stdx.log.Settings(.{ .level = .warn })` | `stdx` cannot find the chunk by one type |
| C. Merge the file onto the defaults of the program                     | It is the layering work, which is larger |

I advise A now, and C when we do layering for each operating system.

### Flags

`override` reads only the top level. A `log_level` flag changes a `log_level`
setting now. It would not change `log.level`.

I advise a rule: a flag `<section>_<field>` changes that field of that section. Thus
`--log-level` stays. A name that fits two settings stops the build.

### Existing files

A file with `.log_level` at the top level gives `error.ParseZon` when the program
moves to the chunk. `stdx` has no release yet, so I advise no special case.

## Not in this proposal

- A terminal chunk, for colour: always, never or auto. It is a likely second chunk.
- Settings for each operating system.
- `toolsx`. Chunks do not let its starter file differ from its defaults.

## Decisions for you

| Question                        | My advice                       |
| ------------------------------- | ------------------------------- |
| Start with the log chunk only?  | Yes                             |
| Is `path` in the first version? | Yes, with the error for `.none` |
| Defaults of the program         | Choice A                        |
| Flags for a section             | The `<section>_<field>` rule    |
