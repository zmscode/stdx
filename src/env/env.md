# stdx.env

Settings from environment variables and `.env` files, into a struct.

## When to use it

- A program takes settings or secrets from environment variables.
- You keep the values of your own computer in a `.env` file.

## What is in it

### Load

- `load`: a struct from the environment and a `.env` file.
- `read`: a struct from a map of variables, with no file.

### The file

- `parse`: the variables of a `.env` text into a map.
- `Entries`: one variable at a time, with its line.

## Example

```zig
const Settings = struct { database_url: []const u8, port: u16 = 8080, debug: bool = false };

var diagnostic: stdx.env.Diagnostic = .{};
// The environment wins over the file.
const settings = try stdx.env.load(Settings, arena, io, init.environ_map, .{
    .file = ".env",
    .diagnostic = &diagnostic,
});
```

## The file

```text
# A comment.
export PORT=8080            # `export` is permitted
NAME = Ada Lovelace
LITERAL='no \n escapes here'
KEY="line one
line two\tand a tab"
```

Double quotes read `\n`, `\r`, `\t`, `\"`, `\\` and `\$`. A different escape keeps
its `\`. Single quotes read no escapes. In both, `\r\n` becomes `\n`.

## Defaults

- `LoadOptions.file`: `null`, so `load` reads the environment only.
- `LoadOptions.dir`: `null`, which is the current directory.
- `LoadOptions.size_max`: 65,536 bytes. Set it to accept a larger file.
- `LoadOptions.diagnostic`: `null`, so the caller gets no place of an error.

## Design

A variable of the environment wins, so a `.env` file that stays on a server by
mistake does not replace its settings. The process environment does not change.

A `Diagnostic` holds a name and a line and never a value, because values are
often secrets.

## Limits

- `$NAME` in a value stays as it is. `stdx.shell.expand` can change it.
- There is no standard for `.env` files. Other tools can read a line differently.
- A struct field cannot take a variable that has small letters in its name.
- A `#` at the start of a value with no quotes starts a comment. Thus
  `COLOUR=#ff8800` gives an empty value. Write `COLOUR="#ff8800"`.
