# stdx.Io.Terminal.Input

Keys, mouse actions and pasted text from a terminal in raw mode. It is the part
of [`stdx.Io.Terminal`](../../docs/terminal.md) that reads.

## When to use it

- A program must get each key at once, not after Enter.
- A program reads arrows, function keys, mouse actions or pasted text.
- A program must wait for a key with a time limit.

Use `std.Io.Reader` when a program reads whole lines. Use a `Session` when a
program also takes the full screen.

## What is in it

### Read

- [`RawMode`](../RawMode.zig): puts the terminal in raw mode, and puts it back.
- [`Input`](../Input.zig): reads a file and gives one event at a time.
- [`Parser`](../input_parser.zig): reads events from bytes, with no system calls.

### Events

- [`Event`](../input_parser.zig): a key, a mouse action, a paste or a report.
- [`Key`](../input_parser.zig): a key with its modifiers.
- [`Code`](../input_parser.zig): which key it is.
- [`Modifiers`](../input_parser.zig): Shift, Alt, Ctrl and Super.
- [`Mouse`](../input_parser.zig): the button, action and cell of a mouse event.
- [`ColourScheme`](../input_parser.zig): light or dark, from a report.
- [`Parsed`](../input_parser.zig): an event and the number of bytes that it used.

## Defaults

| Name | Value | How to change it |
| --- | --- | --- |
| `Input.escape_timeout` | 50 milliseconds | Set the field. |
| `Input.clipboard_timeout` | 1 second | Set the field. |
| `Input.resize` | `null`, so no `.resize` events | Set the field. |
| `Input.wake_flag` | `null`, so no `.wake` events | Set the field. |
| `RawMode.Options.interrupt_keys` | `.bytes`, so the program reads Ctrl-C | Give `.signals` to `RawMode.enable`. |

These limits are fixed:

- The buffer of `Input.init` has at least `buffer_len_min` bytes, which is 32.
- The parser reads an escape code of at most 32 bytes (`sequence_len_max`).
- `Input` looks for a new window size each 100 milliseconds, when `resize` is set.
- `Input` looks at `wake_flag` each 20 milliseconds, when it is set.
- `readCapabilities` reads at most 1024 bytes.

## Configuration

The module has no `config.zon` key and no build option. You configure it in code.

## Behaviour

### Memory and ownership

- No function of this module allocates.
- `Input` uses the buffer of the caller. The buffer must live as long as the reader.
- A slice in an event points into the buffer of the reader or of the parser.
  Use it before the next read.

### Blocking and threads

- `next` blocks until an event comes or the file ends.
- `nextTimeout` gives `error.Timeout` when no event comes in time.
- `Input` and `Parser` have no lock. Use each one from one task only. Another
  task can store `true` in `wake_flag`.

### Platforms

`RawMode` works on POSIX systems and on Windows. On WASI, `enable` gives
`error.NotATerminal`. On Windows, `Input` reads the console and joins the
UTF-16 units of one character.

### Panics

`Input.init` asserts that the buffer has at least `buffer_len_min` bytes.

## Design

The parser is separate from the reader, so it has no system calls and a test can
give it bytes. A lone Escape byte and the start of an escape code are the same.
Thus the reader waits for `escape_timeout` before it gives the Escape key.

## Limits

- A panic or `std.process.exit` does not run `defer`. The terminal then stays
  in raw mode.
- The parser gives a code that it does not know as an `.unknown` event.
