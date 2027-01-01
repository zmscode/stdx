# stdx.Io.Terminal

Text styles, lines and boxes, links, the clipboard, the screen, raw mode and the
window size of a terminal. These are parts for a terminal program, not a framework for one.

## When to use it

- You want more than `std.Io.Terminal.setColor` gives: italic, underline,
  256 colours or 24-bit colours.
- You want a link that the user can open.
- You want to put text on the clipboard, also through SSH.
- You want to fit your output to the window.
- You want to draw at a place on the screen, or read one key at a time.
- You want separators, boxes, progress bars, gradients or small charts.

## What is in it

### Text

- [`writeStyled`](terminal.zig): text with a `Style`.
- [`writeHyperlink`](terminal.zig): text that is a link.

### Drawing

- [`writeWithoutEscapes`](escape/strip.zig): text without its colour and other codes.
- [`draw.writeRule`](draw/draw.zig): a line across the output, with an optional title.
- [`draw.writeBox` and `draw.Box`](draw/draw.zig): a box around rows of text, all at
  once or one row at a time.
- [`draw.writeProgressBar`](draw/draw.zig): a bar in steps of an eighth of a cell.
- [`draw.writeGradient` and `draw.Gradient`](draw/draw.zig): a colour for each cell.
- [`draw.writeSparkline`](draw/draw.zig): a chart in one line.
- [`draw.Spinner`](draw/draw.zig): frames that show that work continues.
- [`draw.Line` and `draw.Fill`](draw/draw.zig): the sets of characters, each with an
  ASCII form.
- [`draw.writeRepeated` and `draw.textWidth`](draw/draw.zig): parts to make your own.

### Full screen

- [`Screen`](screen/Screen.zig): a frame in memory. `render` writes only the cells that
  changed.
- [`Region`](screen/Region.zig): a rectangle of a screen, with `print`, `printAt`,
  `fill`, `row`, `sub` and `inset`.
- [`splitRows` and `splitColumns`](screen/Region.zig): panels from a list of
  [`Length`](../../math/layout.zig) values.
- Each `draw` function takes a `Region` in the place of a terminal.
- [`ListState`](widgets/ListState.zig): which item of a list or a table is selected, and
  where the view starts. `draw.writeList` and `draw.writeTable` use it. Set
  `padding` to keep items in sight around the selected one.
- [`draw.listRows`](draw/list.zig): the visible lines of a list, one at a time, for
  items that are not plain text.
- [`Hits`](widgets/hits.zig): which part the mouse is on. Name each part as you
  draw it. A drag stays with the part where the button went down.
- [`TextField`](widgets/TextField.zig): one line of text that the user edits.
- `Region.locate` finds the cell of a mouse click, and `Region.centred` gives the
  place of a popup.
- [`Pointer`](escape/pointer.zig): the shape of the mouse pointer, such as a hand above a
  button. With `.hover = true`, a `Session` also gives `.move` events. Set
  `session.screen.pointer` in each frame. A terminal without OSC 22 keeps its
  usual shape, so show the hover in the cells too.
- [`Splitter`](widgets/Splitter.zig): a region in two parts, with a border that the user
  drags. `areas` gives the parts, `handle` takes the mouse events, and `pointer`
  gives the shape for the border.
- [`Feature`](escape/feature.zig): focus events, light or dark reports, resize reports
  and grapheme clustering, with `enableFeature`. A `Session` asks for the last two
  itself, and for the first two with `.focus` and `.colour_scheme`.
- [`TextView`](widgets/TextView.zig): long text that wraps at words and scrolls, with a
  scrollbar and a mode that follows a log. It shows tabs up to the next tab stop.
  For source code, it also has line numbers, a line that stands out, `show` to
  move to a line, and a sideways scroll with `.wrap = false`.
- [`StyledText`](screen/StyledText.zig): text with more than one style, for a
  `TextView`. `appendAnsi` reads the colour codes of a program.
  `draw.writeScrollbar` draws the bar for a view of your own.
- [`Focus`](widgets/focus.zig): which part gets the keys, with Tab, Shift-Tab and clicks.
- [`Tabs`](widgets/Tabs.zig): a row of titles, and [`Dialog`](widgets/Dialog.zig): a question
  with buttons over the screen.
- [`Menu`](widgets/Menu.zig): a list of actions at the pointer, such as for a right
  click. A terminal gives the right click to the program only with the mouse on.
  Many terminals then show their own menu with Shift and a right click.
- Links, curly and coloured underlines: `.link`, `.underline_style` and
  `.underline_colour` of a `Style`. `writeFileUri` makes the link of a file. With
  the mouse on, many terminals open a link only with Shift also down.
- `Session.setTitle` and `notify`: the title of the window, and a notification.
- [`Capabilities`](escape/Capabilities.zig): what the terminal can do. `Session`
  guesses from the environment, asks the terminal, and waits at most
  `query_timeout`. A terminal that does not answer keeps the guess.
- `Session.pause`, `unpause` and `runProgram`: give the terminal to an editor or
  a pager, and come back.
- [`Theme`](Theme.zig): one set of styles, dark and light, with the settings of
  each part. `fromPalette` makes one from your colours, which `Theme.Palette.parse`
  reads from hex text. `check` finds a part that is hard to read.
- [`ColourDepth`](escape/colour_depth.zig): how many colours a terminal shows. Give
  a `Session` the environment, and it writes the nearest colour that the terminal
  shows.
- [`Session`](Session.zig): raw mode, the alternate screen, resize and cleanup in
  one call. `zig build demo` runs [a small program](../../../examples/tui.zig), and
  `zig build browse` runs [a file browser](../../../examples/browse.zig).
- `Session.wake`: ends the wait of `next` from another task, with the `.wake`
  event. Send the news in a `std.Io.Queue`, then call it. Start the session with
  `.wake = true`. `zig build live` runs
  [a program that shows the output of a command](../../../examples/live.zig).

A fast wheel or drag sends many events. To keep up, handle all events that wait
before the next frame: call `session.next(.fromNanoseconds(0))` until it gives
`null`, as the two examples do.

Put this line in the root file of a program with a `Session`, so that you can read
the message of a panic:

```zig
pub const panic = stdx.Io.Terminal.panic;
```

```zig
const session: *stdx.Io.Terminal.Session = try .start(io, gpa, .{ .environ = init.environ_map });
defer session.stop();

var is_open = true;
while (is_open) {
    const area = try session.frame();
    area.print("q quits", .{});
    try session.render();

    // Wake 10 times each second, to move a spinner.
    const event = try session.next(.fromMilliseconds(100)) orelse continue;
    is_open = !(event == .key and event.key.is(.char('q')));
}
```

```zig
var screen: stdx.Io.Terminal.Screen = try .init(gpa, size);
defer screen.deinit(gpa);

// One frame: empty it, draw all of it, and write the changes.
screen.clear();
const header, const body = screen.area().splitRows(.{ .{ .fixed = 1 }, .fill });
header.print("stdx", .{ .bold = true });
try stdx.Io.Terminal.draw.writeBox(body, files, .{ .width = body.columns, .height = body.rows });
try screen.render(terminal);
```

### Colour

- [`setColourMode` and `getColourMode`](terminal.zig): `.auto`, `.always` or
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

- [`RawMode`](input/RawMode.zig): each key at once, with no echo.
- [`Input`](input/Input.zig): waits for keys, mouse actions and pasted text, with or
  without a time limit.
- [`Key` and `Modifiers`](input/input_parser.zig): a key with Shift, Alt, Ctrl and
  Super.
- [`Parser`](input/input_parser.zig): reads events from bytes, with no system calls.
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
    .text, .resize, .focus, .colour_scheme, .unknown, .wake => {},
};
```

## Design

The drawing functions write at the cursor, one line at a time. Thus they work in
a log and in a pipe, and need no screen of their own. They keep no buffer of the
screen, and they do not allocate.

The sets of characters follow the symbols of [ratatui](https://ratatui.rs). A
caller can give its own characters in a `Line`, a `Fill` or a `Spinner`.

Each function that writes takes a `std.Io.Terminal`, which holds its mode. The
mode of `std` follows `NO_COLOR` and `CLICOLOR_FORCE`. `detectMode` does the
same, and also obeys `setColourMode`.

A terminal without escape codes gets plain text. `copyToClipboard` returns an
error in its place, because the caller must know that nothing happened.

`RawMode` does not change the output, so `\n` still starts a new line. The
screen functions count rows and columns from 0.

`Parser` is pure, so tests can give it any bytes. `Input` adds the reads and the
time limit of the Escape key. Arrow keys also start with the Escape byte, so only
time tells them apart.

A `.resize` event comes only when you set `Input.resize` to a
`stdx.os.ResizeWatcher`, because it takes a signal for the whole process. A
`stdx.os.TerminalGuard` puts the terminal back when a signal or a crash ends the
program.

A full terminal interface does not belong in `stdx`. The parts to make one do.

## Limits

- A cell holds at most 14 bytes of one character. A longer one becomes a space.
- A `Screen` holds no links.
- A cell holds 14 bytes of one character. A longer joined emoji, such as a family
  of four, shows as its first parts.
- A terminal without mode 2027 shows a joined emoji as its parts, which can cover
  the cells after it.
- `textWidth` follows the common rules of grapheme clusters, not all of Unicode.
- Only the terminal can change the pointer. The terminal of Zed does not.
- A `TextField` has one line and no selection of text.
- Each item of a list or a row of a table takes one line.
- The message of a panic is lost with a `Session`, unless the root file declares
  `pub const panic = stdx.Io.Terminal.panic;`.
- A `Session` with `.interrupt_keys = .signals` does not draw again after Ctrl-Z.

- `draw.textWidth` uses short tables. A rare character or a joined emoji can get
  a wrong width, and the side of a box then moves.
- A box does not wrap text. It cuts a row that is too long.
- The width of a gradient text is in cells of one line. It does not wrap.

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
- A panic or `std.process.exit` does not run `defer`. `stdx.os.TerminalGuard`
  covers signals, crashes and panics, but not `std.process.exit`.
- The screen functions write nothing to the old Windows console.
- The tests compile for Windows and Linux, but did not run there.
