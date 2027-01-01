# stdx.config

The settings of a program, in a `config.zon` file that a person can edit.

## When to use it

- A program has settings that a user can change without a new build.
- A new file must show each setting with its default, and change nothing.
- A command line flag must win over the file.

## What is in it

### The file

- [`File`](../config.zig): the functions for your own settings type.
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

## Defaults

- `Interface.colour`: `.auto`. Set `.always` or `.never` in `config.zon`.
- `ReadOptions.size_max`: 16 MiB. A file of this size or larger fails to load.
  Give another value in the last argument of `load`.
- `ReadOptions.ignore_unknown_fields`: `false`, so a wrong key is an error.

The other defaults are those of your settings type and of each chunk.

## Configuration

The program selects the name of each section. [`config.zon`](config.zon) shows
the keys of this module.

- `interface.colour`: `.auto`, `.always` or `.never`. Default `.auto`. It sets if
  the output has colour.

Other modules own the other chunks: [`stdx.log`](../../log/docs/log.md),
[`stdx.flags`](../../flags/docs/flags.md) and `stdx.Io.Watcher`. There is no build
option.

## Behaviour

- `load` allocates the result with `gpa`. The caller frees it with `deinit`.
- `load` and `writeDefault` block while they use the file.
- `writeDefault` does not replace a file.
- `override` does not copy strings. The flags must live as long as the settings.
- `apply` changes the log level, the log stream and the colour of the whole
  program. `io` must live as long as the log export.
- When `apply` fails, it changes nothing.
- A settings type that does not fit a function stops the build. An example is two
  chunks of one type.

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
