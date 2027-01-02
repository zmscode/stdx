# stdx.Io.Terminal.Screen

A screen in memory, which writes only the cells that changed to the terminal. It
is the part of [`stdx.Io.Terminal`](../../docs/terminal.md) that draws.

## When to use it

- A program draws at places on the screen, and draws again many times.
- A program builds a report with widgets that need a `Region`.
- A test compares the text of a screen.

Use `std.Io.Terminal` when a program only writes lines. Use a `Session` when a
program also needs raw mode, the alternate screen and input.

## What is in it

### The screen

- [`Screen`](../Screen.zig): the cells of one frame, and the cells that the terminal shows.
- [`Region`](../Region.zig): a rectangle of a screen, to print, fill and split.

### Text

- [`StyledText`](../StyledText.zig): a long text with styles, such as the output of a program.
- [`Span`](../StyledText.zig): one style for a part of a styled text.
- [`Lines`](../wrap.zig): cuts a text into lines of a given width.
- [`textWidth`](../glyph.zig): the number of cells that a text takes.

## Defaults

| Name | Value | How to change it |
| --- | --- | --- |
| `Screen.cursor` | `null`, so the cursor is hidden | Set the field in each frame. |
| `Screen.pointer` | `.default` | Set the field in each frame. |
| `Screen.colour_depth` | `.full`, all colours | Set the field, then call `invalidate`. |
| `Screen.styled_underlines` | `true` | Set the field to `false`. |
| `Screen.text_scaling` | `false` | Set the field to `true` for kitty. |
| `Lines.tab_width` | 0 cells, so a tab is one space | Set the field. |
| `Lines.hang` | 0 cells | Set the field. |

These limits are fixed:

- A screen has at most `cells_max` cells, which is 262144.
- The text of one cell has at most 14 bytes.
- A screen keeps at most 1024 different links, and 65536 bytes of link text.

## Configuration

The module has no `config.zon` key and no build option. You configure it in code.

## Behaviour

### Memory and ownership

- `init` allocates two grids of cells and the table of links. `deinit` frees them.
- `resize` allocates new grids and empties the screen.
- `render`, `writeLines` and `writeText` do not allocate.
- A `Region` points to its screen. Make it again after `resize`.
- `StyledText` allocates with the allocator of each call. `deinit` frees it.

### Threads

A screen has no lock. Use it from one task only.

### Platforms

`render` gives `error.NotSupported` for the old Windows console, which reads
no escape codes.

### Errors and limits of text

- Text that does not fit in a region is lost.
- A control character shows as a space.
- A byte that is not UTF-8 shows as the replacement character.
- A link that has no room, or that is not printable ASCII, is left out.

### Cost

`render` writes only the cells that changed. It writes nothing when nothing
changed.

## Design

The screen keeps the cells that the terminal shows. Thus `render` can find the
changes without a question to the terminal. The rules of the difference follow
the cell writer of ratatui.

## Limits

- The width tables are short, so a rare character can get a wrong width.
- Another program that writes to the terminal makes the screen wrong. Call
  `invalidate` then.
