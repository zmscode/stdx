//! Rows of cells that line up, for a report. It needs no screen.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Alignment = @import("rule.zig").Alignment;
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var table: draw.Columns = undefined;
// docs:context var names: [3][]const u8 = undefined;
// docs:context var rows: []const []const stdx.Io.Terminal.draw.Columns.Cell = undefined;

/// The most columns.
pub const columns_max = 32;

/// Columns that you write one row at a time. The caller owns the slices.
///
/// ```zig
/// const table: draw.Columns = .{
///     .widths = &.{ 18, 6 },
///     .alignments = &.{ .left, .right },
/// };
/// try table.header(terminal, &.{ "span", "self%" });
/// try table.row(terminal, &.{ .{ .text = "sort" }, .{ .text = "66.6" } });
/// ```
pub const Columns = struct {
    /// The cells of each column, at most `columns_max` of them. A column of width
    /// 0 does not show.
    widths: []const u16,
    /// Where the text of each column goes. A column without an entry is `.left`.
    alignments: []const Alignment = &.{},
    /// The empty cells between two columns.
    gap: u16 = 2,
    /// How the names of the columns look.
    header_style: Style = .{ .bold = true },
    /// The mark of a text that is cut. Use `..` for ASCII only.
    mark: []const u8 = "…",

    /// The text of one column in a row.
    ///
    /// ```zig
    /// const cell: draw.Columns.Cell = .{ .text = "404.4 ms", .style = .{ .bold = true } };
    /// ```
    pub const Cell = struct {
        /// One line of text. It is cut to the width of its column.
        text: []const u8,
        /// How it looks.
        style: Style = .{},
    };

    /// Writes the names of the columns, and then a new line.
    ///
    /// ```zig
    /// try table.header(terminal, &.{ "span", "self" });
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn header(
        /// The columns.
        columns: Columns,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// One name for each column, from the left.
        names: []const []const u8,
    ) Error!void {
        var cells: [columns_max]Cell = undefined;
        const count = @min(names.len, columns_max);
        for (names[0..count], cells[0..count]) |name, *cell| {
            cell.* = .{ .text = name, .style = columns.header_style };
        }
        try columns.row(target, cells[0..count]);
    }

    /// Writes one row, and then a new line. Nothing fills the space after the last
    /// column.
    ///
    /// ```zig
    /// try table.row(terminal, &.{ .{ .text = "fill" }, .{ .text = "7.2" } });
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn row(
        /// The columns.
        columns: Columns,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// One cell for each column, from the left. More cells do not show.
        cells: []const Cell,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try columns.write(&canvas, cells, .end);
        try canvas.newline();
    }

    /// Writes the first cells of a row, and the space up to the next column. The
    /// line stays open, so that you can draw there, for example a bar. End the
    /// line yourself.
    ///
    /// ```zig
    /// try table.begin(terminal, &.{.{ .text = "sort" }});
    /// try draw.writeProgressBar(terminal, 0.6, .{ .width = 20 });
    /// try terminal.writer.writeByte('\n');
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn begin(
        /// The columns.
        columns: Columns,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// The cells before your drawing.
        cells: []const Cell,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try columns.write(&canvas, cells, .open);
    }

    /// Writes cells. `.end` leaves the line with no spaces at its end.
    ///
    /// Errors: those of `writeStyled`.
    fn write(
        /// The columns.
        columns: Columns,
        /// Gets the cells.
        canvas: *Canvas,
        /// The cells.
        cells: []const Cell,
        /// `.open` fills each column, and adds the gap.
        finish: enum { end, open },
    ) Error!void {
        std.debug.assert(columns.widths.len <= columns_max);
        const count = @min(cells.len, columns.widths.len);
        var last: usize = 0;
        for (columns.widths[0..count], 0..) |width, index| {
            if (width > 0) last = index;
        }
        // The spaces that wait for more text.
        var pending: usize = 0;
        for (columns.widths[0..count], cells[0..count], 0..) |width, cell, index| {
            if (width == 0) continue;
            var buffer: [safe.line_len_max]u8 = undefined;
            const text = safe.truncate(&buffer, cell.text, width, .{ .mark = columns.mark });
            const spare = width - safe.safeWidth(text);
            const alignment = if (index < columns.alignments.len) columns.alignments[index] else .left;
            const before = switch (alignment) {
                .left => 0,
                .centre => spare / 2,
                .right => spare,
            };
            if (text.len > 0) {
                try canvas.repeat(" ", pending + before, .{});
                try canvas.text(text, cell.style);
                pending = spare - before;
            } else {
                pending += width;
            }
            if (index < last) pending += columns.gap;
        }
        if (finish == .open) try canvas.repeat(" ", pending + columns.gap, .{});
    }
};

/// What `fitWidths` fits.
///
/// ```zig
/// const options: draw.FitOptions = .{ .header = &names, .rows = rows, .width = 60 };
/// ```
pub const FitOptions = struct {
    /// The names of the columns, or `&.{}`.
    header: []const []const u8 = &.{},
    /// The rows that the columns must hold.
    rows: []const []const Columns.Cell,
    /// `true` for each column that can go away in a narrow space. A column without
    /// an entry stays.
    may_drop: []const bool = &.{},
    /// The cells of the whole space.
    width: u16,
    /// The empty cells between two columns.
    gap: u16 = 2,
};

/// Gives each column a width. It takes the widest text of each column. When that
/// is too wide, it drops the columns that can go, from the right. Then it makes
/// the widest column narrower, and at the end it drops columns from the right.
///
/// ```zig
/// var widths: [3]u16 = undefined;
/// const dropped = stdx.Io.Terminal.draw.fitWidths(&widths, .{ .rows = rows, .width = 40 });
/// if (dropped > 0) try writer.print("{d} columns hidden\n", .{dropped});
/// ```
///
/// Returns the number of columns that got the width 0.
pub fn fitWidths(
    /// Gets one width for each column, at most `columns_max`.
    widths: []u16,
    /// The texts and the space.
    options: FitOptions,
) usize {
    std.debug.assert(widths.len <= columns_max);
    for (widths, 0..) |*width, index| {
        var widest: usize = if (index < options.header.len) safe.safeWidth(options.header[index]) else 0;
        for (options.rows) |cells| {
            if (index < cells.len) widest = @max(widest, safe.safeWidth(cells[index].text));
        }
        width.* = std.math.cast(u16, widest) orelse std.math.maxInt(u16);
    }
    var dropped: usize = 0;
    var column = widths.len;
    while (column > 0 and totalWidth(widths, options.gap) > options.width) {
        column -= 1;
        const may_drop = column < options.may_drop.len and options.may_drop[column];
        if (!may_drop or widths[column] == 0) continue;
        widths[column] = 0;
        dropped += 1;
    }
    narrow(widths, options);
    var index = widths.len;
    while (index > 1 and totalWidth(widths, options.gap) > options.width) {
        index -= 1;
        if (widths[index] == 0) continue;
        widths[index] = 0;
        dropped += 1;
    }

    return dropped;
}

/// Makes the widest columns narrower until all fit, or until each has one cell.
fn narrow(
    /// The widths.
    widths: []u16,
    /// The space and the gap.
    options: FitOptions,
) void {
    var total = totalWidth(widths, options.gap);
    // Each turn makes one column narrower, so it ends.
    while (total > options.width) {
        var widest: usize = 0;
        var next: u16 = 1;
        for (widths, 0..) |width, index| {
            if (width > widths[widest]) widest = index;
        }
        if (widths[widest] <= 1) return;
        for (widths, 0..) |width, index| {
            if (index != widest) next = @max(next, width);
        }
        // Down to one below the next widest, but not past what is needed.
        const step = @max(1, @min(widths[widest] -| next, total - options.width));
        const cut: u16 = @intCast(@min(step, widths[widest] - 1));
        widths[widest] -= cut;
        total -= cut;
    }
}

/// The cells of the columns that show, with the gaps.
fn totalWidth(
    /// The widths.
    widths: []const u16,
    /// The empty cells between two columns.
    gap: u16,
) usize {
    var total: usize = 0;
    var shown: usize = 0;
    for (widths) |width| {
        if (width == 0) continue;
        total += width;
        shown += 1;
    }

    return total + (shown -| 1) * gap;
}
