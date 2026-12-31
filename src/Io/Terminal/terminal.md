# stdx.Io.Terminal

Text styles, links, the clipboard, the screen, raw mode and the window size of a
terminal. These are parts for a terminal program, not a framework for one.

## When to use it

- You want more than `std.Io.Terminal.setColor` gives: italic, underline,
  256 colours or 24-bit colours.
- You want a link that the user can open.
- You want to put text on the clipboard, also through SSH.
- You want to fit your output to the window.
- You want to draw at a place on the screen, or read one key at a time.

## What is in it

### Text

- [`writeStyled`](terminal.zig): text with a `Style`.
- [`writeHyperlink`](terminal.zig): text that is a link.

### Colour

- [`setColorMode` and `getColorMode`](terminal.zig): `.auto`, `.always` or
  `.never`, for the whole program.
- [`detectMode`](terminal.zig): the mode of a file, to make a `std.Io.Terminal`.

### Screen

- [`moveCursor` and `moveCursorBy`](terminal.zig): put the cursor at a cell, or
  move it.
- [`hideCursor` and `showCursor`](terminal.zig).
- [`clear`](terminal.zig): the screen or a line, all of it or from the cursor.
- [`enterAlternateScreen` and `leaveAlternateScreen`](terminal.zig): a second
  screen, so that the text of the user stays.

### Input

- [`RawMode`](RawMode.zig): each key at once, with no echo.

### System

- [`copyToClipboard`](terminal.zig): asks the terminal to copy some bytes.
- [`windowSize`](terminal.zig): the rows and columns, or `null`.
- [`windowSizeOr`](terminal.zig): the same, with a size for a pipe.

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

A program that takes the full screen puts each change back with `defer`:

```zig
const Terminal = stdx.Io.Terminal;

const raw = try Terminal.RawMode.enable(io, .stdin(), .{});
defer raw.disable(io);

try Terminal.enterAlternateScreen(terminal);
try Terminal.hideCursor(terminal);
defer {
    // There is no better place to report a terminal that does not listen.
    Terminal.showCursor(terminal) catch {};
    Terminal.leaveAlternateScreen(terminal) catch {};
    terminal.writer.flush() catch {};
}

const size = try Terminal.windowSizeOr(io, .stdout(), .standard);
try Terminal.moveCursor(terminal, .{ .row = size.rows / 2 });
try terminal.writer.writeAll("Press a key");
try terminal.writer.flush();
```

## Design

Each function that writes takes a `std.Io.Terminal`, which holds its mode. The
mode of `std` follows `NO_COLOR` and `CLICOLOR_FORCE`. `detectMode` does the
same, and also obeys `setColorMode`.

A terminal without escape codes gets plain text. `copyToClipboard` returns an
error in its place, because the caller must know that nothing happened.

`RawMode` does not change the output, so `\n` still starts a new line. The
screen functions count rows and columns from 0.

A full terminal interface does not belong in `stdx`. The parts to make one do.

## Limits

- Text that you give can contain escape codes. The functions do not remove them.
- The old Windows console shows the basic foreground colour, bold or dim only, and
  no links.
- It cannot read the clipboard.
- It cannot change the size of text.
- It does not read keys or the mouse from the bytes of raw mode.
- A panic or `std.process.exit` does not run `defer`, so the terminal stays as it
  is.
- The screen functions write nothing to the old Windows console.
- It does not tell you when the window changes.
- The tests compile for Windows and Linux, but did not run there.
