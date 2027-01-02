//! Draws a list and a table with a selected row into a `Region`.

const std = @import("std");
const layout = @import("../../../../math/layout.zig");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const ListState = @import("../controls/ListState.zig");
const rule = @import("rule.zig");

const Style = terminal_module.Style;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var names: []const []const u8 = undefined;
// docs:context var state: stdx.Io.Terminal.ListState = undefined;
// docs:context var files: []const struct { name: []const u8 } = undefined;

/// The most columns of a table.
pub const columns_max = 32;

/// The settings of `writeList`.
///
/// ```zig
/// const options: ListOptions = .{ .marker = "> " };
/// ```
pub const ListOptions = struct {
    /// The style of each item.
    style: Style = .{},
    /// The style of the selected row, across the full width.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// Comes before the selected item. The other items get the same space.
    marker: []const u8 = "",
};

/// The settings of `writeTable`.
///
/// ```zig
/// const options: TableOptions = .{ .widths = &.{ .fill, .{ .fixed = 6 } }, .header = &.{ "file", "lines" } };
/// ```
pub const TableOptions = struct {
    /// One width for each column. At most `columns_max`: more stops the program in a
    /// safe build.
    widths: []const layout.Length,
    /// The names of the columns, above the rows. Empty means no header.
    header: []const []const u8 = &.{},
    /// The style of the header.
    header_style: Style = .{ .bold = true, .underline = true },
    /// The style of each row.
    style: Style = .{},
    /// The style of the selected row.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// The cells between two columns.
    gap: u16 = 1,
    /// Draws a line between two columns and under the header, so that the rows
    /// read as a table. The lines take the middle of a gap of 3 cells or more.
    lines: ?rule.Line = null,
    /// How those lines look.
    line_style: Style = .{ .dim = true },
    /// How each second row looks, or `null` for `style`.
    stripe_style: ?Style = null,
};

/// One line of a list for the program to fill.
///
/// ```zig
/// while (rows.next()) |row| row.line.print(names[row.index], row.style);
/// ```
pub const Row = struct {
    /// The item.
    index: usize,
    /// The line to write into. A selected line has its background already.
    line: Region,
    /// The style for the text of this line.
    style: Style,
    /// `true` for the selected item.
    is_selected: bool,
};

/// Gives the lines of a list one at a time. `listRows` makes it.
///
/// ```zig
/// var rows = listRows(area, names.len, &state, .{});
/// while (rows.next()) |row| row.line.print(names[row.index], row.style);
/// ```
pub const Rows = struct {
    /// The region of the whole list.
    area: Region,
    /// The styles.
    options: ListOptions,
    /// The selected item.
    selected: usize,
    /// The item of the next line.
    index: usize,
    /// The first item in sight.
    start: usize,
    /// The item after the last one in sight.
    end: usize,

    /// Gives the next line. It fills the line of the selected item with its style.
    ///
    /// ```zig
    /// while (rows.next()) |row| row.line.print(names[row.index], row.style);
    /// ```
    ///
    /// Returns the line, or `null` after the last one that fits.
    pub fn next(
        /// The lines.
        rows: *Rows,
    ) ?Row {
        if (rows.index >= rows.end) return null;
        const line = rows.area.row(@intCast(rows.index - rows.start));
        const is_selected = rows.index == rows.selected;
        const style = if (is_selected) rows.options.selected_style else rows.options.style;
        if (is_selected) line.fill(" ", style);
        defer rows.index += 1;

        return .{ .index = rows.index, .line = line, .style = style, .is_selected = is_selected };
    }
};

/// Gives the visible lines of a list, for items that are not plain text: a record,
/// an icon or two colours. It moves the view as `writeList` does.
///
/// ```zig
/// var rows = stdx.Io.Terminal.draw.listRows(area, files.len, &state, .{});
/// while (rows.next()) |row| {
///     row.line.print(files[row.index].name, row.style);
/// }
/// ```
///
/// Returns the lines. It does not write the marker of the options. It changes the
/// selected item of `state` when that item is past the end.
pub fn listRows(
    /// Where to write.
    area: Region,
    /// The number of items.
    count: usize,
    /// Which item is selected.
    state: *ListState,
    /// The styles.
    options: ListOptions,
) Rows {
    const range = state.view(count, area.rows);

    return .{
        .area = area,
        .options = options,
        .selected = state.selected,
        .index = range.start,
        .start = range.start,
        .end = range.end,
    };
}

/// Writes the items that fit, one on each line, and moves the view to show the
/// selected one. It does not clear the other lines of the region.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeList(area, names, &state, .{ .marker = "> " });
/// ```
pub fn writeList(
    /// Where to write.
    area: Region,
    /// The text of each item.
    items: []const []const u8,
    /// Which item is selected.
    state: *ListState,
    /// The styles.
    options: ListOptions,
) void {
    var rows = listRows(area, items.len, state, options);
    while (rows.next()) |row| {
        var column: u16 = 0;
        if (options.marker.len > 0) {
            column = row.line.printAt(.{}, options.marker, row.style);
            if (!row.is_selected) row.line.sub(.{}, .{ .rows = 1, .columns = column }).fill(" ", row.style);
        }
        _ = row.line.printAt(.{ .column = column }, items[row.index], row.style);
    }
}

/// Writes a header and the rows that fit, and moves the view to show the selected
/// row. Text that is wider than its column is cut.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeTable(area, &.{ &.{ "a.zig", "12" } }, &state, .{
///     .widths = &.{ .fill, .{ .fixed = 6 } },
///     .header = &.{ "file", "lines" },
/// });
/// ```
pub fn writeTable(
    /// Where to write.
    area: Region,
    /// The cells of each row. A row can have fewer cells than there are columns.
    rows: []const []const []const u8,
    /// Which row is selected.
    state: *ListState,
    /// The columns and the styles.
    options: TableOptions,
) void {
    var storage: [columns_max]u16 = undefined;
    const sizes = columnSizes(area.columns, options, &storage);
    var head: u16 = @intFromBool(options.header.len > 0);
    if (head == 1) writeCells(area.row(0), options.header, sizes, options.gap, options.header_style);
    if (head == 1 and options.lines != null) {
        const across = area.row(1);
        across.fill(options.lines.?.horizontal, options.line_style);
        head = 2;
    }

    const body = area.sub(.{ .row = head }, .{ .rows = area.rows, .columns = area.columns });
    const range = state.view(rows.len, body.rows);
    for (rows[range.start..range.end], range.start..) |cells, index| {
        const line = body.row(@intCast(index - range.start));
        const chosen = index == state.selected;
        const striped = if (index % 2 == 1) options.stripe_style else null;
        const style = if (chosen) options.selected_style else striped orelse options.style;
        if (chosen or striped != null) line.fill(" ", style);
        writeCells(line, cells, sizes, options.gap, style);
    }
    const used: u16 = @intCast(@min(head + (range.end - range.start), area.rows));
    writeColumnLines(area.sub(.{}, .{ .rows = used, .columns = area.columns }), sizes, options);
}

/// Draws the lines between the columns, in the middle of each gap.
fn writeColumnLines(
    /// The region of the table.
    area: Region,
    /// The width of each column.
    sizes: []const u16,
    /// The settings.
    options: TableOptions,
) void {
    const lines = options.lines orelse return;
    var column: u16 = 0;
    for (sizes[0..sizes.len -| 1]) |size| {
        column +|= size;
        const at = column +| options.gap / 2;
        column +|= options.gap;
        if (at >= area.columns) return;
        for (0..area.rows) |index| {
            const row: u16 = @intCast(index);
            const is_rule = row == 1 and options.header.len > 0;
            const style = options.line_style;
            // The line keeps the colour behind the row.
            const screen = area.screen;
            const index_of = (@as(usize, area.position.row) + row) * screen.size.columns + area.position.column + at;
            const under = screen.cells[index_of].background;
            const cell = area.sub(.{ .row = row, .column = at }, .{ .rows = 1, .columns = 1 });
            cell.print(if (is_rule) lines.cross else lines.vertical, style);
            if (!is_rule) screen.cells[index_of].background = under;
        }
    }
}

/// Gives the width of each column, without the gaps. Asserts that there are at
/// most `columns_max` columns.
fn columnSizes(
    /// The width of the region, in cells.
    total: u16,
    /// The widths and the gap.
    options: TableOptions,
    /// Gets the widths. The result is a part of it.
    storage: *[columns_max]u16,
) []u16 {
    std.debug.assert(options.widths.len <= columns_max);
    const sizes = storage[0..options.widths.len];
    const gaps = @as(u32, options.gap) * @as(u32, @intCast(options.widths.len -| 1));
    layout.split(u16, @intCast(total -| gaps), options.widths, sizes);

    return sizes;
}

/// Writes the cells of one row into their columns. It ignores cells after the
/// last column.
fn writeCells(
    /// The line to write into.
    line: Region,
    /// The text of each cell.
    cells: []const []const u8,
    /// The width of each column.
    sizes: []const u16,
    /// The cells between two columns.
    gap: u16,
    /// How the text looks.
    style: Style,
) void {
    var column: u16 = 0;
    for (cells[0..@min(cells.len, sizes.len)], sizes[0..@min(cells.len, sizes.len)]) |cell, size| {
        line.sub(.{ .column = column }, .{ .rows = 1, .columns = size }).print(cell, style);
        column +|= size +| gap;
    }
}
