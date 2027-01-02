# stdx.grammars.env

Settings from environment variables and `.env` files, into a struct, and a
struct into a `.env` file.

## When to use it

- A program takes settings or secrets from environment variables.
- You keep the values of your own computer in a `.env` file.

## What is in it

### Load

- `load`: a struct from the environment and a `.env` file.
- `read`: a struct from a map of variables, with no file.

#### The file

- `parse`: the variables of a `.env` text into a map.
- `Entries`: one variable at a time, with its line.

### Write

- `write`: a struct as a `.env` text, one line for each field.
- `WriteError` and `value_len_max`: when `write` refuses a value.

## Defaults

- `LoadOptions.file`: `null`, so `load` reads the environment only.
- `LoadOptions.dir`: `null`, which is the current directory.
- `value_len_max`: 512 bytes for the text of one value that `write` formats.
  Text fields have no limit.
- `LoadOptions.size_max`: 65,536 bytes. Set it to accept a larger file.
- `LoadOptions.diagnostic`: `null`, so the caller gets no place of an error. Give
  it a `stdx.syntax.Diagnostic`.

## Behaviour

- `load` takes an arena. The text of the result is in the arena or in
  `environ`.
- `read` copies no text. Its result points into the map.
- `parse` copies each name and value into the map.
- The value of an `Entry` is valid until the next call of `next`.
- A variable of the environment wins over the file.
- The environment of the process does not change.
- A file that does not exist is not an error.
- `T` must be a struct. Other types do not compile.
- `write` checks each value before it writes. After `error.ValueTooLong` or
  `error.InvalidValue`, your writer has nothing new.
- `write` puts single quotes around a value that needs quotes. It uses double
  quotes and escapes for a value with a `'` or a line end.
- A `null` field gives no line. The empty text of an optional reads back as the
  default of the field, or as `null`.
- The module keeps no state. The code does not depend on the platform.
- A syntax error gives a line and a column. A column counts bytes.
- `error.MissingVariable` and `error.InvalidValue` give the name of the variable.
  From a file, `load` also gives the line, and column 0.

### The format of a `.env` file

- `parse`: the variables of a `.env` text into a map.
- `Entries`: one variable at a time, with its line.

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

## Design

A variable of the environment wins, so a `.env` file that stays on a server by
mistake does not replace its settings. The process environment does not change.

A `stdx.syntax.Diagnostic` holds a name and a place and never a value, because
values are often secrets.

## Limits

- `write` does not keep the comments or the order of an old file.
- A shell can run a command in a value with double quotes that has a backtick.
  Read such a file with `load`, and do not `source` it.
- `write` cannot write a `null` field. `read` gives the default of the field.
- `$NAME` in a value stays as it is. `stdx.shell.expand` can change it.
- There is no standard for `.env` files. Other tools can read a line differently.
- A struct field cannot take a variable that has small letters in its name.
- A `#` starts a comment only after a space. Thus `COLOUR=#ff8800` keeps the
  `#`, and `NAME= # none` gives an empty value.
