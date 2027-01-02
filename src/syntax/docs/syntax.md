# stdx.syntax

The shared parts of readers and writers: a cursor, runs of bytes, escapes, a lexer, a
parser, a tree and the place of an error.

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

#### Tokens

- `Lexer`: a lexer type from a table of rules, for a slice of text.
- `Rule`: one way to make a token, in one mode.
- `Match`, `Run` and `Delimited`: the bytes that a rule takes.
- `Parser`: one token of lookahead, a depth and a list of errors, for your own
  grammar functions.

#### Trees

- `Tree`: the nodes of a text, in one array for each field, in the order of the
  text.

### Write

- `writeEscaped`: writes a text, with some bytes replaced.
- `Escape`: one byte, and the text that takes its place.

### Errors

- `Diagnostic`: the place of an error, and what the parser expected there.
- `Place`: a line, a column and a byte offset.

## Defaults

- `Parser.depth_max`: 64. Set the field to change it.
- `Cursor.index`: 0, which is the start of the text.
- `Diagnostic`: a place of all zeros, and empty texts. This means that there is
  no error.

## Behaviour

- Only `Lexer.readAll` and `Tree` allocate.
- The children of a node follow it. `Tree.children` steps from each child to the
  next one, over its own children.
- A `Tree` has one root. `Tree.add` asserts this.
- A `Lexer` takes the first rule of its mode that matches. The build fails for a
  literal that comes after a shorter literal that is its start.
- A `Lexer` gives offsets of 32 bits. `Lexer.init` refuses a text of 4 GiB or
  more.
- Each text that a `Cursor` gives is a part of your input. Keep the input.
- `takeRun` copies into your buffer. Its source needs a buffer of 1 byte or more,
  and a run can be longer than that buffer.
- `takeRun` asserts that `len` is not larger than the buffer.
- `findAnyOf` and `takeRun` read many bytes at a time. Their set can change at
  run time. Its size is `comptime`.
- `writeEscaped` does not flush.
- A `Parser` records an error in your slice, and then returns it. A full slice
  gets no more.
- `Parser.skipPast` continues after an error, so one run can find more errors.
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
- A rule of a `Lexer` cannot count, so it cannot take nested marks, such as a
  comment in a comment.
- A lexer tries the rules one at a time. Put the frequent ones first.
- A `Delimited` cannot use its closing mark as the escape byte, such as `''` for
  one quote. The build fails for it.
- A diagnostic does not count a byte order mark as a column.
