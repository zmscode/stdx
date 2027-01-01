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

## Example

```zig
const path = init.environ_map.get("SHELL") orelse "/bin/sh";
const dialect = stdx.shell.Dialect.fromPath(path) orelse .posix;

var words = try stdx.shell.split(gpa, dialect, "convert 'my photo.png' out.jpg");
defer words.deinit(gpa);
var result = try stdx.os.run(gpa, io, words.items, .{});
defer result.deinit(gpa);

// Show the command again, safe to paste.
try stdx.shell.writeCommand(dialect, out, words.items);
```

## Design

The tests give the output of `quote` to the real shells of the computer, and
compare the bytes that come back.

## Limits

- A shell word cannot hold a zero byte.
- `split` does not run variables, patterns, pipes or comments.
- In `.bash`, `split` keeps the `\` of `\?` in `$'...'`, and bash removes it.
- With `.posix`, a first word such as `a=b` stays bare and sets a variable.
- `expand` does not read quotes.
