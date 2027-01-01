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

Double quotes read `\n`, `\r`, `\t`, `\"`, `\\` and `\$`. Single quotes keep each
byte.

## Design

A variable of the environment wins, so a `.env` file that stays on a server by
mistake does not replace its settings. The process environment does not change.

A `Diagnostic` holds a name and a line and never a value, because values are
often secrets.

## Limits

- `$NAME` in a value stays as it is. `stdx.shell.expand` can change it.
- There is no standard for `.env` files. Other tools can read a line differently.
- A name in a struct field must be the variable name in small letters.
