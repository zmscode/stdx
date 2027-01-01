# Design: screen buffer and regions

State: each step of "Order of work" exists.

## Goal

A full screen program draws a whole frame into memory. Then `stdx` writes only
the cells that changed. This removes flicker, and it permits panels and popups.

It follows [ratatui](https://ratatui.rs), with an easier interface.

The parts are general. `Screen` takes any `std.Io.Terminal` and does not open a
file, own a loop or need a widget. A program can draw its own shapes with
`Region`.

## What ratatui does

These facts come from the source at commit `6db589a`.

| Part         | What ratatui does                                                          |
| ------------ | -------------------------------------------------------------------------- |
| Drawing      | Widgets write cells into a buffer. They make no escape codes               |
| Frames       | It keeps two buffers. It draws one, compares, swaps, and empties the other |
| Cell         | A short string inside the cell, two colours and a set of bit flags         |
| Equal cells  | A fast test for a character of one byte                                    |
| Text         | ASCII goes straight into cells. Other text goes through Unicode tables     |
| Width        | Box and block characters are 1, with no table                              |
| Comparison   | One pass, with special rules for wide characters                           |
| Output       | It tracks the cursor and the style, and writes only what differs           |
| System calls | It collects a whole frame in a buffer before it writes                     |
| Layout       | A constraint solver with a cache                                           |
| Widgets      | Each one renders into a rectangle. The program keeps their state           |
| Cursor       | Hidden, unless the frame sets a position                                   |
| Resize       | `draw` reads the size and resizes the buffers itself                       |

It has benchmarks. We did not run them, so this document has no numbers.

## The main change to this design

The first proposal made `draw` write escape codes, which a region then read
again. Ratatui does not do this, and we remove it.

Each `draw` function accepts one of two targets:

- a `std.Io.Terminal`, for a log or a pipe, as today
- a `Region`, where it writes cells directly

The parameter is `anytype`, with a compile error for other types. The compiler
makes the choice, so it has no cost at run time. The calls that exist today
stay the same.

## Use

```zig
const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;

var screen: Terminal.Screen = try .init(gpa, size);
defer screen.deinit(gpa);

// One frame. The program draws all of it each time.
screen.clear();
const header, const body, const footer = screen.area().splitRows(.{
    .{ .fixed = 1 }, .fill, .{ .fixed = 1 },
});
const files, const detail = body.splitColumns(.{ .{ .percent = 30 }, .fill });

try draw.writeRule(header, header.columns, .{ .title = "stdx" });
try draw.writeBox(files, names, .{ .title = "Files", .width = files.columns });
try draw.writeProgressBar(detail, 0.4, .{});
footer.print("q quits", .{ .dim = true });

try screen.render(output); // writes the changes, then flushes
```

## Types

### Screen

It owns two grids of cells: the next frame, and the frame that the terminal
shows. It allocates in `init` and `resize` only.

| Method                           | What it does                                         |
| -------------------------------- | ---------------------------------------------------- |
| `init(gpa, size)`, `deinit(gpa)` | Makes and frees the grids                            |
| `resize(gpa, size)`              | Changes the size. The next `render` writes all cells |
| `area()`                         | Gives the region of the whole screen                 |
| `clear()`                        | Empties the next frame and hides the cursor          |
| `render(terminal)`               | Writes the changes and flushes                       |
| `invalidate()`                   | Makes the next `render` write all cells              |
| `writeText(out)`                 | Writes the frame as plain lines, for tests and logs  |

The field `cursor` is an optional position, for a text field. A frame sets it,
as in ratatui.

`init` and `resize` return `error.TooLarge` above 262,144 cells.

### Region

A rectangle of a screen. It is a small value: a pointer to the screen, a
position and a size. Thus it can be a `const`, and a copy is safe.

| Method                                        | What it does                                         |
| --------------------------------------------- | ---------------------------------------------------- |
| `rows`, `columns`                             | The size                                             |
| `print(text, style)`                          | Writes one line at the top left                      |
| `printAt(position, text, style)`              | Writes one line from a cell, and gives the end       |
| `row(index)`                                  | Gives one line of the region                         |
| `sub(position, size)`                         | Gives a part, for a popup                            |
| `inset(cells)`                                | Gives the part inside a margin, such as inside a box |
| `splitRows(lengths)`, `splitColumns(lengths)` | Gives one region for each length                     |
| `fill(glyph, style)`, `clear()`               | Fills or empties all cells                           |
| `centred(size)`                               | Gives a part in the middle, for a popup              |
| `locate(position)`, `rect()`                  | Finds a click, or gives a `Geometry` rectangle       |

A `draw` function starts at the top left of its region. To put two things below
each other, split the region. `.at` of `writeBox` counts from that corner.

A width of `null` in `ProgressOptions` means the width of the region. On a
terminal it means 40. This changes the type of that field.

A `Box` that you write one line at a time takes one line of a region for each
part: `try box.row(area.row(1), "compile")`.

`BoxOptions.height` fills a panel: the box gets empty rows to that height.

A region is valid for one frame. Each write checks the limits of the screen, so
an old region cannot write outside it.

### Layout

A length is one of these:

| Length              | Meaning                                     |
| ------------------- | ------------------------------------------- |
| `.{ .fixed = n }`   | Exactly `n` cells                           |
| `.{ .percent = n }` | `n` percent of the region                   |
| `.{ .min = n }`     | At least `n` cells, and a share of the rest |
| `.fill`             | An equal share of the rest                  |

The number of regions is the number of lengths, and the compiler knows it. One
pass computes the sizes, with no allocation. It is `stdx.math.split`, which
`stdx.math.Geometry` also uses to split a rectangle. When the lengths do not fit, the
last regions become smaller first.

Zig cannot make a `Length` from `.{ .fixed = n }` when a function takes
`anytype`. `Length.from` does it at compile time.

Ratatui uses a constraint solver, which permits `Max` and `Ratio` too. We do not
copy it. Add a length when a program needs it.

## Cells

A cell is 24 bytes, with no padding:

| Field                                            | Bytes |
| ------------------------------------------------ | ----- |
| UTF-8 of one character, with its combining marks | 14    |
| Length of that text, and the width               | 1     |
| Bold, dim, italic, underline, strikethrough      | 1     |
| Foreground and background colour                 | 8     |

Two cells are equal when three 64-bit words are equal. Ratatui keeps a longer
text on the heap. We cut it, so a frame never allocates.

A screen of 200 by 60 cells takes about 580 KB for the two grids.

## Text

- A run of printable ASCII goes straight into cells.
- Box and block characters are 1 cell wide, with no table.
- Other text uses the tables of `draw.textWidth`.
- A control character becomes a space.
- Text after the right side is lost, and so is text below the last row.
- A wide character that does not fit becomes a space.
- A write over one half of a wide character makes the other half a space.
- A later write replaces an earlier one. Thus a popup is drawn last.

Ratatui splits text into grapheme clusters with full Unicode tables. `std` does
not do that, and our tables are short. A joined emoji can get a wrong width.

## How `render` writes

These rules follow the diff and the cell writer of ratatui.

1. Compare the two grids in one pass, and record each changed cell as shown.
2. Skip the second cell of a wide character. Its first cell draws it.
3. Move the cursor only when the next changed cell does not follow the last one.
4. Move it also after a character that is not ASCII, a box or a block. Our width
   tables are short, and this stops a wrong width from moving the line.
5. Write only the parts of the style that differ from the last cell.
6. Write numbers without `std.fmt`.
7. Put a frame between `ESC [ ? 2026 h` and `ESC [ ? 2026 l`. A terminal that
   knows these codes shows the frame in one step.
8. Write nothing when nothing changed.

Ratatui swaps its two grids and empties one. We copy only the changed cells, so
the next frame keeps its content until `clear`.

A second cell of a wide character has no text. Thus it never equals a narrow
cell, and the comparison writes it when a narrow character replaces the wide one.

Ratatui has a special rule for an emoji with a variation selector. We do not have
it. Such an emoji can cover the next cell.

Give the writer of `output` a buffer of 64 KiB or more. A frame then needs few
system calls. If a write fails, `render` calls `invalidate`.

| Mode of the terminal        | Result                                   |
| --------------------------- | ---------------------------------------- |
| `escape_codes`              | All styles                               |
| `no_color`                  | Cursor codes and styles, with no colours |
| `windows_api` (old console) | `error.NotSupported`                     |

`std` gives `no_color` for `NO_COLOR` and also for a pipe. Thus the program must
make sure that the output is a terminal. With `NO_COLOR`, bold and underline
stay. The crossterm backend of ratatui also removes colours only.

Links inside a region are not in this step. A cell of ratatui has no link.

## Speed

Measured on 2027-01-01 on an Apple M6, with `ReleaseFast`, at 200 by 60 cells,
over 2000 frames. The output goes to a writer that discards it. Thus the times do
not include the work of the terminal.

| Frame                   | Draw   | Render | Bytes each frame |
| ----------------------- | ------ | ------ | ---------------- |
| No change               | 8 us   | 8 us   | 0                |
| One cell changes        | 7 us   | 8 us   | 37               |
| Each cell changes       | 63 us  | 33 us  | 13,364           |
| Two panels with text    | 126 us | 9 us   | 291              |

A later run measured a frame of two panels made with the `draw` functions: a
rule, two boxes, a progress bar and a sparkline. It took about 110 us to draw and
10 us to render.

`ReleaseSafe` takes up to 40 us more. A frame at 60 frames for each second has
16,700 us, and the slowest case here uses less than 1 percent of it. Thus we did
not optimise.

The last case fills each cell two times with a non-ASCII character or a space,
then writes text. `fill` decodes and packs its cell again for each column. That
is the first thing to improve if a program needs more speed.

## Files

| File                           | Holds                              |
| ------------------------------ | ---------------------------------- |
| `src/Io/Terminal/screen/Screen.zig`   | The two grids                      |
| `src/Io/Terminal/screen/render.zig`   | The codes of a frame               |
| `src/Io/Terminal/screen/cell.zig`     | The 24 bytes of a cell             |
| `src/Io/Terminal/screen/glyph.zig`    | Characters and their widths        |
| `src/Io/Terminal/screen/Region.zig`   | Cells, text, rectangles and splits |
| `src/Io/Terminal/draw/draw.zig`     | The drawing functions              |
| `src/Io/Terminal/draw/canvas.zig`   | The two targets of `draw`          |
| `src/math/layout.zig`          | `Length` and the sizes of a split  |
| `src/Io/Terminal/widgets/ListState.zig` | The selected item and the view    |
| `src/Io/Terminal/draw/list.zig`     | Lists and tables                   |
| `src/Io/Terminal/widgets/TextField.zig` | A line that the user edits        |
| `src/Io/tests/screen_test.zig` | Tests                              |

[THIRD_PARTY.md](../THIRD_PARTY.md) records what we took from ratatui.

## Tests

- Draw with each `draw` function into a region, and compare `writeText`.
- Draw each one to a terminal and to a region. The characters must be equal.
- Compare the bytes of `render`: first frame, no change, one cell, and wide
  characters.
- Fuzz `print` with any bytes, and split each width from 0 to 40.

## Rejected

| Other design                              | Why not                                     |
| ----------------------------------------- | ------------------------------------------- |
| A region reads escape codes               | Each frame makes codes and reads them again |
| A second set of draw functions for cells  | Two sets to learn and to keep equal         |
| A constraint solver                       | Much code, and no program needs it yet      |
| A string on the heap for a long character | A frame then allocates                      |

## Order of work

1. `Screen`, `Region` and `render`, with the measurements. Done.
2. The `Region` target of `draw`, and the splits. Done.
3. Session setup, which also reads the size before each frame, as ratatui does.
   Done, as `Session`.
4. State for lists, tables and text fields. Done, as `ListState` and
   `TextField`. The program keeps them, as in ratatui. Both use no memory of their
   own.

## Questions for you

1. A cell holds at most 14 bytes of one character. A longer joined emoji is cut
   at a joiner, and keeps its 2 cells. Is that acceptable, or must a cell be
   larger?
