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

Use `std.Io.Terminal` alone when the 16 basic colours and bold are enough.

## What is in it

### Full screen

- [`Session`](../Session.zig): raw mode, the alternate screen, resize and cleanup in one call.
- [`Screen`](../screen/Screen.zig): a frame in memory, which writes only the cells that changed.
- [`Region`](../screen/Region.zig): a rectangle of a screen, to print, fill and split.
- [`splitRows`](../screen/Region.zig): panels one above the other, from a list of lengths.
- [`splitColumns`](../screen/Region.zig): panels side by side, from a list of lengths.
- [`Length`](../../../math/layout.zig): the size of one panel of a split.
- [`Rect`](../screen/Region.zig): the place and size of a rectangle, as a sub-region takes.
- [`Point`](../screen/Region.zig): one cell of a screen.
- [`Region.sub`](../screen/Region.zig): a part of a region.
- [`Region.inset`](../screen/Region.zig): a region with a margin removed.
- [`Region.printScaled`](../screen/Region.zig): large text, in kitty.
- [`Size`](../terminal.zig): rows and columns.
- [`Position`](../terminal.zig): the row and column of the cursor.
- [`Theme`](../Theme.zig): one set of styles, dark and light, with the settings of each part.
- [`panic`](../terminal.zig): puts the terminal of a session back before the message of a panic.

Use a `Session` for a program that takes the full screen. Use a `Screen`
alone when you do the setup yourself. Each `draw` function also takes a
`Region` in the place of a terminal.

`Session.pause`, `unpause` and `runProgram` give the terminal to an editor or
a pager, and come back. `Session.wake` ends the wait of `next` from another
task, with the `.wake` event. Send the news in a `std.Io.Queue`, then call it.
Start the session with `.wake = true`. `Session.setTitle` and `notify` change
the title of the window, and show a notification.

`zig build demo` runs [a small program](../../../../examples/tui.zig).

### Text

- [`writeStyled`](../terminal.zig): text with a style.
- [`Span`](../screen/StyledText.zig): one style for a part of a styled text.
- [`StyledText.appendAnsi`](../screen/StyledText.zig): adds the output of a program with its colours.
- [`UnderlineStyle`](../terminal.zig): straight, double, curly, dotted or dashed.
- [`Colour`](../terminal.zig): the default, a basic, an indexed or a 24-bit colour.
- [`BasicColour`](../terminal.zig): the 16 named colours.
- [`Rgb`](../terminal.zig): a 24-bit colour.
- [`Style`](../terminal.zig): the colours and the shapes of text.
- [`writeHyperlink`](../terminal.zig): text that is a link.
- [`writeFileUri`](../terminal.zig): the link of a file.
- [`writeWithoutEscapes`](../escape/strip.zig): text without its colour and other codes.

For a curly or coloured underline, set `.underline_style` and
`.underline_colour` of a `Style`. For a link in a `Screen`, set `.link`. With
the mouse on, many terminals open a link only with Shift also down.

### Widgets

The drawing functions, controls, charts, graphs and the terminal panel have
their own page: [widgets](../widgets/docs/widgets.md).

### Colour

- [`setColourMode`](../terminal.zig): `.auto`, `.always` or `.never`, for the whole program.
- [`getColourMode`](../terminal.zig): the mode of the program.
- [`ColourMode`](../terminal.zig): the type of these three choices.
- [`detectMode`](../terminal.zig): the mode of a file, to make a `std.Io.Terminal`.
- [`ColourDepth`](../escape/colour_depth.zig): how many colours a terminal shows.

A `Session` with the environment writes the nearest colour that the terminal
shows. `Theme.fromPalette` makes a theme from your colours, and
`Theme.Palette.parse` reads them from hex text. `Theme.check` finds a part
that is hard to read.

### Screen codes

- [`moveCursor`](../terminal.zig): puts the cursor at a cell.
- [`moveCursorBy`](../terminal.zig): moves the cursor from where it is.
- [`Direction`](../terminal.zig): up, down, left or right.
- [`Area`](../terminal.zig): what a clear removes.
- [`hideCursor`](../terminal.zig): hides the cursor.
- [`showCursor`](../terminal.zig): shows it again.
- [`clear`](../terminal.zig): removes the screen or a line, all of it or from the cursor.
- [`enterAlternateScreen`](../terminal.zig): changes to a second screen, so that the text of the user stays.
- [`leaveAlternateScreen`](../terminal.zig): goes back to the first screen.
- [`setPointer`](../terminal.zig): changes the shape of the mouse pointer.
- [`Pointer`](../escape/pointer.zig): the shapes, such as a hand above a button.

With a `Screen`, set its `pointer` field in each frame. With `.hover = true`, a
`Session` also gives `.move` events. A terminal without OSC 22 keeps its usual
shape, so show the hover in the cells too.

### Input

- [`RawMode`](../input/RawMode.zig): each key at once, with no echo.
- [`Input`](../input/Input.zig): waits for events, with or without a time limit.
- [`Event`](../input/input_parser.zig): a key, a mouse action, a paste or a report.
- [`Key`](../input/input_parser.zig): a key with its modifiers.
- [`Modifiers`](../input/input_parser.zig): Shift, Alt, Ctrl and Super.
- [`Parser`](../input/input_parser.zig): reads events from bytes, with no system calls.
- [`enableMouse`](../terminal.zig): asks for mouse buttons, drags and the wheel.
- [`disableMouse`](../terminal.zig): stops these reports.
- [`enableMouseMotion`](../terminal.zig): asks also for a pointer with no button down.
- [`disableMouseMotion`](../terminal.zig): stops only these motion reports.
- [`enablePaste`](../terminal.zig): makes pasted text differ from keys.
- [`disablePaste`](../terminal.zig): stops the marks around pasted text.
- [`enableExtendedKeys`](../terminal.zig): the kitty keyboard protocol, for Super and keys that look the same.
- [`disableExtendedKeys`](../terminal.zig): puts the keys back.
- [`enableFeature`](../terminal.zig): asks for a feature.
- [`disableFeature`](../terminal.zig): stops it.
- [`Mouse`](../input/input_parser.zig): the button, action and cell of a mouse event.
- [`Code`](../input/input_parser.zig): which key it is.
- [`ColourScheme`](../input/input_parser.zig): light or dark, from a report.
- [`Parsed`](../input/input_parser.zig): an event and the number of bytes that it used.
- [`Input.nextTimeout`](../input/Input.zig): waits for an event with a time limit.
- [`Feature`](../escape/feature.zig): focus events, light or dark reports, resize reports and grapheme clusters.

A fast wheel or drag sends many events. To keep up, handle all events that wait
before the next frame. Call `session.next(.fromNanoseconds(0))` until it gives
`null`. A `Session` asks for resize reports and grapheme clusters itself, and
for the other features with `.focus` and `.colour_scheme`.

### System

- [`copyToClipboard`](../terminal.zig): asks the terminal to copy some bytes.
- [`requestClipboard`](../terminal.zig): asks the terminal for the text of the
  clipboard. It comes as `.text` events, as a paste does.
- [`windowSize`](../terminal.zig): the rows and columns, or `null`.
- [`windowSizeOr`](../terminal.zig): the same, with a size for a pipe.
- [`setTitle`](../terminal.zig): changes the title of the window.
- [`notify`](../terminal.zig): asks the terminal to show a notification.
- [`Capabilities`](../escape/Capabilities.zig): what the terminal can do.
- [`Notifications`](../escape/Capabilities.zig): which notification code the terminal reads.

A `Session` guesses the capabilities from the environment, then asks the
terminal. It waits at most `query_timeout`. A terminal that does not answer
keeps the guess.

## Defaults

Change each default with the argument or the field that has the same name.

`Session.Options`, the third argument of `Session.start`:

- `mouse`, `hover`, `extended_keys`, `focus`, `colour_scheme` and `wake`: `false`.
- `paste` and `graphemes`: `true`.
- `environ` and `colour_depth`: `null`. Without both, the session gives all colours.
- `query_timeout`: 200 milliseconds.
- `interrupt_keys`: `.bytes`, so the program reads Ctrl-C. `RawMode.Options` has the same default.
- `input`: standard input. `output`: standard output.

Input and the terminal:

- `Input.escape_timeout`: 50 milliseconds.
- `Input.clipboard_timeout`: 1 second.
- `Input.resize` and `Input.wake_flag`: `null`.
- `setColourMode`: `.auto`.
- `Size.standard`: 24 rows of 80 columns. A `Session` uses it when the system gives no size.
- `Style`: the colours of the terminal, no shapes and no link.
- `Capabilities`: all colours, and OSC 9 notifications, before the guess and the answers.
- `Screen.colour_depth`: all colours. `Screen.styled_underlines`: `true`.
  `Screen.text_scaling`: `false`.
- `Theme.fromPalette`: `muted` mixes 0.3 and `border` 0.55 of the background into the text colour.

The defaults of the widgets are in [widgets](../widgets/docs/widgets.md).

## Configuration

The module has no `config.zon` key and no build option. You configure it in code.

| Setting | Effect |
| --- | --- |
| `setColourMode` | `.auto`, `.always` or `.never`. It changes `detectMode` and `stdx.log`. It does not change `std`. |
| `NO_COLOR`, `CLICOLOR_FORCE` | Environment variables. In `.auto`, `detectMode` obeys them. |
| `COLORTERM`, `TERM_PROGRAM`, `TERM` | A `Session` with `environ` reads them to guess the colours and abilities. |
| `pub const panic = stdx.Io.Terminal.panic;` | In the root file. A panic then puts the terminal of a session back. |

## Behaviour

Allocation and ownership:

- The `draw` functions that write lines keep no buffer of the screen.
- `Session.start` allocates the session and its screen with `gpa`. `stop` frees them.
- `Screen.init` allocates two grids of cells. `deinit` frees them.
- `Input` and `TextField` use a buffer of the caller.
- A slice in an event points into the input. Use it before the next read.

Threads:

- `setColourMode`, `getColourMode` and `Session.wake` work from any thread.
- The other parts have no lock. Use each value from one task at a time.
- A process can have only one `Session` at a time.

Platforms:

- `RawMode` works on POSIX systems and Windows.
- `windowSize` gives `null` on WASI.
- The old Windows console reads no escape codes. The screen functions write
  nothing to it, and `Screen.render` returns `error.NotSupported`.
- A terminal without escape codes gets plain text.

Assertions:

- `Input.init` asserts a buffer of at least `Input.buffer_len_min` bytes.
- `Session.wake` asserts the `.wake` option.

Cost:

- `Screen.render` writes only the cells that changed. Give its writer a buffer of 64 KiB or more.
- A `Session` with `wake` looks for news 50 times each second while no key comes.
- `Input` with `resize` looks at the window size 10 times each second while no key comes.

### The clipboard

`session.copyToClipboard` writes to it, and `session.requestClipboard` asks for
its text. Both use OSC 52, which also works through SSH.

The call does not wait, and the terminal can send other events first. A program
cannot tell this text from a paste. An answer that stops for
`Input.clipboard_timeout`, 1 second, is dropped.

### Large text

`Region.printScaled` writes text that is 2 to 7 times larger.

A `Session` asks the terminal if it can, and sets `Screen.text_scaling`. Without
it, the text has the usual size, so plan the layout for both. A write over any
cell of a large character removes all of it.

## Design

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

A `.resize` event comes from a `stdx.os.ResizeWatcher` that you put in
`Input.resize`, or from a terminal that has the `.resize_reports` feature. The
watcher is optional, because it takes a signal for the whole process. A
`stdx.os.TerminalGuard` puts the terminal back when a signal or a crash ends the
program.

A full terminal interface does not belong in `stdx`. The parts to make one do.

## Limits

- Mouse and key codes follow `xterm`.
- A cell holds at most 14 bytes of one character. A longer one is cut between code
  points, so a family of four shows as its first parts.
- A `Screen` holds at most 1024 links, of 64 KiB together. A link that has no room
  does not show.
- A screen has at most 262,144 cells.
- `copyToClipboard` takes at most 74,994 bytes.
- `Session.setTitle` cuts a title after 128 bytes.
- An escape code from the terminal has at most 32 bytes.
- A terminal without mode 2027 shows a joined emoji as its parts, which can cover
  the cells after it.
- `textWidth` follows the common rules of grapheme clusters, not all of Unicode.
  Its tables are short. A rare character can get a wrong width, and the side of a
  box then moves.
- Only the terminal can change the pointer. The terminal of Zed does not.
- `writeStyled` and `writeHyperlink` do not remove escape codes from your text.
- The old Windows console shows the basic foreground colour, bold or dim only, and
  no links.
- A terminal can refuse to give the clipboard, or ask the user first. Then
  `requestClipboard` gets no answer.
- Large text works in a terminal with the text size code of kitty, which is
  kitty 0.40 or later. Other terminals show the usual size.
- Without extended keys, Ctrl-I is Tab, Ctrl-M is Enter, and Super does not come.
- The system and the terminal take many shortcuts with Super.
- With an `Io` that cannot wait with a time limit, an escape code must come in
  one read. On Windows, `Input` waits for the console itself.
- On Windows, `RawMode` makes the console read output as UTF-8. Without it, the
  console can show other characters for non-ASCII output.
- A panic or `std.process.exit` does not run `defer`. `stdx.os.TerminalGuard`
  covers signals and crashes. It covers a panic only when the root file declares
  `pub const panic = stdx.Io.Terminal.panic;`. It does not cover
  `std.process.exit`.
- A `Session` with `.interrupt_keys = .signals` does not draw again after Ctrl-Z.
- The tests compile for Windows and Linux, but did not run there.
