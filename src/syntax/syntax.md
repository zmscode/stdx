# stdx.syntax

The shared parts of a parser: a cursor, sets of bytes and the place of an error.

## When to use it

- You write a reader for a text format of your own.
- You want to tell your user the line and the column of an error.

The module knows no format. It is the first part of a larger plan, in
`docs/syntax-plan.md`.

## What is in it

### Read

- `Cursor`: a position in a slice of text, which moves forward.
- `ByteSet`: the bytes that a run can hold.

### Errors

- `Diagnostic`: the place of an error, and what the parser expected there.
- `Place`: a line, a column and a byte offset.

## Example

```zig
const ByteSet = stdx.syntax.ByteSet;

/// Reads a line such as "port=8080".
fn readPort(line: []const u8, diagnostic: *stdx.syntax.Diagnostic) !u16 {
    var cursor: stdx.syntax.Cursor = .{ .text = line };
    // The key is each byte before the `=`.
    const key = cursor.takeUntil("=");
    if (!std.mem.eql(u8, key, "port") or !cursor.eat('=')) {
        diagnostic.* = .init(cursor.place(), "port=", "");
        return error.UnknownKey;
    }
    // The value is a run of digits, which must be the rest of the line.
    const digits = cursor.takeWhile(ByteSet.range('0', '9'));
    if (digits.len == 0 or !cursor.isAtEnd()) {
        diagnostic.* = .init(cursor.place(), "a number", "port");
        return error.InvalidValue;
    }
    return stdx.fmt.parseDecimal(u16, digits);
}
```

## Defaults

- `Cursor.index`: 0, which is the start of the text.
- `Diagnostic`: a place of all zeros, and empty texts. This means that there is
  no error.

## Design

A `Cursor` is a slice and an index, so you can copy it to look ahead, and put the
copy back to go back.

It does not count lines while it reads. `Place.of` counts them when you ask, which
is usually one time, after an error.

A `Diagnostic` holds no text from the input. A value in a `.env` file is often a
secret, and a message of an error often goes to a log.

## Limits

- A column counts bytes, not characters.
- Only `\n` starts a new line. A `\r` before it is the last byte of the line.
- A `Cursor` reads a slice. It does not read a stream.
