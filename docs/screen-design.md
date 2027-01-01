# Design: screen buffer and regions

State: a proposal for review. No code exists yet.

## Goal

A full screen program draws a whole frame into memory. Then `stdx` writes only
the cells that changed. This removes flicker, and it permits panels and popups.

Each `draw` function must work inside a region with no change.

## Use

```zig
const Terminal = stdx.Io.Terminal;

var screen: Terminal.Screen = try .init(gpa, size);
defer screen.deinit(gpa);

// One frame. The program draws all of it each time.
screen.clear();
var area = screen.area();
var left, var right = area.splitColumns(.{ .cells = 30 });

try Terminal.draw.writeBox(left.terminal(), files, .{ .title = "Files" });
try Terminal.draw.writeProgressBar(right.terminal(), 0.4, .{});

try screen.render(output); // writes the changed cells only
try output.writer.flush();
```

## Types

### Screen

It owns two grids of cells: the frame that the program draws, and the frame that
the terminal shows. It allocates in `init` and `resize` only.

| Method | What it does |
| --- | --- |
| `init(gpa, size)`, `deinit(gpa)` | Makes and frees the grids |
| `resize(gpa, size)` | Changes the size. The next `render` writes all cells |
| `area()` | Gives the region of the whole screen |
| `clear()` | Makes all cells of the next frame empty |
| `render(terminal)` | Writes the changes |
| `invalidate()` | Makes the next `render` write all cells |
| `writeText(out)` | Writes the frame as plain lines, for tests and logs |

The field `cursor` is an optional position. `render` shows the cursor there, for
a text field. With `null`, the cursor stays hidden.

`init` and `resize` return `error.TooLarge` above 262,144 cells.

### Region

A rectangle of a screen. It holds a position, a size, a cursor and a writer.

| Method | What it does |
| --- | --- |
| `terminal()` | Gives a `std.Io.Terminal` that writes into the region |
| `size()` | Gives the rows and columns |
| `moveTo(position)` | Moves the cursor of the region |
| `clear()` | Makes the cells of the region empty |
| `sub(position, size)` | Gives a part of the region, for a popup |
| `inset(cells)` | Gives the part inside a margin, such as inside a box |
| `splitRows(length)`, `splitColumns(length)` | Gives two regions |

A length is `.{ .cells = 30 }` or `.{ .percent = 25 }`. It sets the first region.
The second region gets the rest.

A region must be a `var`, because `terminal()` points to the writer inside it. Do
not move a region while you use that terminal. This corrects the first sketch,
which used `const`.

A region is valid for one frame. After `resize`, make the regions again. An old
region cannot write outside the screen, because each write checks the limits.

## How a region reads text

The writer of a region reads the bytes and puts characters into cells. It has no
buffer, so a cell changes at once and no `flush` is necessary.

| Input | Effect |
| --- | --- |
| UTF-8 text | One character in each cell, or two cells for a wide one |
| `ESC [ ... m` | Sets the style of the next cells |
| `ESC [ row ; column H` | Moves the cursor, from the corner of the region |
| `ESC [ K` and `ESC [ J` | Removes cells, inside the region |
| `\n` and `\r` | Next line, and start of the line |
| `\t` | Spaces to the next 8th column of the region |
| Each other code | No effect |

Thus `writeBox` with `.at` uses positions of the region.

The rules at the limits are:

- Text after the right side is lost. There is no automatic wrap.
- Text below the last row is lost.
- A wide character that does not fit becomes a space.
- A write over one half of a wide character makes the other half a space.
- A later write replaces an earlier one. Thus a popup is drawn last.

A code or a UTF-8 character can arrive in parts, so the writer keeps its state
between calls.

## Cells

A cell holds a `Style`, a width and at most 12 bytes of UTF-8. A combining mark
joins the cell before it. Bytes that do not fit are lost.

By estimate, a cell takes about 28 bytes. A screen of 200 by 60 cells then takes
about 700 KB for the two grids.

## How `render` writes

1. It starts synchronized output (`ESC [ ? 2026 h`). A terminal that does not know
   this code ignores it. A terminal that does shows the frame in one step.
2. It compares the two grids, cell by cell.
3. It moves the cursor only where a run of changed cells starts.
4. It writes a style code only when the style changes.
5. After a character that is not ASCII, it moves the cursor again. A width that
   the terminal measures differently then cannot move the rest of the line.
6. It sets the cursor, ends synchronized output and keeps the new frame.

If a write fails, `render` calls `invalidate`. The next `render` then writes all
cells.

`render` needs escape codes for the cursor:

| Mode of the terminal | Result |
| --- | --- |
| `escape_codes` | All styles |
| `no_color` | Cursor codes and styles, with no colours |
| `windows_api` (old console) | `error.NotSupported` |

`std` gives `no_color` for `NO_COLOR` and also for a pipe. Thus `render` cannot
tell them apart. The program must make sure that the output is a terminal.
`RawMode.enable` does that check for the input.

## Files

| File | Holds |
| --- | --- |
| `src/Io/Terminal/Screen.zig` | The grids and `render` |
| `src/Io/Terminal/Region.zig` | Rectangles and splits |
| `src/Io/Terminal/cell_writer.zig` | The reader of text and codes |
| `src/Io/tests/screen_test.zig` | Tests |

## Tests

- Draw with each `draw` function into a region, and compare `writeText`.
- Compare the bytes of `render`: first frame, no change, one cell, and wide
  characters.
- Fuzz the reader with any bytes, in any parts. It must not stop the program.
- Compare one write with the same bytes in parts. The cells must be equal.

## Rejected

| Other design | Why not |
| --- | --- |
| A second set of draw functions for cells | Two sets to learn and to keep equal |
| `draw` takes `anytype` as its target | The pages and errors become less clear |
| A buffer inside `std.Io.Terminal` | That type belongs to `std` |

The cost of this design: `draw` makes codes, and the region reads them again.
This is not measured. Measure it with a screen of 200 by 60 before you change
the design.

## Not in this step

Terminal session setup, input with a time limit, text wrap, layouts with more
than two parts, widgets, links inside a screen and images.

## Questions for you

1. With `NO_COLOR`, should bold and underline stay? The proposal keeps them,
   because `NO_COLOR` is about colour. `writeStyled` removes them today.
2. Links are lost inside a region in this step. Is that acceptable?
3. Are `.cells` and `.percent` enough for splits?
