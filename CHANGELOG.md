# Changelog

The format is [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). No version
is released yet, so all changes are under "Unreleased", by the date of their commit.

## [Unreleased]

### 2027-01-02

#### Fixed

- A signal that came while `stdx.os.run` started a program could leave the program
  running until its time limit.
- The terminal emulator added the digits of each number after the 24th to the 24th.
- `TerminalView` took Shift with Page Up and Page Down on the alternate screen.
  It now gives them to the program.
- `stdx.Io.Terminal.Canvas` is public, so `Choices.writeItem` can be called.
- Builds of different sources no longer share the directory of the compiled
  examples.

#### Added

- `zig build test` compiles each `zig` block of the `///` and `//!` comments. A
  `// docs:context` line declares a name that a block uses.
- Each public function and type has an example, and many wrong examples are fixed.
- `stdx.Io.Terminal` input, screen and graph have an overview and examples.
- `README.md` says which platforms `stdx` supports.
- `benchmark.md` for `simd` and `sort`, and `zig build simd-speed` and
  `zig build sort-speed`.
- `toolsx.zon` turns on each rule of `toolsx docs --check`.
- Overviews have the missing "Defaults", "Configuration" and "Behaviour" parts.

- `docs/stdx_documentation.md`, the requirements of the documentation.
- The documentation files of a module are in its `docs` directory.
- `zig build test` compiles the programs of each `examples.md`, and
  `zig build doc-example -Dexample=<name>` runs one.
- Each module has an overview with the same headings, and examples. A module has diagrams
  in `visual.md` only where they help. `json` and `zon` have `benchmark.md`, and the
  modules that read `config.zon` have an example of it, which a test checks.
- `stdx.syntax`, the shared parts of a parser: `Cursor`, `ByteSet`, `Diagnostic`
  and `Place`. It is step 1 of `docs/syntax-plan.md`.
- `stdx.syntax.findAnyOf`, `takeRun` and `writeEscaped`: runs of bytes from a
  stream, and escapes for writers.
- `zig build csv-speed`, and the speed of `stdx.csv` in
  `src/grammars/csv/docs/benchmark.md`.
- `stdx.grammars`, one namespace for each text format.
- `stdx.grammars.csv.Reader.Options.diagnostic`: the line and the column of an
  error, and the name of a missing, repeated or wrong column.
- `stdx.grammars.env.write`: a struct as a `.env` file.
- `stdx.syntax.Lexer` and `Rule`: a lexer from a table of rules, with modes.
- `stdx.syntax.Parser`: lookahead, nesting limit, errors and recovery.
- `stdx.grammars.ini`: INI files into a struct, and back.
- `stdx.syntax.Tree`: the nodes of a text in a `MultiArrayList`.
- `stdx.grammars.xml.Reader` and `decode`: XML, one event at a time.
- `stdx.grammars.xml.Writer`: XML as it goes, with escapes and an indent.
- `stdx.grammars.xml.Document`: a whole document as a tree, and `write`.
- `stdx.grammars.svg`: `PathData`, `Transforms`, `Paint`, `ViewBox`, `Length`,
  `Points` and `Style`.
- `stdx.grammars.svg.Document`: the elements, properties and shapes of a file.
- `stdx.grammars.svg.Writer`: writes a drawing, and checks each value first.
- `stdx.grammars.csv`: `Reader.columns` reads a file into a
  `std.MultiArrayList`, and `Writer.writeColumns` writes one.
- `stdx.syntax`: `Stream`, `Lines`, `numberLength`, `matchEscape`,
  `findInvalidUtf8`, `byte_order_mark`, `Diagnostic.fail` and `failAt`,
  `Lexer.take` and `Lexer.match`, rules that call a function, and
  `Delimited.is_open_ended`.
- `stdx.syntax.Cursor.eatTextIgnoreCase`, `skipSeparator` and
  `skipByteOrderMark`, and `ByteSet.digits`, `letters` and `complement`.
- `stdx.syntax.Parser.peekExpecting`.

#### Fixed

- `stdx.grammars.csv` reads back `null` and empty text as `writeRecord` wrote
  them. Empty text of an optional is `""`, and an empty cell of an optional gives
  `null`, not the default of the field. `Reader.isEmptyInQuotes` is new.
- `stdx.grammars.csv.Writer.writeRecord` gives `error.InvalidValue` for an enum
  value with no name, which stopped the program, and for a float that is not
  finite, which `records` did not read.
- `writeRecord` writes each nanosecond of a duration, such as `90s`. It rounded a
  long duration.
- `stdx.grammars.csv.Writer.writeRecord` writes no part of a row after
  `error.ValueTooLong`.
- A chain of `stdx.syntax.ByteSet.join` at `comptime` compiles.
- `stdx.grammars.env` keeps a `#` that has no space before it, so
  `COLOUR=#ff8800` is not empty. `export` can have a tab after it. `load` accepts
  a file of exactly `size_max` bytes.
- `stdx.fmt.parseFloat` reads an `f80` correctly. About 1 in 3 was wrong.
- The column of an error on the first line does not count a byte order mark.
- `stdx.grammars.csv`: a byte order mark takes no room of the `record` buffer,
  and a row that only just does not fit in one step is read in linear time.
- The writers of `csv`, `env` and `ini` give `error.InvalidValue` for an IPv6
  address with a flow or an interface, which they dropped.
- `stdx.syntax`: `Parser.skipPast` is linear over many marks with no close. A
  `Lexer` of some hundreds of rules compiles, and a `Delimited` whose escape is
  its closing mark stops the build.
- `stdx.grammars.xml`: processing instructions in a `<!DOCTYPE>`,
  `error.UnexpectedEnd` for a text that ends inside a part, stricter processing
  instructions, a faster check for a repeated attribute, and `write` with an
  indent does not change a text. `attributes_max` is 1024 at most.
- `stdx.grammars.svg`: `style` is read as CSS, with comments, escapes and
  `!important`. An `auto` radius, and the absent radius of an ellipse, are the
  other one. Colours take `deg`, `turn` and `none`, and refuse mixed forms.
  `parseTransform` refuses a matrix that is too large.

#### Changed

- `stdx.grammars.env` is built on a `stdx.syntax.Lexer` table, and reads faster.
- `stdx.grammars.xml.Reader` is built on `stdx.syntax.Lexer` tables.
- `stdx.grammars.svg` uses the number, list and word functions of `stdx.syntax`,
  and `Style` uses a lexer table. `PathData` reads about 12 times faster.
- `stdx.grammars.csv.Reader` reads through a `stdx.syntax.Stream`. Its `source`,
  `offset` and line fields are now in `stream`.
- `stdx.grammars.ini` uses the UTF-8 check, escapes and expected texts of
  `stdx.syntax`.
- `stdx.syntax.Cursor.takeWhile` takes a `comptime` set. A set that was made at
  each call cost more than the run.

- `stdx.csv` is now `stdx.grammars.csv`, and `stdx.env` is now
  `stdx.grammars.env`. Change the names in your code.
- `stdx.grammars.csv.Reader` is about 2 to 20 times faster. Rows and errors do not
  change.
- `stdx.grammars.env` has no `Diagnostic` of its own. Give a
  `stdx.syntax.Diagnostic`, and read `place.line` where you read `line`. A syntax
  error now has a column also. For text after a quoted value of many lines, the
  line is that of the text.

### 2027-01-01

#### Added

- `graph.View` has zoom levels (`graph.Zoom`, the wheel and `+` `-`), fit to the
  screen (`f`), view only (`is_locked`), clickable controls, and a map over the
  graph that you can click or drag. It selects many nodes with a box or a click,
  moves them together, resizes a node, moves the head of an edge, removes the
  selection, and pans at the border (`step`). `graph.Node.is_pinned` keeps a node.
- `graph.DrawOptions` has `zoom`, `chosen` and `selected_edge`.
- `zig build dashboard`: a dashboard with panels that the user resizes, zooms and
  hides, three themes, live made-up data and a panel with a real shell.
- `Terminal.DataTable`: a table that sorts, filters and keeps its selected row.
- `draw.writeTreemap`, `draw.writeMeter`, `draw.writeStackedMeter` and
  `draw.writeBanner`.
- `LogView.DrawOptions.times`, to leave out the time in a narrow view.
- `Terminal.TerminalPane`: a shell or a command in a panel, with colours,
  scrollback and the mouse. `Terminal.Emulator` reads the output of a program,
  also from a pipe, and `Terminal.TerminalView` draws it. `stdx.os.Pty` runs a
  program on a pseudo-terminal on macOS and Linux. `zig build shell` shows two
  panels.
- `Style.reverse`: swaps the colour of the text and the colour behind it.
- The gallery copies selected text with `y`, and on selection only when asked.
- `Terminal.Selection`: drag to select text of any widget, then copy it.
  `CodeBlock`, `DiffView` and `TextView` give `text_place` for it.
- `zig build gallery`: a program that shows the terminal widgets.
- Widgets for reports: `draw.Columns`, `draw.fitWidths`, `draw.writeBars`,
  `draw.Tree`, `draw.writeFields`, `draw.LiveLine` and `draw.truncate`.
- `Terminal.writeSafe`, `Terminal.Lines` with a hanging indent, `Screen.writeLines`,
  and `wrap` for the rows of a box.
- `Fill.line` has a half cell, so a thin progress bar moves in smaller steps.
- Charts: `draw.writeDivergingBar`, `draw.bin`, `draw.writeHistogram`,
  `draw.writeRange` and `draw.writeAxis`. Sparklines take `min` and `gap`, and
  progress bars `show_nonzero`.
- `Binding`, `findAction`, `draw.writeHints`, `draw.writeKeyHelp`, `Choices`,
  `Filter` and `draw.InlineView`.
- `stdx.Io.select` and `stdx.Io.selectMany`: questions with the arrow keys.
- `TextField` takes a `mask`, `suggestions` and a `message`, and has `wipe`.
- `Terminal.checks` for typed text, and `CodeField` for a code of fixed length.
- `Terminal.graph`: flowcharts and call graphs with automatic layout and routed
  lines. `graph.write` prints one into a report, and `graph.View` selects, pans,
  drags, connects and draws a map. Nodes have titles, colours and room for
  your own widgets, and edges can be grouped, dotted, animated or straight.
- `draw.writeLineChart`, `draw.writeColumnChart` and `draw.Dots`: line, scatter
  and column charts, with a canvas of Braille dots and an ASCII form.
- `Terminal.CodeBlock` with syntax colours for Zig and JSON, and
  `Terminal.DiffView` with `Terminal.diff`: changed lines and words, side by side
  or in one column.
- `Terminal.Form`, `Button`, `Toggle`, `Slider`, `NumberStepper`, `Select` and
  `TreeView`: forms with checks, and a tree that opens and closes.
- `Terminal.Toasts`, `LogView` and `Progress`, ring, line and bar spinners,
  more frames of one cell,
  `draw.writeStat`, `draw.writeGauge`, `draw.grid` and `draw.panel`.

#### Changed

- [AGENTS.md](AGENTS.md) tells an agent to bring the main checkout up to date
  after work in a separate workspace.
- `draw.writeHistogram` draws bars that stand on an axis. Set
  `.direction = .across` for the old rows.
- `graph.View` zooms one level for three turns of the wheel. Set `wheel_notches`
  to change it.
- `Toggle` has a knob that goes to the ends of the track, and `pill` marks with
  round ends. `NumberStepper` puts its number between the buttons, and
  `keep_width` keeps the old room. `Select` has a field and an arrow chip.
  `TreeView` has larger arrows, and `chevron` and `boxed` marks.
- `writeTable` can draw lines between columns and stripes on rows.
- `DiffView` colours the background of changed lines. `Theme.plain` keeps the
  old look.
- `Selection` has a darker colour, so that the text stays readable.
- `Toggle` shows a track with a knob, and `draw.writeDivergingBar` shows blocks
  in steps of half a cell.
- Graphs: a diamond has round corners and a mark on each side, a selected node
  keeps its round corners, moving dots take the colour of their line, and a
  click on the background or Escape selects no node.
- `stdx.json.parse` and `parseBorrowed` use their faster parser also for tagged
  unions, tuples, `[N]u8` arrays, single pointers, vectors, slices with a
  sentinel, byte slices written as lists, `std.json.Value` and
  `std.json.ArrayHashMap` and `stdx.Uuid`. Values and errors do not change. A string of a
  `std.json.Value` from `parseBorrowed` can now point into the text, as other
  strings do.
- `stdx.zon.parse`, `read` and `readIfExists` are about 6 to 8 times faster. Values
  and error messages do not change. `zig build zon-speed` measures it.
- The files of the terminal drawing parts are now in `widgets/`, in the groups
  `text`, `layout`, `charts`, `controls` and `live`. Public names do not change.

#### Removed

- `draw.writeRange` and `draw.writeAxis`, the box and whisker plot.

#### Fixed

- The link on the text page of the gallery opens when you click it, and changes
  the shape of the pointer.
- `LogView.draw` gives the spaces after the time and the level the style of the
  text, so that they keep its background.
- `stdx.json.parse` compiles for a packed struct.
- `stdx.zon.parse` compiles again for a large type, such as the settings of a
  tool. The faster parser passed the compile-time branch limit.
- The first `.colour_scheme` event of a `Session` is no longer lost, and an answer
  that the time limit cuts in two is no longer read as keys.
- A `Menu` with no items chooses nothing.
- A long paste no longer splits a character, so `TextField` loses none.
- With `extended_keys`, the keys of the number pad are keys, not `.unknown`.
- `setTitle` on a paused `Session` no longer changes the title of the normal
  screen, and `runProgram` leaves a paused session paused.
- `StyledText.appendAnsi` reads a code after two Escape bytes.
- A long title is cut between characters, and a `;` in it does not break a
  notification of rxvt.
- The `browse` example no longer uses freed names when a folder cannot be read.
- `Session` compiles on Windows. The `input` and `output` of `Session.Options`
  are now optional, and `null` means standard input and output.
- `Session.start` no longer frees memory twice when the query of the terminal
  fails.
- `TextField` no longer panics when a character joins across the cursor, or when
  it inserts its own text, and `Region.fill` on a screen of 65535 columns.
- Regional letters join in pairs only, and a joiner joins emoji only.
- `StyledText.appendAnsi` takes the whole of a code such as `ESC ) 0`, and reads
  a colour with a colour space. `writeWithoutEscapes` takes a whole `ESC O` code.
- `ESC` and a part of a character are no longer a key with Alt.
- `Session` waits no longer than `query_timeout` for a part of an answer.
- A `Dialog` with no buttons chooses nothing, and `Splitter.highlight` stays in
  its area.
- On Windows, Ctrl-C in `Session.runProgram` no longer ends the program.

#### Added

- `stdx.heap.StatsAllocator` records its live bytes as a counter of
  `stdx.trace`, so that Perfetto shows memory over time. It is off by default:
  set `Options.trace_counter`. The `trace-example` shows it.
- `stdx.trace.Counter`: a counter whose name a struct can keep.
- [docs/stdx_widgets.md](docs/stdx_widgets.md): a list of the terminal widgets
  that `toolsx` asks for.
- A test draws random frames and checks them against a model of a terminal.
- `stdx.Io.Terminal` writes large text with the text size code of kitty:
  `Region.printScaled`, `Screen.text_scaling` and
  `Capabilities.text_scaling`. Other terminals show the usual size. The `demo`
  shows a large title.
- `stdx.Io.Terminal` reads the clipboard: `Session.requestClipboard`,
  `requestClipboard` and `Parser.expectClipboard`. The text comes as `.text`
  events. `Session.copyToClipboard` writes it. In `browse`, Ctrl-V pastes into
  the filter.
- `docs/kitty-graphics-plan.md`, the plan for images in the terminal.
  `docs/ideas.md` links to it.
- `docs/syntax-plan.md`, a proposal for `stdx.syntax` and `stdx.grammars`.
- `stdx.bench` reports a byte throughput: `Bench.setIterationBytes` and
  `Result.bytesPerSecond`. `writeResult` writes `iteration_bytes`.
- `stdx.flags` reads flags before a command: give a struct a `command` field
  with a union.
- `help <command>` shows the help text of a command in `stdx.flags`.
- `stdx.flags.Flag.count` makes a flag that counts, as in `-vvv`.
- `stdx.time.Date.parse` reads `YYYY-MM-DD`, so `stdx.flags`, `stdx.env` and
  `stdx.csv` read a date field.
- `stdx.time.Date.addDays` and `weekday`, with `stdx.time.Weekday`.
- `stdx.fmt.parseIpAddress` reads an IPv4 or IPv6 address, with or without a
  port. `parseValue` uses it, so `stdx.flags`, `stdx.env` and `stdx.csv` read a
  `std.Io.net.IpAddress` field.

#### Changed

- Each module of `stdx` now follows `docs/documentation.md`. Parameters,
  private functions and public items have comments and examples, and wrong
  comments are corrected. `README.md` links the overview of each module.
- `stdx.fmt`, `stdx.mem` and `stdx.testing` have new overviews.
- The overviews now give the default values of their modules, and the tables of
  `math.md` and `flags.md` are lists.
- `stdx.config`: the example of the root file now compiles. The documentation
  says that `apply` handles only the log and interface chunks.
- `stdx.bench` and `stdx.math`: examples that did not compile are corrected.
- `docs/ideas.md` has an idea to link spans across threads in `stdx.trace`.
- `docs/ideas.md` has three ideas for the limits of commands and counted flags
  in `stdx.flags`, each with possible solutions.
- `docs/ideas.md` records the completed ideas for the guides, the usage text of
  `stdx.flags` and network inputs. It rejects the ideas for number bases and
  network comparisons.
- `docs/ideas.md` lists the bugs that the documentation work found.
- The causes of inline errors, the parameters of function types and more
  defaults and names are documented.
- `docs/ideas.md` has an idea for a faster `stdx.zon` parser.
- `docs/ideas.md` rejects the list of error types for a module and the memory
  policy by reflection.
- `docs/style.md` has rules for types and pointers: prefer strong types and
  tagged unions, make a pointer read-only when possible, and avoid pointers to
  pointers and function pointers.
- The documentation and writing rules of `docs/style.md` are now in
  `docs/documentation.md`. A new rule says that the overview of a module declares
  each default value that the module uses.
- `stdx.Io.Path.writeFile` replaces a file in one step, so a crash leaves the
  old contents or the new ones. It keeps the permissions and a link.
- `stdx.json.parse` is faster for small texts: about 1.6 times for 2 million
  documents of one line each, and for a small config. Numbers with an exponent
  are about 1.8 times as fast.
- `docs/style.md` does not permit `while (true)`, and the loops of `stdx` and
  its examples name what ends them.
- The ideas for `toolsx docs` moved from `docs/ideas.md` to `toolsx`.
- `docs/ideas.md` rejects the `Owned` and `Borrowed` types, and the tables of
  the idea documents have aligned columns.
- A cell of a `Screen` has 32 bytes, not 24.
- The `parse` function of a `stdx.flags` value type must take `[]const u8`, as
  `flags.md` says. One that takes `[:0]const u8` no longer compiles.
- `stdx.Io.Terminal.draw.Gradient` mixes in OKLab, so the colours between two
  stops change.
- `stdx.Io.Terminal.TextView` wraps the text only when the text or the width
  changes, so a scroll in a long text is much faster.
- The wheel moves a `TextView` one line for each step, not three. Set
  `wheel_lines` to change it. A press on the thumb of its bar no longer moves the
  view, and the bar of `draw.writeScrollbar` moves in half rows.
- A `TextView` shows tabs up to the next tab stop, four cells apart.
- `zig build demo` and `zig build browse` handle all events that wait before the
  next frame.
- The files of `stdx.Io.Terminal` are in the folders `input`, `screen`, `draw`,
  `widgets` and `escape`. The names that you import do not change.
- `stdx.flags` describes each flag with one `Flag` in `pub const flags`, and
  each command with a `CommandInfo` in `pub const commands`. They replace
  `short`, `help` and `confirm`, which now stop the build.
- Names use Australian English. These change, so code and `config.zon` files that
  use the old names must change too:
    - `ColorMode`, `setColorMode`, `getColorMode`, `BasicColor` and `Color` of
      `stdx.Io.Terminal` are now `ColourMode`, `setColourMode`, `getColourMode`,
      `BasicColour` and `Colour`.
    - `.center` of `draw.Alignment` is now `.centre`.
    - `draw.ProgressOptions.width` is now optional. `null` gives 40 cells on a
      terminal, as before.
    - The setting `interface.color` and the flag `--color` are now
      `interface.colour` and `--colour`.
    - `stdx.math.normalize` is now `normalise`, and `.normalize` of
      `negative_size` is now `.normalise`.
    - `Rect.center` and `Rect.fromCenter` are now `Rect.centre` and
      `Rect.fromCentre`.

#### Added

- `stdx.mem.head` and `tail`, the first or last items of a list, and
  `headLines` and `tailLines`, the first or last lines of a text. Nothing is
  copied.
- `stdx.testing.corpus`, which adds to each seed of a fuzz test the length that
  `std.testing.Smith` reads.
- `zig build json-speed` measures `stdx.json` against `std.json`.
- `stdx.Io.Path` has `appendFile`, `replaceInFile`, `list`, `copy`, `move`,
  `deleteDir` and `deleteTree`.
- `stdx.Io.Watcher` and `paths.watch`, which tell when files are created,
  modified or removed.
- `stdx.Io.Watcher.Settings`, the `watch` section of `config.zon`, with
  `interval_ms`, `recursive`, `skip` and `entries_max`.
- `stdx.Io.print` and `printFile`, to write formatted text with one call.
- `stdx.Io.ask`, `confirm`, `choose` and `password`, to ask the person at the
  terminal.
- `stdx.json.parseBorrowed`: `parse` without the copy of the text. Strings of
  the result point into the text.
- `stdx.Io.Path.stat`: the size, kind, permissions and times of a path.
- `stdx.Io.FileType`: the common types of file, with the category, media type
  and extensions of each. It finds a type from a path, an extension or the
  magic number.
- `link`, `underline_style` and `underline_colour` of `stdx.Io.Terminal.Style`,
  for links and curly or coloured underlines, and `writeFileUri`.
- `setTitle` and `notify` of `stdx.Io.Terminal`, and `Session.setTitle` and
  `Session.notify`.
- `stdx.Io.Terminal.Capabilities`. `Session` asks the terminal what it can do,
  and waits at most `query_timeout`, 200 ms by default.
- `zig build browse` links each name to its file, and its Info tab shows what
  the terminal can do. `zig build live` sets the title, sends a notification
  when the command ends, and marks the first error with a curly underline.
- `stdx.trace`: spans, counters and instant events of each thread, written as a
  file for Perfetto. The build option `-Dtrace=true` turns it on.
- `stdx.trace.onPanic` and `onSegfault`, which write the last events to a file
  when the program crashes.
- `zig build trace-example -Dtrace=true`, which writes an example trace.
- `stdx.heap.StatsAllocator`, which records the bytes and lifetimes of the
  allocations of each call site, and writes a report.
- `stdx.Io.Terminal.Menu` and `Theme.menu`, a menu at the pointer, such as for a
  right click.
- `Session.pause`, `unpause` and `runProgram`, which give the terminal to an
  editor and come back.
- A right click menu in `zig build browse`, and `e`, which opens the file in the
  editor of `VISUAL` or `EDITOR`.
- `stdx.Io.Terminal.StyledText` and `Span`, for text with more than one style.
  `appendAnsi` reads the colour codes of a program, also when a part ends in the
  middle of one.
- `wrap`, `line_numbers`, `mark` and `spans` of `TextView.DrawOptions`, and
  `TextView.show`, which moves to a line. With no wrap, Left and Right scroll
  sideways. A `switch` on the keys that a `TextView` used gets these two more.
- `zig build browse` shows line numbers, and `w` turns the wrap off.
  `zig build live` shows the colours of the command, and `e` moves to the first
  error.
- `docs/documentation-plan.md`, the plan to document each module as the style
  guide asks.
- `stdx.Io.Terminal.Session.wake` and the `.wake` option and event, for news from
  another task, and `Input.wake_flag`. A `switch` on each tag of `Event` needs a
  `.wake` prong.
- `stop_children` of `stdx.os.RunOptions`, so that a cancel also stops the
  programs that the program started. `zig build live` uses it, and says how a
  command ended and how long it took.
- `stdx.os.runStreaming`, which gives the output of a program as it comes, and
  `stdx.os.Stream`.
- `zig build live -- <command>`, which shows the output of a command while it
  works.
- `stdx.json.parse`, which reads JSON and JSONC into a type, and
  `stdx.json.blankComments`.
- The `.json5` dialect of `stdx.json.parse`, and `stdx.json.fromJson5`.
- A faster parser in `stdx.json.parse`. In ReleaseFast it is 2 to 10 times faster
  than `std.json` for the types that it reads, with the same results.
- `stdx.Io.Terminal.ColourDepth`. A `Session` with `.environ` writes the nearest
  of the 256 or 16 colours on a terminal with no 24-bit colour.
- `stdx.Io.Terminal.Theme.fromPalette` and `Theme.Palette.parse`, which make a
  theme from hex text, and `Theme.check`, which finds a part with too little
  contrast. `zig build browse -- . <text> <background> <accent>` shows them.
- `stdx.env`, which loads environment variables and a `.env` file into your own
  struct.
- `stdx.fmt.parseValue`, which reads text into a type. `stdx.flags`, `stdx.csv`
  and `stdx.env` read their values with it.
- `stdx.fmt.parseColour`, which `stdx.colour.Rgb.parse` now uses.
- `stdx.Io.Terminal.Dialog.DrawOptions.text_style`.
- `stdx.csv`: `Reader` and `Writer` for CSV and other delimited text, with no
  allocation. `Reader.records` and `Writer.writeRecord` use your own struct.
- `stdx.colour`: `Rgb` with hex text, OKLab mixing, contrast and the nearest of
  the 256 or 16 terminal colours, plus `Rgba`, `BasicColour` and `Oklab`. `Rgb` and
  `BasicColour` of `stdx.Io.Terminal` are now these types.
- `.discard` for a stream of `stdx.os.run`, which reads it through a pipe and
  drops the bytes.
- `stdx.os.run` with a limit stops its program when `SIGINT`, `SIGTERM`,
  `SIGHUP` or `SIGQUIT` interrupts the caller, and when `run` returns an error.
- `stdx.math.MeanInterval`, the 95 % confidence interval of a mean, and
  `stdx.math.Comparison`, the ratio of two means and whether it is larger than
  the noise.
- `stdx.bench`, a harness for benchmarks of functions, with a runner that
  finds each `pub fn bench*`. It is also the build module `bench`.
- `stdx.vcs`, which lists and resolves the commits of a git or jj repository,
  and copies the files of one commit to a folder.
- `stdx.os.run` reports `cpu_user` and `cpu_system` in `RunResult`.
- `stdx.math.Limit`, a maximum that can be `.unlimited`, and `Bounded`, a number
  (whole or float) that stays in a range.
- `stdx.math.BigInt`, a whole number of any size that you change in place.
- `stdx.flags` shows the default of a type with `format`, and the `value_hint`
  of a type for a wrong value.
- `stdx.math.exactCast`, which casts between number types and gives `null` when
  the value would change.
- `stdx.math.Percent`, `Probability`, `Id`, `Angle` and `Distance`.
- `stdx.flags.writeFishCompletions`, which writes a fish completion file from
  the type of the arguments. `--completions=fish` prints it.
- `stdx.flags.Settings`, a `config.zon` section: `closest` asks about or runs
  the closest name, and `group_short` reads `-vx` as `-v -x`. `confirm` marks
  the names that are always asked about.
- `stdx.shell.word`, which prints a quoted word with `{f}`, and `writeUnset`
  and `writeList`, which write lines that remove a variable or set a list.
- `stdx.Io.Terminal.Screen` and `Region`, for a full screen program. `render`
  writes only the cells that changed.
- `stdx.Io.Terminal.Session`, which sets up a full screen program and puts the
  terminal back, and `Input.nextTimeout`. `zig build demo` shows them, with the
  mouse too.
- `splitRows` and `splitColumns` of `Region`, with `stdx.Io.Terminal.Length`.
- `stdx.Io.Terminal.ListState` and `TextField`, `draw.writeList` and
  `draw.writeTable`, and `locate`, `centred` and `rect` of `Region`.
- `textWidth` and `Screen` read a joined emoji, a flag or a skin tone as one
  character of 2 cells. A `Session` asks the terminal to do the same.
- `.focus` and `.colour_scheme` events, resize reports through the input, and
  `Feature` with `enableFeature`. A `switch` on `Event` must now handle both
  new events.
- `stdx.Io.Terminal.TextView`, wrapped text that scrolls, and
  `draw.writeScrollbar`.
- `stdx.Io.Terminal.Focus`, which moves the keys from part to part.
- `stdx.Io.Terminal.Tabs` and `Dialog`.
- `stdx.Io.Terminal.panic` and `stdx.os.TerminalGuard.panic`, which put the
  terminal back before the message of a panic, and `TerminalGuard.restore`.
  `TerminalGuard` also puts the terminal back on a segmentation fault and other
  crashes, so a `Session` does too.
- `stdx.Io.Terminal.Hits`, which gives the part of the screen that a mouse event
  is for, and `draw.listRows`, for a list of items that are not plain text.
- `ListState.padding`, which keeps items in sight around the selected one.
- `zig build browse`, a file browser that shows these parts together.
- `stdx.Io.Terminal.Theme`, dark and light styles for each part.
- `stdx.Io.Terminal.Splitter`, two parts with a border that the mouse drags.
  `highlight` colours both sides of it, and `Region.restyleLines` does this for
  any box lines.
- Hover effects: `enableMouseMotion`, the `.move` mouse action, the `hover`
  option of `Session`, and `Pointer` shapes with `setPointer` and
  `Screen.pointer`. A `switch` on `Mouse.Action` must now handle `.move`.
- `stdx.math.split` and `Length`, and `splitRows` and `splitColumns` of a
  `Geometry` rectangle. The field `.cells` of a length is now `.fixed`.
- The `draw` functions write into a `Region` or a terminal. `BoxOptions.height`
  fills a panel, and a progress bar with no width fills its region.
- `docs/ideas-feasibility.md`, the feasibility, good
  points and bad points of each open idea, with most detail for `stdx.math`.
- A proposed design for a screen
  buffer and regions in `stdx.Io.Terminal`.
- `stdx.os.run`, which runs a program with input, captured output, a time limit
  and a memory limit, and reports its time and peak memory. macOS and Linux only.
- `stdx.math.SampleSummary` and `percentileOfSorted`: the median, percentiles
  and outliers of a list of measurements.
- `stdx.shell.split`, which reads a command line into its words, and `expand`,
  which puts values in the place of `$NAME`.
- `stdx.shell.writeCommand`, `writeExport`, `needsQuotes` and
  `Dialect.fromPath`.
- `stdx.Io.Terminal.writeWithoutEscapes`, which removes escape codes from text.
- `stdx.Io.Path.findUp`, which finds the nearest folder that has a given file.
- `stdx.Io.Terminal.draw`: lines with titles, boxes, progress bars, colour
  gradients, sparklines, spinners and `textWidth`. Each set of characters has an
  ASCII form.
- `stdx.heap.Dict`, strings by key. It keeps its own copies and the order of the
  keys, and `getAs` reads a value as a number, a boolean or an enum.
- `stdx.heap.StartupAllocator`, which refuses new memory after `lock`.
- `stdx.heap.CountingAllocator`, which counts allocations and live and peak
  bytes, and can set a limit.
- `stdx.heap.SizeClassPool`, byte blocks of fixed sizes from one buffer.
- `stdx.heap.BumpArenaAllocator`, an arena for one thread. On an Apple M6, a
  small allocation is about 3 times faster than with `std.heap.ArenaAllocator`.
- `stdx.heap.ScopeArenaAllocator`, an arena with scopes, and references that
  know when their scope ended.
- `stdx.testing.GuardAllocator`, which stops a test at a use of freed memory or
  a read past the end, on macOS and Linux.
- `stdx.mem.SlotMap`, a map with a fixed number of slots. A handle of a removed
  value finds nothing, also when a new value uses the slot.
- `stdx.mem.copy`, `move` and `set`, our own forms of `@memcpy`, `@memmove` and
  `@memset`. On an Apple M6 they are faster to 64 bytes, and slower for some
  longer lengths.
- `stdx.log.Settings`, the `log` section of `config.zon`, with `level` and `path`.
  `stdx.config.File` adds the text of such a section to a new file.
- `stdx.log.Stream`, `setStream` and `getStream`, for records on stdout or in
  the file only.
- `stdx.config.Interface`, the `interface` section at the top of `config.zon`,
  with `color`. The flag `--color` changes it.
- `stdx.Io.Terminal.ColorMode`, `setColorMode`, `getColorMode` and `detectMode`.
- A flag `<section>_<field>` changes that setting in `stdx.config.override`.
- `stdx.Io.BoundedWriter`, a writer that keeps its bytes in memory, up to a
  `stdx.mem.ByteSize` limit. Its `print`, `writeAll` and `writeByte` add all or nothing, and return
  `error.LimitExceeded` or `error.OutOfMemory`.
- On `BoundedWriter`: `writeJson`, `writeZon`, the `.truncate` option of
  `initOptions`, and `printOrFlush`, `writeAllOrFlush` and `flushTo`, which send
  the text on when it is full.
- `stdx.Io.allocPrint`, with a limit on the text.
- `stdx.mem.ByteSize.b`, `kb`, `kib`, `mb`, `mib`, `gb` and `gib`, for sizes
  that need no `try`.
- `stdx.Io.Terminal`: `writeStyled` for 16, 256 and 24-bit colours, bold,
  italic and underline, `writeHyperlink`, `copyToClipboard` and `windowSize`.
- `stdx.Io.Terminal.RawMode`, and functions for the cursor, clearing the screen
  and the alternate screen.
- `stdx.Io.Terminal.windowSizeOr` and `Size.standard`.
- `stdx.Io.Path`, which works with files from a path as a person writes it:
  spaces, `~`, environment variables, either separator, and the program folders
  of each system.
- `stdx.os`: `TerminalGuard`, `ResizeWatcher`, `folderPath`, `folderPathFor`
  and `openWithDefaultApp`.
- A `.resize` event of `Input`, when its `resize` field is set.
- `stdx.Io.Terminal.Input` and `Parser`, which read keys, mouse actions and
  pasted text, with `Modifiers` for Shift, Alt, Ctrl and Super.
- `enableMouse`, `enablePaste` and `enableExtendedKeys` in `stdx.Io.Terminal`,
  each with its `disable` function.
- `docs/config-chunks.md`, a proposal for standard sections in `config.zon`.
- `docs/ideas.md`, the list of ideas, and `docs/ideas-review.md`, a review of it.
- In `AGENTS.md`: a rule for the completed items of `ideas.md`.
- A close button on the docs pages. It stops the server of `zig build docs` and
  closes the tab, when the browser permits that.
- In the docs pages: the overview of a module, from `<module>.md` beside its
  root file. `src/math/docs/math.md` is the first one.
- `stdx.math`:
    - Statistics: `Summary`, `Histogram`, `MovingAverage`, `RateCounter`,
      `SlidingExtreme`, `Reservoir`, `TopK`, `HyperLogLog`, `CountMin` and
      `LinearFit`.
    - Linear algebra: `Matrix`, `Quaternion`, `dot`, `cross`, `length` and
      `normalize`.
    - Calculations, which include `mulDiv`, `Fenwick`, `CompensatedSum`, `Fixed`,
      `powMod`, `isPrime`, Morton codes, `bisect`, `newton`, `integrate` and `fft`.
    - `Geometry`: `Point`, `Size` and `Rect` types. Comptime options set the y
      direction, edge inclusion, negative sizes and float tolerance.
- `stdx.simd`: `sum`, `dot` and `findAny`.
- `stdx.mem`: `lines`, `findWord` and `findLastNonZero`.
- `stdx.sort`: `nth` and `select`, to find the n-th smallest item.
- `stdx.shell.quote`, which quotes any bytes as one word for a shell.
- `stdx.testing`: `expectFile` for snapshot tests, and `check` and `Gen` for
  tests on random inputs.
- `stdx.time`: civil `Date` and `Time`, and `writeRfc3339`.
- `stdx.log.Throttle`, a limit for lines that repeat.
- `stdx.fmt.parseDecimal`, a strict integer parser.
- `stdx.config`: the `Config` type and `writeDefault`, which makes a
  `config.zon` with each setting commented out.
- `stdx.zon.writeTemplate`.
- `stdx.config.File`, which makes, loads and checks the config file of your own
  settings type, and `stdx.config.override`, `show` and `apply`.
- `stdx.log.getLevel`.
- The `snapshot_update` build option.
- `zig build mutate`, for mutation tests. It gives random inputs to fuzz tests.
- `zig build test-mutate`.
- `--init` for `lint` and `mutate`, which writes a settings file.
- `tools.addLint` and `tools.addMutate`, for a project that depends on `stdx`.
- `THIRD_PARTY.md`, which lists the adapted code.
- `AGENTS.md`, the notes for agents.
- A server for `zig build docs`. It builds the API pages, serves them at
  <http://127.0.0.1:47180> and opens them. It has its own theme and fonts
  (Martian Grotesk and Martian Mono), and the options `--port` and
  `--no-open-browser`.
- In the docs pages: a sidebar that lists each module with its summary, types
  and functions, Back and Forward buttons, the full name as the heading, and
  coloured code examples.
- `tools.addDocs`, for a project that depends on `stdx`.
- A usage example in the doc comment of each public function of `stdx.math`.
- `stdx.fmt.parseBool`, which accepts the spellings of `strconv.ParseBool` in Go,
  with an `ignore_case` option.
- `stdx.fmt.parseFloat`, a strict float parser, and `stdx.fmt.parseDuration`.
- `std.Io.Duration` flags in `stdx.flags`, such as `--timeout=1m30s`.
- `stdx.mem.ByteSize`, `stdx.fmt.parseByteSize`, and byte size flags in
  `stdx.flags`, such as `--memory=1.5GiB`.
- `zig build unrun-tests`, which fails when a `test` block never runs, and
  `tools.addUnrunTests` for a project that depends on `stdx`.
- `zig build check`, which runs the format check, `lint`, `unrun-tests` and the
  tests, and `zig build fmt-check`.
- `tools.addCheck` and `tools.addFmtCheck`, for a project that depends on `stdx`.
- `docs/build-tools-plan.md`, the plan for more build tools.

#### Changed

- `stdx.config.apply` takes `io`, a directory and the settings, and can fail. It
  applies a `stdx.log.Settings` field, which sends records to the
  file of its `path`, or to stdout. A
  `log_level` field no longer has an effect in it.
- `docs/ideas.md` has a `rejected` section, for the ideas that we will not do.
- The idea to turn modules off is now a permissions idea, in the ideas of
  `toolsx`.
- The overview of `stdx.math` groups its names, so the docs pages of `toolsx` show
  them as cards.
- `AGENTS.md` tells agents to commit after each change, and to move `main`.
- `stdx.math.isPrime` uses the Baillie-PSW test, which is about 25 times as fast
  for a large prime. Its results are the same.
- The usage examples of `stdx.math` show realistic tasks, with comments.
- The docs pages show the causes of the errors of a function under "Errors", and
  the parameters directly below the signature. The title is `stdx.docs`.
- The style guide asks for an overview file for each module.
- `stdx.flags` refuses `+` and `_` in an integer value.
- `stdx.zon.Document` refuses `+` and `_` in a list index.
- Each tool has its own directory in `tools/`.
- `lint` and `mutate` have built-in default settings, so a `.zon` file is optional.
- The design notes of `stdx.math` are now comments in its source files.
- `stdx-report.md` is now in `docs/`.
- The style guide is updated.
- `zig build test` also tests the docs server.
- The tests of each module are in its `tests/` directory.
- The design notes of `stdx.fmt` are now comments in its source file.
- `stdx.flags` accepts each boolean spelling of `stdx.fmt.parseBool`, such as
  `--verbose=1`.
- `stdx.flags` refuses `nan`, `inf`, hexadecimal, `+` and `_` in a float value.
- `stdx.math.select` returns `null` for a rank past the end. It uses
  `stdx.sort.select`.
- `stdx.math` and `stdx.simd` check the input of a caller in every build mode,
  and give a message.
- The examples of `stdx.math` explain a task, and its comments tell what stops
  the program, as the style guide asks.
- The doc comments and examples of `stdx.zon`, and its overview, follow the
  style guide.
- The doc comments and examples of `stdx.Uuid` follow the style guide, and the
  docs pages show an overview of `stdx.uuid`.
- The doc comments and examples of `stdx.sort` follow the style guide, and
  `sort.md` is its overview.
- The doc comments and examples of `stdx.simd` follow the style guide, and
  `simd.md` is its overview.
- The doc comments and examples of `stdx.debug` follow the style guide.
  `debug.md` is now its overview, and the ideas that it held are in
  `docs/ideas.md`.
- The doc comments and examples of `stdx.time`, and its overview, follow the
  style guide.
- The doc comments and examples of `stdx.log`, and its overview, follow the
  style guide.
- `zig build test` also tests the `unrun-tests` tool.
- `stdx` is public on GitHub, and the README and `AGENTS.md` link to `toolsx`
  there.

#### Removed

- `docs/ideas-review.md`, `docs/ideas-feasibility.md` and
  `docs/config-chunks.md`. They were out of date. `docs/ideas.md` records the
  rejected ideas, and `config.md` records the design of the config sections.
- `docs/screen-design.md`. Each step of the design exists, and
  [terminal.md](src/Io/Terminal/docs/terminal.md) describes the result.
- `stdx.config.Config`, `default_zon` and the top-level `writeDefault`. Declare
  a `log_level` field in your own settings type, and use `stdx.config.File`.
- `docs/stdx-report.md`. `THIRD_PARTY.md` still records the code that we took.

- The notes files of `stdx.mem`, `stdx.shell`, `stdx.sort` and `stdx.testing`.
- `stdx.config.Config` has no `assignment_separator`. Set it in
  `stdx.flags.Options`.
- `stdx.fmt.eql` and `stdx.fmt.findScalar`. Use `std.mem`.
- The unfinished version parser and the root `config.zon`.
- `tools/`, with `tools.add*` and the `lint`, `mutate`, `test-mutate`, `docs`,
  `unrun-tests`, `fmt-check` and `check` steps of `zig build`. The tools are now
  in `toolsx`, a project beside this one.
- The `lint` step of the CI workflow. CI runs the format check and the tests.

#### Fixed

- `toolsx mutate` runs on `stdx`: two `StatsAllocator` tests now skip in a build
  that reads no stack traces.
- `stdx.json`: in JSON5, a `//` comment now ends at U+2028 and U+2029.
- `stdx.flags` compiles a type with many flags or commands. Before, about 40
  flags passed the limit of backwards branches of the compiler.
- The three seeds of the fuzz test of the input parser did not reach the parser
  as written, because `Smith` read their first four bytes as a length.
- `stdx.simd.sum` of integers returned a wrong number with no panic for some
  overflows, and panicked for some sums that fit. Now it panics when the sum does
  not fit, in every build mode, and only then.
- `stdx.Io.Terminal.TextField.insert` stopped the program on text with a cut off
  UTF-8 character, and kept a lone byte such as `0xff`.
- `stdx.shell.split` reads the number and control escapes of fish and bash,
  such as a Unicode, octal or `c` escape.
- On Windows, `Input` reads non-ASCII keys correctly, and the Escape time limit
  works. `RawMode` makes the console read UTF-8 output.
- `stdx.math.inverseFft` leaves the samples as they were when it returns
  `error.InvalidLength`.
- `stdx.math.Matrix.inverse` returns `null` when rounding hid that a matrix has no
  inverse.
- `stdx.math.Summary.merge` into an empty summary keeps huge values, and the
  variance is no longer NaN.
- `Rect.fromCenter` of `stdx.math.Geometry` applies `negative_size`, as `init`
  does.
- `eql` of `stdx.math.Geometry` finds two equal infinite values equal.
- `stdx.math.Quaternion.fromAxisAngle` stops the program for a zero axis in every
  build mode.
- A second `stdx.log.exportTo` returns `error.AlreadyExporting`. With the path of
  the first one, it no longer waits for ever.
- The signatures on the docs pages have no comma after the last parameter.
- In the sidebar of the docs pages, a click on the summary of a module opens the
  module, the same as a click on its name.
- The path at the top of a docs page no longer repeats the module name.
- The docs pages give the title of a private function a "private" label.
- `stdx.zon` syncs a new file before it replaces the old one.
- The pages of the private functions of `stdx.math` have their documentation.

### 2026-12-31

#### Added

- `stdx.debug`: assertions with a message, checked in every build mode.
- `stdx.fmt`: `eql` and `findScalar`.
- `stdx.log`: a `std.log` backend with timestamps, a run time level, escaping
  and a `.txt` or `.zon` file copy.
- `stdx.Uuid`: UUID versions 4 and 7, and the text of any version.
- `stdx.zon`: read, write and edit `.zon` files, keeping comments.
- `stdx.flags`: a command line parser from a type, with commands, `--help` text
  and errors that show how to correct the input.
- `zig build lint`, the `log_export` build option and a CI workflow.
- The start of a version parser, with a `config.zon`.

#### Changed

- `lint` no longer checks `tools/`.

#### Removed

- The placeholder in `src/cli/args.zig`, which `stdx.flags` replaces.
