# stdx.shell

Writes and reads the words of a shell command, for sh, bash, zsh and fish.

## When to use it

- You print a command that a person can paste into their shell.
- You print lines that set variables, for `eval` or `source`.
- You run a command that a person wrote, without a shell.

## What is in it

- `quote` and `writeCommand`: any bytes as safe words.
- `word`: the same as `quote`, for `{f}` in a format string.
- `writeExport`, `writeList` and `writeUnset`: one line that sets or removes a
  variable.
- `split`: the words of a command line. It is the opposite of `quote`.
- `expand`: values in the place of `$NAME`.
- `needsQuotes`: whether a word is safe as it is.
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
- `expand` does not read quotes.
