//! A rectangle of a `Screen`. A cell is one place of the grid of a terminal: one
//! line high and one character wide. A wide character takes two cells.
//!
//! ```zig
//! const area = screen.area();
//! const popup = area.sub(.{ .row = 2, .column = 4 }, .{ .rows = 3, .columns = 20 });
//! popup.clear();
//! popup.inset(1).print("Saved", .{ .bold = true });
//! ```

const std = @import("std");
const terminal_module = @import("../terminal.zig");
const Screen = @import("Screen.zig");
const cell_module = @import("cell.zig");
const glyph_module = @import("glyph.zig");
const layout_module = @import("../../../math/layout.zig");
const geometry = @import("../../../math/geometry.zig");

const Cell = cell_module.Cell;
const Style = terminal_module.Style;
const Position = terminal_module.Position;
const Size = terminal_module.Size;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var area: Region = undefined;
// docs:context var popup: Region = undefined;
// docs:context var list: Region = undefined;
// docs:context var panel: Region = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;
// docs:context var state: stdx.Io.Terminal.ListState = undefined;
// docs:context var count: usize = undefined;
// docs:context var name: []const u8 = undefined;

/// The type of this file: a rectangle of a screen.
const Region = @This();

/// A rectangle in cells: `x` is the column and `y` is the row.
pub const Rect = geometry.Geometry(i32, .{}).Rect;
/// A point in cells, for the tests of `Rect`.
pub const Point = geometry.Geometry(i32, .{}).Point;

/// The screen that holds the cells.
screen: *Screen,
/// The cell of the screen at the top left of the region.
position: Position,
/// The number of lines.
rows: u16,
/// The number of cells in one line.
columns: u16,

/// Gives the cells of the region as a rectangle of the screen, for the tests of
/// `stdx.math.Geometry`.
///
/// ```zig
/// const covered = popup.rect().intersects(list.rect());
/// ```
///
/// Returns the rectangle.
pub fn rect(
    /// The region.
    region: Region,
) Rect {
    return .init(region.position.column, region.position.row, region.columns, region.rows);
}

/// Finds a cell of the screen in the region, such as the cell of a mouse click.
///
/// ```zig
/// if (list.locate(mouse.position)) |cell| {
///     if (state.at(cell.row, count)) |index| state.select(index, count);
/// }
/// ```
///
/// Returns the cell from the corner of the region, or `null` when it is outside.
pub fn locate(
    /// The region.
    region: Region,
    /// A cell of the screen.
    position: Position,
) ?Position {
    if (!region.rect().contains(.{ .x = position.column, .y = position.row })) return null;

    return .{ .row = position.row - region.position.row, .column = position.column - region.position.column };
}

/// Gives a part in the middle of the region, for a popup.
///
/// ```zig
/// const popup = area.centred(.{ .rows = 6, .columns = 36 });
/// ```
///
/// Returns the part. It is not larger than the region.
pub fn centred(
    /// The region.
    region: Region,
    /// The most rows and columns.
    size: Size,
) Region {
    const whole = region.rect();
    const middle: Rect = .fromCentre(whole.centre(), .{
        .width = @min(size.columns, region.columns),
        .height = @min(size.rows, region.rows),
    });

    return region.sub(
        .{ .row = @intCast(middle.origin.y - whole.origin.y), .column = @intCast(middle.origin.x - whole.origin.x) },
        .{ .rows = @intCast(middle.size.height), .columns = @intCast(middle.size.width) },
    );
}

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
        while (column < one.columns) : (column +|= glyph.width) {
            one.put(column, glyph.bytes, glyph.width, style);
        }
    }
}

/// Gives a new style to each line-drawing character of the region, such as the
/// border of a box, and keeps the character. Text does not change, so a title in a
/// border keeps its style.
///
/// ```zig
/// // The left side of a box, with its corners.
/// panel.sub(.{}, .{ .rows = panel.rows, .columns = 1 }).restyleLines(.{ .foreground = .{ .basic = .cyan } });
/// ```
pub fn restyleLines(
    /// The region.
    region: Region,
    /// The new style.
    style: Style,
) void {
    for (0..region.rows) |index| {
        const cells = region.row(@intCast(index)).line();
        for (cells) |*old| {
            const bytes = old.bytes();
            // U+2500 to U+257F in UTF-8.
            const is_line = bytes.len == 3 and bytes[0] == 0xe2 and (bytes[1] == 0x94 or bytes[1] == 0x95);
            if (is_line and old.scale.factor == 0) old.* = region.makeCell(bytes, 1, style);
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
    _ = region.printAt(.{}, text, style);
}

/// Writes one line of text from a cell of the region. Text that does not fit is
/// lost. A combining mark at the start joins the character before the cell.
///
/// ```zig
/// const end = area.printAt(.{ .row = 2, .column = 4 }, "name: ", .{ .dim = true });
/// _ = area.printAt(.{ .row = 2, .column = end }, name, .{});
/// ```
///
/// Returns the column after the last character that it wrote. It is
/// `position.column` when it wrote nothing. A wide character at the last column
/// shows as a space, and the result is then `columns` + 1.
pub fn printAt(
    /// The region.
    region: Region,
    /// The first cell, from the corner of the region.
    position: Position,
    /// UTF-8 text. A control character, such as `\n`, shows as a space.
    text: []const u8,
    /// How it looks.
    style: Style,
) u16 {
    var column = position.column;
    if (position.row >= region.rows) return column;
    const one = region.row(position.row);
    var index: usize = 0;
    var template = region.makeCell(" ", 1, style);

    while (index < text.len) {
        const byte = text[index];
        // Printable ASCII needs no decoding and no table.
        // A mark or a selector can follow, and then the two are one character.
        const is_alone = index + 1 >= text.len or text[index + 1] < 0x80;
        if (byte >= ' ' and byte < 0x7f and is_alone) {
            if (column >= one.columns) return column;
            template.text[0] = byte;
            one.store(column, template);
            column += 1;
            index += 1;
            continue;
        }
        const glyph = glyph_module.next(text[index..]);
        index += glyph.len;
        if (glyph.width == 0) {
            one.join(column, glyph.bytes);
            continue;
        }
        if (column >= one.columns) return column;
        one.put(column, glyph.bytes, glyph.width, style);
        column +|= glyph.width;
    }

    return column;
}

/// Writes one line of large text at the top left of the region, with the text size
/// code of kitty. A character of the text takes `factor` rows, and `factor` times
/// its usual columns. Text that does not fit whole is lost.
///
/// The text has the usual size when the terminal does not have the code, or the
/// region or screen has fewer rows than `factor`.
///
/// ```zig
/// const end = area.printScaled("Build failed", 2, .{ .bold = true });
/// ```
///
/// Returns the column after the last character that it wrote.
pub fn printScaled(
    /// The region.
    region: Region,
    /// UTF-8 text.
    text: []const u8,
    /// How many times larger, from 2 to 7. 0 and 1 write the usual size.
    factor: u3,
    /// How it looks.
    style: Style,
) u16 {
    const screen = region.screen;
    const fits = factor > 1 and region.rows >= factor and
        @as(u32, region.position.row) + factor <= screen.size.rows;
    if (!screen.text_scaling or !fits) return region.printAt(.{}, text, style);

    var column: u16 = 0;
    var index: usize = 0;
    // Each turn reads at least one byte.
    while (index < text.len) {
        const glyph = glyph_module.next(text[index..]);
        index += glyph.len;
        if (glyph.width == 0) continue;
        const width = @as(u16, glyph.width) * factor;
        if (@as(u32, column) + width > region.line().len) break;
        region.putScaled(column, glyph_module.fit(glyph.bytes, cell_module.text_len_max), glyph.width, factor, style);
        column += width;
    }

    return column;
}

/// Writes one large character.
fn putScaled(
    /// The region, with room for the character.
    region: Region,
    /// Its first column.
    column: u16,
    /// One character.
    bytes: []const u8,
    /// The number of its cells at the usual size.
    width: u2,
    /// How many times larger, from 2 to 7.
    factor: u3,
    /// How it looks.
    style: Style,
) void {
    const columns = @as(u16, width) * factor;
    for (0..factor) |down| {
        const one = region.row(@intCast(down));
        // Spaces first, which remove each character that the new one covers a part of.
        for (0..columns) |part| one.store(column + @as(u16, @intCast(part)), region.makeCell(" ", 1, style));
        for (one.line()[column..][0..columns], 0..) |*cell, part| {
            const is_first = down == 0 and part == 0;
            cell.* = region.makeCell(if (is_first) bytes else "", if (is_first) width else 0, style);
            cell.scale = .{ .factor = factor, .column = @intCast(part), .row = @intCast(down), .reverse = style.reverse };
        }
    }
}

/// Divides the region into lines from top to bottom, one part for each length.
///
/// ```zig
/// const header, const body = area.splitRows(.{ .{ .fixed = 1 }, .fill });
/// header.print("Files", .{ .bold = true });
/// body.print("a.zig", .{});
/// ```
///
/// Returns the parts, in order. `lengths` is a list with one
/// `stdx.math.Length` for each part, such as `.{ .{ .fixed = 1 }, .fill }`. When
/// the parts do not fit, the last ones become smaller first.
pub fn splitRows(
    /// The region.
    region: Region,
    /// A list such as `.{ .{ .fixed = 1 }, .fill }`.
    lengths: anytype,
) [lengths.len]Region {
    var parts: [lengths.len]Region = undefined;
    var sizes: [lengths.len]u16 = undefined;
    layout_module.split(u16, region.rows, &toLengths(lengths), &sizes);
    var start: u16 = 0;
    for (&parts, sizes) |*part, size| {
        part.* = region.sub(.{ .row = start }, .{ .rows = size, .columns = region.columns });
        start += size;
    }

    return parts;
}

/// Divides the region from left to right, one part for each length.
///
/// ```zig
/// const files, const detail = area.splitColumns(.{ .{ .percent = 30 }, .fill });
/// files.print("a.zig", .{});
/// detail.print("12 lines", .{});
/// ```
///
/// Returns the parts, in order. `lengths` is a list with one
/// `stdx.math.Length` for each part, such as `.{ .{ .percent = 30 }, .fill }`.
/// When the parts do not fit, the last ones become smaller first.
pub fn splitColumns(
    /// The region.
    region: Region,
    /// A list such as `.{ .{ .percent = 30 }, .fill }`.
    lengths: anytype,
) [lengths.len]Region {
    var parts: [lengths.len]Region = undefined;
    var sizes: [lengths.len]u16 = undefined;
    layout_module.split(u16, region.columns, &toLengths(lengths), &sizes);
    var start: u16 = 0;
    for (&parts, sizes) |*part, size| {
        part.* = region.sub(.{ .column = start }, .{ .rows = region.rows, .columns = size });
        start += size;
    }

    return parts;
}

/// Makes a `Length` from each item of a list.
fn toLengths(
    /// The list, as for `splitRows`.
    lengths: anytype,
) [lengths.len]layout_module.Length {
    var list: [lengths.len]layout_module.Length = undefined;
    inline for (lengths, &list) |value, *length| length.* = .from(value);

    return list;
}

/// Gives the cells of the first line that are on the screen. An old region can be
/// larger than a screen that is smaller now.
fn line(
    /// The region.
    region: Region,
) []Cell {
    const size = region.screen.size;
    if (region.rows == 0 or region.position.row >= size.rows) return &.{};
    const start = @min(region.position.column, size.columns);
    const len = @min(region.columns, size.columns - start);
    const offset = @as(usize, region.position.row) * size.columns + start;

    return region.screen.cells[offset..][0..len];
}

/// Writes a character of 1 or 2 cells at a column of the first line.
fn put(
    /// The region.
    region: Region,
    /// The column of the first cell.
    column: u16,
    /// One character.
    bytes: []const u8,
    /// The number of its cells: 1 or 2.
    width: u2,
    /// How it looks.
    style: Style,
) void {
    if (column >= region.columns) return;
    // A wide character with no room for its second cell becomes a space.
    if (width == 2 and column + 1 >= region.line().len) {
        return region.store(column, region.makeCell(" ", 1, style));
    }
    const short = glyph_module.fit(bytes, cell_module.text_len_max);

    region.store(column, region.makeCell(short, width, style));
    if (width == 2) region.store(column + 1, region.makeCell("", 0, style));
}

/// Makes a cell, with the number of its link.
fn makeCell(
    /// The region, whose screen holds the links.
    region: Region,
    /// At most `cell_module.text_len_max` bytes of UTF-8.
    text: []const u8,
    /// The number of cells.
    width: u4,
    /// How it looks. Its link goes into the table of the screen.
    style: Style,
) Cell {
    var made: Cell = .init(text, width, style);
    if (style.link.len > 0) made.link = region.screen.links.intern(style.link);

    return made;
}

/// Puts one cell at a column of the first line, and removes the other half of a
/// wide character that it breaks. It does nothing for a column that is off the
/// screen.
fn store(
    /// The region.
    region: Region,
    /// The column, from the left of the region.
    column: u16,
    /// The new cell.
    cell: Cell,
) void {
    const cells = region.line();
    if (column >= cells.len) return;
    const size = region.screen.size;
    const index = @as(usize, region.position.row) * size.columns + region.position.column + column;
    const all = region.screen.cells;
    const screen_column = region.position.column + column;
    // A large character goes as a whole.
    if (all[index].scale.factor != 0) region.removeScaled(index);
    const old = all[index].shape.width;

    // The second cell of a wide character: its first cell is before it.
    if (old == 0 and cell.shape.width != 0 and screen_column > 0) blank(&all[index - 1]);
    // The first cell of a wide character: its second cell is after it.
    if (old == 2 and screen_column + 1 < size.columns) blank(&all[index + 1]);
    all[index] = cell;
}

/// Makes each cell of a large character a space.
fn removeScaled(
    /// The region.
    region: Region,
    /// The index in the screen of one of its cells.
    index: usize,
) void {
    const all = region.screen.cells;
    const columns: usize = region.screen.size.columns;
    const part = all[index].scale;
    const first = index - part.row * columns - part.column;
    const width = @as(usize, all[first].shape.width) * part.factor;
    for (0..part.factor) |down| {
        for (all[first + down * columns ..][0..width]) |*cell| blank(cell);
    }
}

/// Makes a cell a space, and keeps its colours, attributes and link.
fn blank(
    /// A cell of the screen.
    cell: *Cell,
) void {
    cell.text = @splat(0);
    cell.text[0] = ' ';
    cell.shape = .{ .len = 1, .width = 1 };
    cell.scale = .{ .reverse = cell.scale.reverse };
}

/// Adds a combining mark to the character before `column`. The mark is lost when
/// there is no character before it, or when the cell has no room for it.
fn join(
    /// The region.
    region: Region,
    /// The column after the character that gets the mark.
    column: u16,
    /// The UTF-8 of the mark.
    bytes: []const u8,
) void {
    const cells = region.line();
    var before: usize = @min(column, cells.len);
    if (before == 0) return;
    before -= 1;
    // A large character takes no more marks.
    if (cells[before].scale.factor != 0) return;
    if (cells[before].shape.width == 0 and before > 0) before -= 1;

    const target = &cells[before];
    const len: usize = target.shape.len;
    if (len + bytes.len > cell_module.text_len_max) return;
    @memcpy(target.text[len..][0..bytes.len], bytes);
    target.shape.len = @intCast(len + bytes.len);
}
