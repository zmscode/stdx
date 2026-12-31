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
- [`Input`](Input.zig): waits for keys, mouse actions and pasted text.
- [`Key` and `Modifiers`](input_parser.zig): a key with Shift, Alt, Ctrl and
  Super.
- [`Parser`](input_parser.zig): reads events from bytes, with no system calls.
- [`enableMouse` and `disableMouse`](terminal.zig).
- [`enablePaste` and `disablePaste`](terminal.zig): pasted text is not keys.
- [`enableExtendedKeys` and `disableExtendedKeys`](terminal.zig): the kitty
  keyboard protocol, for Super and keys that look the same.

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

After raw mode, read events in a loop:

```zig
try Terminal.enableMouse(terminal);
defer Terminal.disableMouse(terminal) catch {};
try terminal.writer.flush();

var buffer: [256]u8 = undefined;
var input: Terminal.Input = .init(.stdin(), &buffer);
while (try input.next(io)) |event| switch (event) {
    .key => |key| {
        if (key.is(.ctrl('c'))) break;
        if (key.is(.up)) selected -|= 1;
    },
    .mouse => |mouse| if (mouse.action == .press) click(mouse.position),
    .text, .resize, .unknown => {},
};
```

## Design

Each function that writes takes a `std.Io.Terminal`, which holds its mode. The
mode of `std` follows `NO_COLOR` and `CLICOLOR_FORCE`. `detectMode` does the
same, and also obeys `setColorMode`.

A terminal without escape codes gets plain text. `copyToClipboard` returns an
error in its place, because the caller must know that nothing happened.

`RawMode` does not change the output, so `\n` still starts a new line. The
screen functions count rows and columns from 0.

`Parser` is pure, so tests can give it any bytes. `Input` adds the reads and the
time limit of the Escape key. Arrow keys also start with the Escape byte, so only
time tells them apart.

A `.resize` event comes only when you set `Input.resize` to a
`stdx.os.ResizeWatcher`, because it takes a signal for the whole process. A
`stdx.os.TerminalGuard` puts the terminal back when a signal ends the program.

A full terminal interface does not belong in `stdx`. The parts to make one do.

## Limits

- Text that you give can contain escape codes. The functions do not remove them.
- The old Windows console shows the basic foreground colour, bold or dim only, and
  no links.
- It cannot read the clipboard.
- It cannot change the size of text.
- Without extended keys, Ctrl-I is Tab, Ctrl-M is Enter, and Super does not come.
- The system and the terminal take many shortcuts with Super.
- With an `Io` that cannot wait with a time limit, an escape code must come in
  one read. On Windows, `Input` waits for the console itself.
- On Windows, `RawMode` makes the console read UTF-8. Without it, the console can
  show other characters for non-ASCII output.
- A panic or `std.process.exit` does not run `defer`, so the terminal stays as it
  is. `stdx.os.TerminalGuard` covers signals only.
- The screen functions write nothing to the old Windows console.
- The tests compile for Windows and Linux, but did not run there.
