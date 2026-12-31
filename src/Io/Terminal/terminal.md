# stdx.Io.Terminal

Styles, links, the clipboard and the window size of a terminal. These are parts
for a terminal program, not a framework for one.

## When to use it

- You want more than `std.Io.Terminal.setColor` gives: italic, underline,
  256 colours or 24-bit colours.
- You want a link that the user can open.
- You want to put text on the clipboard, also through SSH.
- You want to fit your output to the window.

## What is in it

### Text

- [`writeStyled`](terminal.zig): text with a `Style`.
- [`writeHyperlink`](terminal.zig): text that is a link.

### System

- [`copyToClipboard`](terminal.zig): asks the terminal to copy some bytes.
- [`windowSize`](terminal.zig): the rows and columns, or `null`.

## Example

```zig
var buffer: [256]u8 = undefined;
var stderr = try io.lockStderr(&buffer, null);
defer io.unlockStderr();
const terminal = stderr.terminal();

try stdx.Io.Terminal.writeStyled(terminal, .{ .foreground = .{ .basic = .red }, .bold = true }, "failed: ");
try stdx.Io.Terminal.writeHyperlink(terminal, "https://ci.example/run/7", "run 7");
try terminal.writer.writeByte('\n');
```

## Design

Each function that writes takes a `std.Io.Terminal`. Its mode already follows
`NO_COLOR` and `CLICOLOR_FORCE`, so there is no second detection here.

A terminal without escape codes gets plain text. `copyToClipboard` returns an
error in its place, because the caller must know that nothing happened.

A full terminal interface does not belong in `stdx`. The parts to make one do.

## Limits

- Text that you give can contain escape codes. The functions do not remove them.
- The old Windows console shows the basic foreground colour, bold or dim only, and
  no links.
- It cannot read the clipboard.
- It cannot change the size of text.
- There is no raw mode, key or mouse input, or screen drawing.
- The tests compile for Windows and Linux, but did not run there.
