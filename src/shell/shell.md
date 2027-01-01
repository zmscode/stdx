# stdx.shell

Writes and reads the words of a shell command, for sh, bash, zsh and fish.

## When to use it

- You print a command that a person can paste into their shell.
- You print lines that set variables, for `eval` or `source`.
- You run a command that a person wrote, without a shell.

## What is in it

### Write

- `quote`: any bytes as one safe word.
- `writeCommand`: a program and its arguments as one line.
- `word`: the same as `quote`, for `{f}` in a format string.
- `Word`: the value that `word` makes.
- `needsQuotes`: whether `quote` changes a word.

### Variables

- `writeExport`: one line that sets a variable.
- `writeList`: one line that sets a variable to a list.
- `writeUnset`: one line that removes a variable.
- `ExportError`: why a line with a variable name cannot be written.
- `ListError`: why `writeList` failed.

### Read

- `split`: the words of a command line. It is the opposite of `quote`.
- `Words`: the words, which you free with `deinit`.
- `SplitError`: why a text cannot be split.
- `expand`: values in the place of `$NAME`.

### Shells

- `Dialect`: the rules of `.posix`, `.bash` or `.fish`.
- `Dialect.fromPath`: the dialect of the shell of the user.

## Defaults

The module has no default value. Give the dialect in each call.
`Dialect.fromPath` returns `null` for a shell that it does not know.

## Behaviour

- Only `split` allocates. Free its `Words` with `deinit`.
- The other functions write to your writer. A failed write gives
  `error.WriteFailed`.
- `Word` keeps a pointer to your bytes. Keep them until the word is printed.
- `writeExport`, `writeList` and `writeUnset` check the name first, so a name
  cannot run as code.
- The module keeps no state, so threads can use it at the same time.
- The code does not depend on the platform.
- Each function reads its text one time, from the start to the end.

## Design

The tests give the output of `quote` to the real shells of the computer, and
compare the bytes that come back.

## Limits

- A shell word cannot hold a zero byte.
- `split` does not run variables, patterns, pipes or comments.
- In `.bash`, `split` keeps the `\` of `\?` in `$'...'`, and bash removes it.
- With `.posix`, a first word such as `a=b` stays bare and sets a variable.
- `expand` does not read quotes.
