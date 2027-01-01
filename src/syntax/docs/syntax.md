# stdx.syntax

The shared parts of readers and writers: a cursor, runs of bytes, escapes and the
place of an error.

## When to use it

- You write a reader or a writer for a text format of your own.
- You want to tell your user the line and the column of an error.

The module knows no format. It is the first part of a larger plan, in
`docs/syntax-plan.md`.

## What is in it

### Read

- `Cursor`: a position in a slice of text, which moves forward.
- `ByteSet`: the bytes that a run can hold.
- `takeRun`: copies a run from a `std.Io.Reader`, up to a byte of a set.
- `findAnyOf`: finds a byte of a set that you know only at run time.
- `TakeError`: why `takeRun` failed.

### Write

- `writeEscaped`: writes a text, with some bytes replaced.
- `Escape`: one byte, and the text that takes its place.

### Errors

- `Diagnostic`: the place of an error, and what the parser expected there.
- `Place`: a line, a column and a byte offset.

## Defaults

- `Cursor.index`: 0, which is the start of the text.
- `Diagnostic`: a place of all zeros, and empty texts. This means that there is
  no error.

## Behaviour

- The module does not allocate.
- Each text that a `Cursor` gives is a part of your input. Keep the input.
- `takeRun` copies into your buffer. Its source needs a buffer of 1 byte or more,
  and a run can be longer than that buffer.
- `takeRun` asserts that `len` is not larger than the buffer.
- `findAnyOf` and `takeRun` read many bytes at a time. Their set can change at
  run time. Its size is `comptime`.
- `writeEscaped` does not flush.
- The module keeps no state. The code does not depend on the platform.
- `Place.of` asserts that the offset is not past the end of the text.
- `Place.of` and `Cursor.place` read the text up to the byte. Call them after
  an error, and not for each token.
- `takeUntil` reads many bytes at a time. Its set is `comptime`.
- `Diagnostic.init` takes `comptime` texts, so no input gets into them.

## Design

A `Cursor` is a slice and an index, so you can copy it to look ahead, and put the
copy back to go back.

It does not count lines while it reads. `Place.of` counts them when you ask, which
is usually one time, after an error.

There is no stream type in this module. `takeRun` uses the buffer of the
`std.Io.Reader` that you give it, so a refill needs no special code.

A `Diagnostic` holds no text from the input. A value in a `.env` file is often a
secret, and a message of an error often goes to a log.

## Limits

- A column counts bytes, not characters.
- Only `\n` starts a new line. A `\r` before it is the last byte of the line.
- A `Cursor` reads a slice. For a stream, use `takeRun`.
- `writeEscaped` replaces single bytes, not longer texts.
