//! Writes a screen as lines of text with their styles, and no cursor codes.

const std = @import("std");
const Io = std.Io;
const terminal_module = @import("../terminal.zig");
const Screen = @import("Screen.zig");
const cell_module = @import("cell.zig");

const Style = terminal_module.Style;
const Colour = terminal_module.Colour;
const Error = terminal_module.StyleError;
const Cell = cell_module.Cell;

// docs:context var screen: @import("Screen.zig") = undefined;

/// The most bytes of cells with one style that go out in one write.
const run_len_max = 256;

/// Writes the rows of `screen`, with no spaces at the end of a line and no empty
/// lines at the end. See `Screen.writeLines`.
///
/// ```zig
/// // Writes the rows that show something, each with its styles.
/// try writeLines(&screen, terminal);
/// ```
pub fn writeLines(
    /// The screen.
    screen: *const Screen,
    /// Gets the lines.
    terminal: Io.Terminal,
) Error!void {
    var rows: usize = screen.size.rows;
    while (rows > 0 and rowLen(screen, rows - 1) == 0) rows -= 1;
    for (0..rows) |row| {
        try writeRow(screen, terminal, row);
        try terminal.writer.writeByte('\n');
    }
}

/// The cells of a row up to the last one that shows.
fn rowLen(
    /// The screen.
    screen: *const Screen,
    /// The row.
    row: usize,
) usize {
    const columns: usize = screen.size.columns;
    var end = columns;
    while (end > 0 and isBlank(&screen.cells[row * columns + end - 1])) end -= 1;

    return end;
}

/// Tells if a cell shows nothing: a space with no background and no line.
fn isBlank(
    /// The cell.
    cell: *const Cell,
) bool {
    // The second column of a wide character is part of it.
    if (cell.shape.width == 0) return false;

    return cell.isSpace() and cell.background == 0 and !cell.scale.reverse and !cell.attributes.underline and !cell.attributes.strikethrough;
}

/// Writes one row, with one style code for each run of cells that look the same,
/// and no new line.
///
/// ```zig
/// // The first row of the screen, with its styles, on its own line.
/// try writeRow(&screen, terminal, 0);
/// try terminal.writer.writeByte('\n');
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeRow(
    /// The screen.
    screen: *const Screen,
    /// Gets the row.
    terminal: Io.Terminal,
    /// The row.
    row: usize,
) Error!void {
    const line = screen.cells[row * screen.size.columns ..][0..rowLen(screen, row)];
    var buffer: [run_len_max]u8 = undefined;
    var len: usize = 0;
    var first: ?*const Cell = null;
    for (line, 0..) |*cell, column| {
        // A large character shows as its text, and the other cells that it
        // covers as spaces, so that the text beside it keeps its column.
        const is_covered = isCovered(line, column);
        if (cell.shape.width == 0 and !is_covered) continue;
        const bytes = if (is_covered) " " else cell.bytes();
        if (first) |start| {
            if (!looksSame(start, cell) or len + bytes.len > buffer.len) {
                try terminal_module.writeStyled(terminal, styleOf(screen, start), buffer[0..len]);
                len = 0;
                first = cell;
            }
        } else {
            first = cell;
        }
        @memcpy(buffer[len..][0..bytes.len], bytes);
        len += bytes.len;
    }
    if (first) |start| try terminal_module.writeStyled(terminal, styleOf(screen, start), buffer[0..len]);
}

/// Tells if a cell is under a large character, and is not its text.
fn isCovered(
    /// The cells of one row.
    line: []const Cell,
    /// The column of the cell.
    column: usize,
) bool {
    const part = line[column].scale;
    if (part.factor == 0 or (part.row == 0 and part.column == 0)) return false;
    // The second column of a large wide character has no text of its own.
    return !(part.row == 0 and part.column == 1 and column > 0 and line[column - 1].shape.width == 2);
}

/// Tells if two cells have the same style and link.
fn looksSame(
    /// One cell.
    a: *const Cell,
    /// The other cell.
    b: *const Cell,
) bool {
    const attributes: u8 = @bitCast(a.attributes);

    return attributes == @as(u8, @bitCast(b.attributes)) and a.foreground == b.foreground and
        a.background == b.background and a.underline_colour == b.underline_colour and a.link == b.link and
        a.scale.reverse == b.scale.reverse;
}

/// Gives the style of a cell, with the nearest colours that the screen shows.
fn styleOf(
    /// The screen.
    screen: *const Screen,
    /// The cell.
    cell: *const Cell,
) Style {
    return .{
        .foreground = colourOf(screen, cell.foreground),
        .background = colourOf(screen, cell.background),
        .underline_colour = colourOf(screen, cell.underline_colour),
        .bold = cell.attributes.bold,
        .dim = cell.attributes.dim,
        .italic = cell.attributes.italic,
        .underline = cell.attributes.underline,
        .strikethrough = cell.attributes.strikethrough,
        .reverse = cell.scale.reverse,
        .underline_style = @fromBackingInt(@intCast(cell.attributes.underline_style)),
        .link = if (cell.link == 0) "" else screen.links.get(cell.link),
    };
}

/// Gives a colour from the bits of `packColour`.
fn colourOf(
    /// The screen.
    screen: *const Screen,
    /// The colour of a cell.
    bits: u32,
) Colour {
    const colour: Colour = switch (bits >> 24) {
        0 => return .default,
        1 => return .{ .basic = @fromBackingInt(@intCast(@as(u8, @truncate(bits)))) },
        2 => .{ .indexed = @truncate(bits) },
        // lint:allow switch_else: `packColour` makes no other kind.
        else => .{ .rgb = .{ .r = @truncate(bits >> 16), .g = @truncate(bits >> 8), .b = @truncate(bits) } },
    };

    return screen.colour_depth.reduce(colour);
}
