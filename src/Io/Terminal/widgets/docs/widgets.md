# stdx.Io.Terminal widgets

The drawing functions, controls, charts, graphs and the terminal panel of
`stdx.Io.Terminal`. The parts for the terminal itself are in [terminal](../../docs/terminal.md).

## When to use it

- You want lines, boxes, lists, tables or charts in a report or a pipe.
- You want controls for a full screen program: fields, menus, forms and dialogs.
- You want to show a diff, source code, a graph or a log.
- You want a shell or the output of a command in a panel.

For one question with the arrow keys, `stdx.Io.select` is enough.

## What is in it

### Controls

- [`ListState`](../controls/ListState.zig): the selected item of a list or a table, and where its view starts.
- [`draw.listRows`](../layout/list.zig): the visible lines of a list, for items that are not plain text.
- [`Hits`](../controls/hits.zig): which part the mouse is on.
- [`TextField`](../controls/TextField.zig): one line of text that the user edits.
- [`TextView`](../controls/TextView.zig): long text that wraps at words and scrolls.
- [`StyledText`](../../screen/StyledText.zig): text with more than one style, also from the colour codes of a program.
- [`Focus`](../controls/focus.zig): which part gets the keys, with Tab, Shift-Tab and clicks.
- [`Tabs`](../controls/Tabs.zig): a row of titles.
- [`Dialog`](../controls/Dialog.zig): a question with buttons over the screen.
- [`Menu`](../controls/Menu.zig): a list of actions at the pointer, such as for a right click.
- [`Splitter`](../layout/Splitter.zig): a region in two parts, with a border that the user drags.
- [`DataTable`](../controls/DataTable.zig): a table with a header, lines
  between the columns, sort, filter and a selected row that stays on its data.

Name each part for `Hits` as you draw it. A drag stays with the part where the
button went down. `Region.locate` finds the cell of a mouse click, and
`Region.centred` gives the place of a popup. `draw.writeList` and
`draw.writeTable` use a `ListState`. Set its `padding` to keep items in sight
around the selected one. For source code, a `TextView` has line numbers, a line
that stands out, and a sideways scroll with `.wrap = false`.

A terminal gives the right click to the program only with the mouse on. Many
terminals then show their own menu with Shift and a right click.

### Drawing

- [`draw.writeRule`](../draw.zig): a line across the output, with an optional title.
- [`draw.writeBox`](../draw.zig): a box around rows of text, all at once.
- [`draw.Box`](../draw.zig): the same box, one row at a time.
- [`draw.writeList`](../layout/list.zig): a list with one selected item.
- [`draw.writeTable`](../layout/list.zig): a table with one selected row.
- [`draw.writeScrollbar`](../controls/scrollbar.zig): the bar for a view of your own.
- [`draw.writeProgressBar`](../draw.zig): a bar in steps of an eighth of a cell.
- [`draw.writeGradient`](../draw.zig): text with a colour for each cell.
- [`draw.Gradient`](../draw.zig): the colours of a gradient.
- [`draw.writeSparkline`](../draw.zig): a chart in one line.
- [`draw.Spinner`](../draw.zig): frames that show that work continues.
- [`draw.Line`](../draw.zig): a set of characters for lines, which also has an ASCII form.
- [`draw.Fill`](../draw.zig): a set of characters for bars, which also has an ASCII form.
- [`draw.writeRepeated`](../draw.zig): one text many times, for parts of your own.
- [`draw.textWidth`](../../screen/glyph.zig): the number of cells of a text.

### Reports

These write lines at the cursor, so they work in a pipe. They also draw in a
`Region`. Text from outside the program shows with each control character
replaced.

- [`draw.Columns`](../layout/columns.zig): rows that line up, one at a time.
- [`draw.fitWidths`](../layout/columns.zig): widths that fit a space, with
  columns that go away first.
- [`draw.writeBars`](../charts/bars.zig): ranked bars with labels and values.
- [`draw.Tree`](../layout/tree.zig): the guides before each node of a tree.
- [`draw.writeFields`](../text/fields.zig): names and values in two columns.
- [`draw.LiveLine`](../live/LiveLine.zig): one line that changes in place.
- [`draw.truncate`](../text/safe.zig): a text cut at its start, middle or end.
- [`writeSafe`](../text/safe.zig): text that cannot send a code.
- [`Lines`](../../screen/wrap.zig): a text cut into lines, with a hanging indent.
- [`Screen.writeLines`](../../screen/Screen.zig): a screen as styled lines, for a
  report that uses `writeTable` or another widget of a region.

### Charts

- [`draw.writeMeter` and `draw.writeStackedMeter`](../charts/meter.zig): a
  row of small marks for a load, in one or more parts.
- [`draw.writeTreemap`](../charts/treemap.zig): coloured tiles whose areas
  show values, with items inside items.
- [`draw.writeBanner`](../text/banner.zig): large block letters for a title.

- [`draw.writeDivergingBar`](../charts/diverging.zig): a change to the left
  or the right of a centre line.
- [`draw.bin` and `draw.writeHistogram`](../charts/histogram.zig): counts of
  samples in equal ranges.

### Keys, choices and live output

- [`Binding` and `findAction`](../controls/keys.zig): keys as data.
- [`draw.writeHints` and `draw.writeKeyHelp`](../controls/keys.zig): the help
  of those keys.
- [`Choices`](../controls/Choices.zig): check boxes and radio buttons.
- [`Filter`](../controls/Filter.zig): a list with a filter line.
- [`TextField`](../controls/TextField.zig) draws a password with `.mask`,
  completes with `.suggestions` and shows a `.message` below.
- [`checks`](../controls/checks.zig): checks of an email address, a number
  and a required value.
- [`CodeField`](../controls/CodeField.zig): one box for each character of a
  one-time password.
- [`draw.InlineView`](../live/InlineView.zig): a few rows that change in
  place at the cursor, with finished lines above. It needs no `Session`.

For a question with the arrow keys and no full screen, use
[`stdx.Io.select` and `stdx.Io.selectMany`](../../../select.zig).

### Graphs

- [`graph`](../graph/graph.zig): node graphs and flowcharts, laid out in layers.
- [`graph.View`](../graph/View.zig): select, pan, zoom and edit a graph with keys
  and the mouse, with a box of controls, a map and a view only mode.
- [`graph.Zoom`](../graph/zoom.zig): the zoom levels of a view.

### Line and column charts

- [`draw.writeLineChart`](../charts/line_chart.zig): line and scatter charts with axes and a legend.
- [`draw.writeColumnChart`](../charts/column_chart.zig): vertical bars from zero.
- [`draw.Dots`](../charts/dots.zig): a canvas of Braille dots.

### Code and diffs

- [`CodeBlock`](../text/CodeBlock.zig): source code with colours, line numbers and marked lines.
- [`highlight`](../text/highlight.zig): the tokens of a line of Zig or JSON.
- [`DiffView`](../text/DiffView.zig): a diff in one column or side by side.
- [`diff`](../text/diff.zig): the difference between two texts, or a unified diff read from text.
- [`Scroller`](../text/Scroller.zig): the position of a view of rows.

### Forms and trees

- [`Form`](../controls/Form.zig): labelled fields with checks, submit and cancel.
- [`Button`](../controls/Button.zig): a button for Enter, Space or a click.
- [`Toggle`](../controls/Toggle.zig): an on and off switch, with a track
  and a knob.
- [`Selection`](../controls/Selection.zig): text that the user selects with
  the mouse, in any part of a screen. A program that reads the mouse stops the
  selection of the terminal, and this gives it back.
- [`Slider`](../controls/Slider.zig): a number on a track.
- [`NumberStepper`](../controls/NumberStepper.zig): a whole number that goes up and down.
- [`Select`](../controls/Select.zig): a dropdown.
- [`TreeView`](../controls/TreeView.zig): a tree that opens and closes.

### Terminal panel

- [`TerminalPane`](../embed/TerminalPane.zig): a shell or a command in a panel.
- [`TerminalView`](../embed/TerminalView.zig): draws an emulator, with its history.
- [`Emulator`](../embed/Emulator.zig): a terminal in memory, for the output of a program.

Use a `TerminalPane` for a program that the user works with. It needs
[`stdx.os.Pty`](../../../../os/Pty.zig), which works on macOS and Linux. Use an
`Emulator` alone to show the output of a command that you already run. Set its
`input` to `.piped`. No code of the program reaches the real terminal.

`zig build shell` runs
[two panels](../../../../../examples/shell.zig), each with a program.

### Live and dashboard

- [`Toasts`](../live/Toasts.zig): short messages in a corner, which expire.
- [`LogView`](../live/LogView.zig): the last lines of a log, with filters.
- [`Progress`](../live/Progress.zig): a tree of jobs that any thread can change.
- [`draw.Ring`](../live/rings.zig): a large ring spinner.
- [`draw.LinearSpinner` and `draw.BarSpinner`](../live/motion.zig): a window that moves, and a wide bar.
- [`draw.spinners`](../live/presets.zig): more frames of one cell.
- [`draw.writeStat` and `draw.writeGauge`](../live/stats.zig): the tiles of a dashboard.
- [`draw.grid` and `draw.panel`](../live/panels.zig): equal tiles, and a border with a title.

### Examples to run

`zig build gallery` shows [each widget](../../../../../examples/gallery.zig), on nine
pages.
`zig build dashboard` runs [a dashboard](../../../../../examples/dashboard.zig) with
panels that the user resizes, a sortable table, a treemap and themes.
`zig build browse` runs [a file browser](../../../../../examples/browse.zig).
`zig build live` runs
[a program that shows the output of a command](../../../../../examples/live.zig).

## Defaults

Change each default with the argument or the field that has the same name.

Drawing:

- `Line` of a box: `.rounded`. `Line` of a rule: `.light`.
- `padding` of a box: 1 cell.
- `fill` of a progress bar: `.blocks`, with no percentage.
- `levels` of a sparkline: `.blocks`. Its `max`: the largest value.
- `marker` of a list: empty.
- `selected_style` of a list, a table, a dialog and a menu: bold black on cyan.
- `gap` of a table and of tabs: 1 cell.
- `header_style` of a table: bold with an underline.
- `draw.MeterOptions`: the mark `▪`, `warn` 0.7, `critical` 0.9, and `.value` tone.
- `draw.TreemapOptions.depth`: 2 levels.

Controls and views:

- `ListState.padding`: 0 lines.
- `Dialog.DrawOptions`: `width` is 48 cells, and `buttons` is one `OK` button.
- `Form.Options`: `submit_label` is `Submit`, `cancel_label` is `Cancel`,
  `input_width` is 32 cells, `choices_rows` is 6 and `gap` is 0.
- `TextView.DrawOptions`: `wrap` is `true`, `tab_width` is 4 cells, and a scrollbar shows.
- `TextView.wheel_lines` and `Scroller.wheel_lines`: 1 line.
- `CodeBlock.Options`: `.zig`, line numbers, a rounded border, `tab_width` 4 and `width` 100.
- `Splitter`: two columns, at 50 percent, with at least 3 cells in each part.
- `DataTable`: sorted by the first column, smallest first. Its
  `DrawOptions.selected_style`: bold black on cyan, and no stripes.

Live output and the terminal panel:

- `Toasts`: a duration of 4000 milliseconds, the top right corner, 36 cells
  wide, at most 4 on the screen, with a timer.
- `LogView`: all levels, follows new lines, with a status line, a scrollbar and times.
- `Emulator.Options`: `scrollback_max` is 2000 rows and `input` is `.terminal`.
- `TerminalPane.Options`: `size` is 24 by 80 before the first draw, `scrollback_max`
  is 2000 rows, `cwd` and `session` are `null`.
- `stdx.os.Pty.Options.term`: `xterm-256color`. It also sets `COLORTERM` to `truecolor`.
- `TerminalView.DrawOptions`: `focused` is `true`. The wheel moves 3 rows.
- `graph.View.wheel`: `.zoom`.

## Configuration

The widgets have no `config.zon` key and no build option. Each draw call takes
its options. A `Theme` gives one set of styles to many parts. Each set of
characters has an ASCII form.

## Behaviour

Allocation and ownership:

- Most controls do not allocate. The program owns the state, the items and the
  buffers, and keeps them from one frame to the next.
- `StyledText`, `Emulator`, `TerminalPane`, the graph functions and some diff
  functions take an allocator.
- `Toasts`, `LogView` and `Progress` write into slots that the caller gives.
- A draw call can change the state, for example the scroll position.

Threads:

- The methods of a `Progress` task are safe from any thread. `Progress.add` is too.
  Do not call `Progress.reset` while other threads use the tree.
- The other widgets have no lock. Use each one from one task at a time.
- A `TerminalPane` runs a task that reads the program. Its `io` must run
  concurrent tasks.

Platforms:

- `TerminalPane` needs `stdx.os.Pty`, which works on macOS and Linux.

Assertions: these stop the program.

- A table with more than 32 columns, and a `DataTable` with more than 16.
- A `Tabs` with more than 16 titles, and a `Dialog` with more than 8 buttons.
- A treemap with more than 64 items in one level.
- A `Form` with more than 64 fields.

Text from outside the program shows with each control character replaced in the
report functions.

## Design

The drawing functions write at the cursor, one line at a time. Thus they work in
a log and in a pipe, and need no screen of their own.

The sets of characters follow the symbols of [ratatui](https://ratatui.rs). A
caller can give its own characters in a `Line`, a `Fill` or a `Spinner`.

## Limits

- An `Emulator` does not change its lines when the width changes. A side has at
  most 1024 cells.
- An `Emulator` drops links, the clipboard codes, images and sounds of a program.
- A `TerminalPane` has no text selection of its own. The text of a paste goes in parts.
  It drops input when more than 1 MiB waits.
- A `DataTable` has at most 16 columns. A treemap has at most 64 items in one level.
- A table has at most 32 columns, a `Tabs` 16 titles, and a `Dialog` 8 buttons.
- `Hits` keeps at most 64 parts. It ignores more.
- A `TextField` has one line and no selection of text.
- Each item of a list or a row of a table takes one line.
- A box does not wrap text by default. It cuts a row that is too long.
- The width of a gradient text is in cells of one line. It does not wrap.
