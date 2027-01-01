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

### Full screen

- [`Session`](Session.zig): raw mode, the alternate screen, resize and cleanup in one call.
- [`Screen`](screen/Screen.zig): a frame in memory, which writes only the cells that changed.
- [`Region`](screen/Region.zig): a rectangle of a screen, to print, fill and split.
- [`splitRows`](screen/Region.zig): panels one above the other, from a list of lengths.
- [`splitColumns`](screen/Region.zig): panels side by side, from a list of lengths.
- [`Length`](../../math/layout.zig): the size of one panel of a split.
- [`Rect`](screen/Region.zig): the place and size of a rectangle, as a sub-region takes.
- [`Point`](screen/Region.zig): one cell of a screen.
- [`Region.sub`](screen/Region.zig): a part of a region.
- [`Region.inset`](screen/Region.zig): a region with a margin removed.
- [`Region.printScaled`](screen/Region.zig): large text, in kitty.
- [`Size`](terminal.zig): rows and columns.
- [`Position`](terminal.zig): the row and column of the cursor.
- [`Theme`](Theme.zig): one set of styles, dark and light, with the settings of each part.
- [`panic`](terminal.zig): puts the terminal of a session back before the message of a panic.

Use a `Session` for a program that takes the full screen. Use a `Screen`
alone when you do the setup yourself. Each `draw` function also takes a
`Region` in the place of a terminal.

`Session.pause`, `unpause` and `runProgram` give the terminal to an editor or
a pager, and come back. `Session.wake` ends the wait of `next` from another
task, with the `.wake` event. Send the news in a `std.Io.Queue`, then call it.
Start the session with `.wake = true`. `Session.setTitle` and `notify` change
the title of the window, and show a notification.

`zig build gallery` shows [each widget](../../../examples/gallery.zig), on nine
pages.
`zig build demo` runs [a small program](../../../examples/tui.zig).
`zig build dashboard` runs [a dashboard](../../../examples/dashboard.zig) with
panels that the user resizes, a sortable table, a treemap and themes.
`zig build browse` runs [a file browser](../../../examples/browse.zig).
`zig build live` runs
[a program that shows the output of a command](../../../examples/live.zig).

### Widgets

- [`ListState`](widgets/controls/ListState.zig): the selected item of a list or a table, and where its view starts.
- [`draw.listRows`](widgets/layout/list.zig): the visible lines of a list, for items that are not plain text.
- [`Hits`](widgets/controls/hits.zig): which part the mouse is on.
- [`TextField`](widgets/controls/TextField.zig): one line of text that the user edits.
- [`TextView`](widgets/controls/TextView.zig): long text that wraps at words and scrolls.
- [`StyledText`](screen/StyledText.zig): text with more than one style, also from the colour codes of a program.
- [`Focus`](widgets/controls/focus.zig): which part gets the keys, with Tab, Shift-Tab and clicks.
- [`Tabs`](widgets/controls/Tabs.zig): a row of titles.
- [`Dialog`](widgets/controls/Dialog.zig): a question with buttons over the screen.
- [`Menu`](widgets/controls/Menu.zig): a list of actions at the pointer, such as for a right click.
- [`Splitter`](widgets/layout/Splitter.zig): a region in two parts, with a border that the user drags.
- [`DataTable`](widgets/controls/DataTable.zig): a table with a header, lines
  between the columns, sort, filter and a selected row that stays on its data.

Name each part for `Hits` as you draw it. A drag stays with the part where the
button went down. `Region.locate` finds the cell of a mouse click, and
`Region.centred` gives the place of a popup. `draw.writeList` and
`draw.writeTable` use a `ListState`. Set its `padding` to keep items in sight
around the selected one. For source code, a `TextView` has line numbers, a line
that stands out, and a sideways scroll with `.wrap = false`.

A terminal gives the right click to the program only with the mouse on. Many
terminals then show their own menu with Shift and a right click.

### Text

- [`writeStyled`](terminal.zig): text with a style.
- [`Span`](screen/StyledText.zig): one style for a part of a styled text.
- [`StyledText.appendAnsi`](screen/StyledText.zig): adds the output of a program with its colours.
- [`UnderlineStyle`](terminal.zig): straight, double, curly, dotted or dashed.
- [`Colour`](terminal.zig): the default, a basic, an indexed or a 24-bit colour.
- [`BasicColour`](terminal.zig): the 16 named colours.
- [`Rgb`](terminal.zig): a 24-bit colour.
- [`Style`](terminal.zig): the colours and the shapes of text.
- [`writeHyperlink`](terminal.zig): text that is a link.
- [`writeFileUri`](terminal.zig): the link of a file.
- [`writeWithoutEscapes`](escape/strip.zig): text without its colour and other codes.

For a curly or coloured underline, set `.underline_style` and
`.underline_colour` of a `Style`. For a link in a `Screen`, set `.link`. With
the mouse on, many terminals open a link only with Shift also down.

### Drawing

- [`draw.writeRule`](widgets/draw.zig): a line across the output, with an optional title.
- [`draw.writeBox`](widgets/draw.zig): a box around rows of text, all at once.
- [`draw.Box`](widgets/draw.zig): the same box, one row at a time.
- [`draw.writeList`](widgets/layout/list.zig): a list with one selected item.
- [`draw.writeTable`](widgets/layout/list.zig): a table with one selected row.
- [`draw.writeScrollbar`](widgets/controls/scrollbar.zig): the bar for a view of your own.
- [`draw.writeProgressBar`](widgets/draw.zig): a bar in steps of an eighth of a cell.
- [`draw.writeGradient`](widgets/draw.zig): text with a colour for each cell.
- [`draw.Gradient`](widgets/draw.zig): the colours of a gradient.
- [`draw.writeSparkline`](widgets/draw.zig): a chart in one line.
- [`draw.Spinner`](widgets/draw.zig): frames that show that work continues.
- [`draw.Line`](widgets/draw.zig): a set of characters for lines, which also has an ASCII form.
- [`draw.Fill`](widgets/draw.zig): a set of characters for bars, which also has an ASCII form.
- [`draw.writeRepeated`](widgets/draw.zig): one text many times, for parts of your own.
- [`draw.textWidth`](screen/glyph.zig): the number of cells of a text.

### Reports

These write lines at the cursor, so they work in a pipe. They also draw in a
`Region`. Text from outside the program shows with each control character
replaced.

- [`draw.Columns`](widgets/layout/columns.zig): rows that line up, one at a time.
- [`draw.fitWidths`](widgets/layout/columns.zig): widths that fit a space, with
  columns that go away first.
- [`draw.writeBars`](widgets/charts/bars.zig): ranked bars with labels and values.
- [`draw.Tree`](widgets/layout/tree.zig): the guides before each node of a tree.
- [`draw.writeFields`](widgets/text/fields.zig): names and values in two columns.
- [`draw.LiveLine`](widgets/live/LiveLine.zig): one line that changes in place.
- [`draw.truncate`](widgets/text/safe.zig): a text cut at its start, middle or end.
- [`writeSafe`](widgets/text/safe.zig): text that cannot send a code.
- [`Lines`](screen/wrap.zig): a text cut into lines, with a hanging indent.
- [`Screen.writeLines`](screen/Screen.zig): a screen as styled lines, for a
  report that uses `writeTable` or another widget of a region.

### Charts

- [`draw.writeMeter` and `draw.writeStackedMeter`](widgets/charts/meter.zig): a
  row of small marks for a load, in one or more parts.
- [`draw.writeTreemap`](widgets/charts/treemap.zig): coloured tiles whose areas
  show values, with items inside items.
- [`draw.writeBanner`](widgets/text/banner.zig): large block letters for a title.

- [`draw.writeDivergingBar`](widgets/charts/diverging.zig): a change to the left
  or the right of a centre line.
- [`draw.bin` and `draw.writeHistogram`](widgets/charts/histogram.zig): counts of
  samples in equal ranges.

### Keys, choices and live output

- [`Binding` and `findAction`](widgets/controls/keys.zig): keys as data.
- [`draw.writeHints` and `draw.writeKeyHelp`](widgets/controls/keys.zig): the help
  of those keys.
- [`Choices`](widgets/controls/Choices.zig): check boxes and radio buttons.
- [`Filter`](widgets/controls/Filter.zig): a list with a filter line.
- [`TextField`](widgets/controls/TextField.zig) draws a password with `.mask`,
  completes with `.suggestions` and shows a `.message` below.
- [`checks`](widgets/controls/checks.zig): checks of an email address, a number
  and a required value.
- [`CodeField`](widgets/controls/CodeField.zig): one box for each character of a
  one-time password.
- [`draw.InlineView`](widgets/live/InlineView.zig): a few rows that change in
  place at the cursor, with finished lines above. It needs no `Session`.

For a question with the arrow keys and no full screen, use
[`stdx.Io.select` and `stdx.Io.selectMany`](../select.zig).

### Graphs

- [`graph`](widgets/graph/graph.zig): node graphs and flowcharts, laid out in layers.
- [`graph.View`](widgets/graph/View.zig): select, pan, zoom and edit a graph with keys
  and the mouse, with a box of controls, a map and a view only mode.
- [`graph.Zoom`](widgets/graph/zoom.zig): the zoom levels of a view.

### Line and column charts

- [`draw.writeLineChart`](widgets/charts/line_chart.zig): line and scatter charts with axes and a legend.
- [`draw.writeColumnChart`](widgets/charts/column_chart.zig): vertical bars from zero.
- [`draw.Dots`](widgets/charts/dots.zig): a canvas of Braille dots.

### Code and diffs

- [`CodeBlock`](widgets/text/CodeBlock.zig): source code with colours, line numbers and marked lines.
- [`highlight`](widgets/text/highlight.zig): the tokens of a line of Zig or JSON.
- [`DiffView`](widgets/text/DiffView.zig): a diff in one column or side by side.
- [`diff`](widgets/text/diff.zig): the difference between two texts, or a unified diff read from text.
- [`Scroller`](widgets/text/Scroller.zig): the position of a view of rows.

### Forms and trees

- [`Form`](widgets/controls/Form.zig): labelled fields with checks, submit and cancel.
- [`Button`](widgets/controls/Button.zig): a button for Enter, Space or a click.
- [`Toggle`](widgets/controls/Toggle.zig): an on and off switch, with a track
  and a knob.
- [`Selection`](widgets/controls/Selection.zig): text that the user selects with
  the mouse, in any part of a screen. A program that reads the mouse stops the
  selection of the terminal, and this gives it back.
- [`Slider`](widgets/controls/Slider.zig): a number on a track.
- [`NumberStepper`](widgets/controls/NumberStepper.zig): a whole number that goes up and down.
- [`Select`](widgets/controls/Select.zig): a dropdown.
- [`TreeView`](widgets/controls/TreeView.zig): a tree that opens and closes.

### Terminal panel

- [`TerminalPane`](widgets/embed/TerminalPane.zig): a shell or a command in a panel.
- [`TerminalView`](widgets/embed/TerminalView.zig): draws an emulator, with its history.
- [`Emulator`](widgets/embed/Emulator.zig): a terminal in memory, for the output of a program.

Use a `TerminalPane` for a program that the user works with. It needs
[`stdx.os.Pty`](../../os/Pty.zig), which works on macOS and Linux. Use an
`Emulator` alone to show the output of a command that you already run. Set its
`input` to `.piped`. No code of the program reaches the real terminal.

`zig build shell` runs
[two panels](../../../examples/shell.zig), each with a program.

### Live and dashboard

- [`Toasts`](widgets/live/Toasts.zig): short messages in a corner, which expire.
- [`LogView`](widgets/live/LogView.zig): the last lines of a log, with filters.
- [`Progress`](widgets/live/Progress.zig): a tree of jobs that any thread can change.
- [`draw.Ring`](widgets/live/rings.zig): a large ring spinner.
- [`draw.LinearSpinner` and `draw.BarSpinner`](widgets/live/motion.zig): a window that moves, and a wide bar.
- [`draw.spinners`](widgets/live/presets.zig): more frames of one cell.
- [`draw.writeStat` and `draw.writeGauge`](widgets/live/stats.zig): the tiles of a dashboard.
- [`draw.grid` and `draw.panel`](widgets/live/panels.zig): equal tiles, and a border with a title.

### Colour

- [`setColourMode`](terminal.zig): `.auto`, `.always` or `.never`, for the whole program.
- [`getColourMode`](terminal.zig): the mode of the program.
- [`ColourMode`](terminal.zig): the type of these three choices.
- [`detectMode`](terminal.zig): the mode of a file, to make a `std.Io.Terminal`.
- [`ColourDepth`](escape/colour_depth.zig): how many colours a terminal shows.

A `Session` with the environment writes the nearest colour that the terminal
shows. `Theme.fromPalette` makes a theme from your colours, and
`Theme.Palette.parse` reads them from hex text. `Theme.check` finds a part
that is hard to read.

### Screen codes

- [`moveCursor`](terminal.zig): puts the cursor at a cell.
- [`moveCursorBy`](terminal.zig): moves the cursor from where it is.
- [`Direction`](terminal.zig): up, down, left or right.
- [`Area`](terminal.zig): what a clear removes.
- [`hideCursor`](terminal.zig): hides the cursor.
- [`showCursor`](terminal.zig): shows it again.
- [`clear`](terminal.zig): removes the screen or a line, all of it or from the cursor.
- [`enterAlternateScreen`](terminal.zig): changes to a second screen, so that the text of the user stays.
- [`leaveAlternateScreen`](terminal.zig): goes back to the first screen.
- [`setPointer`](terminal.zig): changes the shape of the mouse pointer.
- [`Pointer`](escape/pointer.zig): the shapes, such as a hand above a button.

With a `Screen`, set its `pointer` field in each frame. With `.hover = true`, a
`Session` also gives `.move` events. A terminal without OSC 22 keeps its usual
shape, so show the hover in the cells too.

### Input

- [`RawMode`](input/RawMode.zig): each key at once, with no echo.
- [`Input`](input/Input.zig): waits for events, with or without a time limit.
- [`Event`](input/input_parser.zig): a key, a mouse action, a paste or a report.
- [`Key`](input/input_parser.zig): a key with its modifiers.
- [`Modifiers`](input/input_parser.zig): Shift, Alt, Ctrl and Super.
- [`Parser`](input/input_parser.zig): reads events from bytes, with no system calls.
- [`enableMouse`](terminal.zig): asks for mouse buttons, drags and the wheel.
- [`disableMouse`](terminal.zig): stops these reports.
- [`enableMouseMotion`](terminal.zig): asks also for a pointer with no button down.
- [`disableMouseMotion`](terminal.zig): stops only these motion reports.
- [`enablePaste`](terminal.zig): makes pasted text differ from keys.
- [`disablePaste`](terminal.zig): stops the marks around pasted text.
- [`enableExtendedKeys`](terminal.zig): the kitty keyboard protocol, for Super and keys that look the same.
- [`disableExtendedKeys`](terminal.zig): puts the keys back.
- [`enableFeature`](terminal.zig): asks for a feature.
- [`disableFeature`](terminal.zig): stops it.
- [`Mouse`](input/input_parser.zig): the button, action and cell of a mouse event.
- [`Code`](input/input_parser.zig): which key it is.
- [`ColourScheme`](input/input_parser.zig): light or dark, from a report.
- [`Parsed`](input/input_parser.zig): an event and the number of bytes that it used.
- [`Input.nextTimeout`](input/Input.zig): waits for an event with a time limit.
- [`Feature`](escape/feature.zig): focus events, light or dark reports, resize reports and grapheme clusters.

A fast wheel or drag sends many events. To keep up, handle all events that wait
before the next frame. Call `session.next(.fromNanoseconds(0))` until it gives
`null`. A `Session` asks for resize reports and grapheme clusters itself, and
for the other features with `.focus` and `.colour_scheme`.

### System

- [`copyToClipboard`](terminal.zig): asks the terminal to copy some bytes.
- [`requestClipboard`](terminal.zig): asks the terminal for the text of the
  clipboard. It comes as `.text` events, as a paste does.
- [`windowSize`](terminal.zig): the rows and columns, or `null`.
- [`windowSizeOr`](terminal.zig): the same, with a size for a pipe.
- [`setTitle`](terminal.zig): changes the title of the window.
- [`notify`](terminal.zig): asks the terminal to show a notification.
- [`Capabilities`](escape/Capabilities.zig): what the terminal can do.
- [`Notifications`](escape/Capabilities.zig): which notification code the terminal reads.

A `Session` guesses the capabilities from the environment, then asks the
terminal. It waits at most `query_timeout`. A terminal that does not answer
keeps the guess.

## Example

A program that takes the full screen, with a spinner that can move while the user
presses no key:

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

Put this line in the root file of a program with a `Session`, so that you can read
the message of a panic:

```zig
pub const panic = stdx.Io.Terminal.panic;
```

A `Screen` without a `Session`:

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

Styles and links at the cursor:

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
- `Input.resize` and `Input.wake_flag`: `null`.
- `setColourMode`: `.auto`.
- `Size.standard`: 24 rows of 80 columns. A `Session` uses it when the system gives no size.
- `Style`: the colours of the terminal, no shapes and no link.
- `Capabilities`: all colours, and OSC 9 notifications, before the guess and the answers.
- `Screen.colour_depth`: all colours. `Screen.styled_underlines`: `true`.

Drawing:

- `Line` of a box: `.rounded`. `Line` of a rule: `.light`.
- `padding` of a box: 1 cell.
- `fill` of a progress bar: `.blocks`, with no percentage.
- `levels` of a sparkline: `.blocks`. Its `max`: the largest value.
- `marker` of a list: empty.
- `selected_style` of a list, a table, a dialog and a menu: bold black on cyan.
- `gap` of a table and of tabs: 1 cell.
- `header_style` of a table: bold with an underline.

Widgets:

- `ListState.padding`: 0 lines.
- `Emulator.Options`: `scrollback_max` is 2000 rows and `input` is `.terminal`.
- `TerminalPane.Options`: `size` is 24 by 80 before the first draw, `scrollback_max`
  is 2000 rows, `cwd` and `session` are `null`.
- `stdx.os.Pty.Options.term`: `xterm-256color`. It also sets `COLORTERM` to `truecolor`.
- `TerminalView.DrawOptions`: `focused` is `true`. The wheel moves 3 rows.
- `TextView.DrawOptions`: `wrap` is `true`, `tab_width` is 4 cells, and a scrollbar shows.
- `TextView.wheel_lines`: 1 line.
- `Splitter`: two columns, at 50 percent, with at least 3 cells in each part.
- `DataTable`: sorted by the first column, smallest first. Its
  `DrawOptions.selected_style`: bold black on cyan, and no stripes.
- `draw.MeterOptions`: the mark `▪`, `warn` 0.7, `critical` 0.9, and `.value` tone.
- `draw.TreemapOptions.depth`: 2 levels.
- `Dialog.DrawOptions.width`: 48 cells. Its `buttons`: one `OK` button.
- `Theme.fromPalette`: `muted` mixes 0.3 and `border` 0.55 of the background into the text colour.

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

A `.resize` event comes from a `stdx.os.ResizeWatcher` that you put in
`Input.resize`, or from a terminal that has the `.resize_reports` feature. The
watcher is optional, because it takes a signal for the whole process. A
`stdx.os.TerminalGuard` puts the terminal back when a signal or a crash ends the
program.

A full terminal interface does not belong in `stdx`. The parts to make one do.

## The clipboard

`session.copyToClipboard` writes to it, and `session.requestClipboard` asks for
its text. Both use OSC 52, which also works through SSH.

```zig
try session.requestClipboard();
switch (try session.next(null) orelse return) {
    .text => |text| field.insert(text),
    else => {},
}
```

The call does not wait, and the terminal can send other events first. A program
cannot tell this text from a paste. An answer that stops for
`Input.clipboard_timeout`, 1 second, is dropped.

## Large text

`region.printScaled` writes text that is 2 to 7 times larger:

```zig
_ = area.printScaled("Build failed", 2, .{ .bold = true });
```

A `Session` asks the terminal if it can, and sets `Screen.text_scaling`. Without
it, the text has the usual size, so plan the layout for both. A write over any
cell of a large character removes all of it.

## Limits

- An `Emulator` does not change its lines when the width changes. A side has at
  most 1024 cells.
- An `Emulator` drops links, the clipboard codes, images and sounds of a program.
- A `TerminalPane` has no text selection of its own. The text of a paste goes in parts.
- Mouse and key codes follow `xterm`. The kitty keyboard protocol is not there.
- A cell holds at most 14 bytes of one character. A longer one is cut between code
  points, so a family of four shows as its first parts.
- A `Screen` holds at most 1024 links, of 64 KiB together. A link that has no room
  does not show.
- A screen has at most 262,144 cells.
- A `DataTable` has at most 16 columns. A treemap has at most 64 items in one level.
- A table has at most 32 columns, a `Tabs` 16 titles, and a `Dialog` 8 buttons.
  More fail an assertion.
- `Hits` keeps at most 64 parts.
- `copyToClipboard` takes at most 74,994 bytes.
- `Session.setTitle` cuts a title after 128 bytes.
- An escape code from the terminal has at most 32 bytes.
- A terminal without mode 2027 shows a joined emoji as its parts, which can cover
  the cells after it.
- `textWidth` follows the common rules of grapheme clusters, not all of Unicode.
  Its tables are short. A rare character can get a wrong width, and the side of a
  box then moves.
- Only the terminal can change the pointer. The terminal of Zed does not.
- A `TextField` has one line and no selection of text.
- Each item of a list or a row of a table takes one line.
- A box does not wrap text. It cuts a row that is too long.
- The width of a gradient text is in cells of one line. It does not wrap.
- `writeStyled` and `writeHyperlink` do not remove escape codes from your text.
- The old Windows console shows the basic foreground colour, bold or dim only, and
  no links. The screen functions write nothing to it.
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
