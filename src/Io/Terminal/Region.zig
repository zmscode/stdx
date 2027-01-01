//! A rectangle of a `Screen`.
//!
//! ```zig
//! const area = screen.area();
//! const popup = area.sub(.{ .row = 2, .column = 4 }, .{ .rows = 3, .columns = 20 });
//! popup.clear();
//! popup.inset(1).print("Saved", .{ .bold = true });
//! ```

const std = @import("std");
const terminal_module = @import("terminal.zig");
const Screen = @import("Screen.zig");
const cell_module = @import("cell.zig");
const glyph_module = @import("glyph.zig");

const Cell = cell_module.Cell;
const Style = terminal_module.Style;
const Position = terminal_module.Position;
const Size = terminal_module.Size;
const Region = @This();

/// The screen that holds the cells.
screen: *Screen,
/// The cell of the screen at the top left of the region.
position: Position,
/// The number of lines.
rows: u16,
/// The number of cells in one line.
columns: u16,

/// Gives a part of the region. The part does not go outside the region.
///
/// ```zig
/// const popup = area.sub(.{ .row = 2, .column = 4 }, .{ .rows = 3, .columns = 20 });
/// ```
///
/// Returns the part. It is empty when `position` is outside the region.
pub fn sub(
    /// The region.
    region: Region,
    /// The top left cell, from the corner of the region.
    position: Position,
    /// The most rows and columns.
    size: Size,
) Region {
    const top = @min(position.row, region.rows);
    const column = @min(position.column, region.columns);

    return .{
        .screen = region.screen,
        .position = .{ .row = region.position.row +| top, .column = region.position.column +| column },
        .rows = @min(size.rows, region.rows - top),
        .columns = @min(size.columns, region.columns - column),
    };
}

/// Gives one line of the region.
///
/// ```zig
/// area.row(1).print("second line", .{});
/// ```
///
/// Returns the line. It is empty when `index` is past the last line.
pub fn row(
    /// The region.
    region: Region,
    /// The line, from the top. 0 is the first.
    index: u16,
) Region {
    return region.sub(.{ .row = index }, .{ .rows = 1, .columns = region.columns });
}

/// Gives the part inside a margin, such as the inside of a box.
///
/// ```zig
/// const inside = area.inset(1);
/// ```
///
/// Returns the part. It is empty when the margin leaves no cell.
pub fn inset(
    /// The region.
    region: Region,
    /// The width of the margin on each side.
    cells: u16,
) Region {
    return region.sub(.{ .row = cells, .column = cells }, .{
        .rows = region.rows -| cells *| 2,
        .columns = region.columns -| cells *| 2,
    });
}

/// Puts one character in each cell of the region.
///
/// ```zig
/// area.fill("░", .{ .dim = true });
/// ```
pub fn fill(
    /// The region.
    region: Region,
    /// The first character of it goes in each cell. A wide one leaves a space
    /// where it does not fit.
    text: []const u8,
    /// How it looks.
    style: Style,
) void {
    if (text.len == 0) return;
    const glyph = glyph_module.next(text);
    if (glyph.width == 0) return;

    for (0..region.rows) |index| {
        var column: u16 = 0;
        const one = region.row(@intCast(index));
        while (column < one.columns) : (column += glyph.width) {
            one.put(column, glyph.bytes, glyph.width, style);
        }
    }
}

/// Makes each cell of the region a space with no style.
///
/// ```zig
/// popup.clear();
/// ```
pub fn clear(
    /// The region.
    region: Region,
) void {
    region.fill(" ", .{});
}

/// Writes one line of text at the top left of the region. Text that does not fit
/// is lost. The cells after the text do not change.
///
/// ```zig
/// area.row(0).print("héllo 世界", .{ .italic = true });
/// ```
pub fn print(
    /// The region.
    region: Region,
    /// UTF-8 text. A control character, such as `\n`, shows as a space.
    text: []const u8,
    /// How it looks.
    style: Style,
) void {
    if (region.rows == 0) return;
    var column: u16 = 0;
    var index: usize = 0;
    var template: Cell = .init(" ", 1, style);

    while (index < text.len) {
        const byte = text[index];
        // Printable ASCII needs no decoding and no table.
        if (byte >= ' ' and byte < 0x7f) {
            if (column >= region.columns) return;
            template.text[0] = byte;
            region.store(column, template);
            column += 1;
            index += 1;
            continue;
        }
        const glyph = glyph_module.next(text[index..]);
        index += glyph.len;
        if (glyph.width == 0) {
            region.join(column, glyph.bytes);
            continue;
        }
        if (column >= region.columns) return;
        region.put(column, glyph.bytes, glyph.width, style);
        column += glyph.width;
    }
}

/// Gives the cells of the first line that are on the screen. An old region can be
/// larger than a screen that is smaller now.
fn line(region: Region) []Cell {
    const size = region.screen.size;
    if (region.rows == 0 or region.position.row >= size.rows) return &.{};
    const start = @min(region.position.column, size.columns);
    const len = @min(region.columns, size.columns - start);
    const offset = @as(usize, region.position.row) * size.columns + start;

    return region.screen.cells[offset..][0..len];
}

/// Writes a character of 1 or 2 cells at a column of the first line.
fn put(region: Region, column: u16, bytes: []const u8, width: u2, style: Style) void {
    if (column >= region.columns) return;
    // A wide character with no room for its second cell becomes a space.
    if (width == 2 and column + 1 >= region.line().len) {
        return region.store(column, .init(" ", 1, style));
    }
    if (bytes.len > cell_module.text_len_max) return region.store(column, .init(" ", 1, style));

    region.store(column, .init(bytes, width, style));
    if (width == 2) region.store(column + 1, .init("", 0, style));
}

/// Puts one cell, and removes the other half of a wide character that it breaks.
fn store(region: Region, column: u16, cell: Cell) void {
    const cells = region.line();
    if (column >= cells.len) return;
    const size = region.screen.size;
    const index = @as(usize, region.position.row) * size.columns + region.position.column + column;
    const all = region.screen.cells;
    const screen_column = region.position.column + column;
    const old = all[index].shape.width;

    // The second cell of a wide character: its first cell is before it.
    if (old == 0 and cell.shape.width != 0 and screen_column > 0) blank(&all[index - 1]);
    // The first cell of a wide character: its second cell is after it.
    if (old == 2 and screen_column + 1 < size.columns) blank(&all[index + 1]);
    all[index] = cell;
}

/// Makes a cell a space, and keeps its style.
fn blank(cell: *Cell) void {
    cell.text = @splat(0);
    cell.text[0] = ' ';
    cell.shape = .{ .len = 1, .width = 1 };
}

/// Adds a combining mark to the character before `column`.
fn join(region: Region, column: u16, bytes: []const u8) void {
    const cells = region.line();
    var before: usize = @min(column, cells.len);
    if (before == 0) return;
    before -= 1;
    if (cells[before].shape.width == 0 and before > 0) before -= 1;

    const cell = &cells[before];
    const len: usize = cell.shape.len;
    if (len + bytes.len > cell_module.text_len_max) return;
    @memcpy(cell.text[len..][0..bytes.len], bytes);
    cell.shape.len = @intCast(len + bytes.len);
}
