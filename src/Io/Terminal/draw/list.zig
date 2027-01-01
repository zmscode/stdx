//! Draws a list and a table with a selected row into a `Region`.

const std = @import("std");
const layout = @import("../../../math/layout.zig");
const terminal_module = @import("../terminal.zig");
const Region = @import("../screen/Region.zig");
const ListState = @import("../widgets/ListState.zig");

const Style = terminal_module.Style;

/// The most columns of a table.
pub const columns_max = 32;

/// The settings of `writeList`.
pub const ListOptions = struct {
    /// The style of each item.
    style: Style = .{},
    /// The style of the selected row, across the full width.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// Comes before the selected item. The other items get the same space.
    marker: []const u8 = "",
};

/// The settings of `writeTable`.
pub const TableOptions = struct {
    /// One width for each column. At most `columns_max`.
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
};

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
    const range = state.view(items.len, area.rows);
    for (items[range.start..range.end], range.start..) |item, index| {
        const line = area.row(@intCast(index - range.start));
        const chosen = index == state.selected;
        const style = if (chosen) options.selected_style else options.style;
        if (chosen) line.fill(" ", style);
        var column: u16 = 0;
        if (options.marker.len > 0) {
            const marker = line.sub(.{ .row = 0, .column = 0 }, .{ .rows = 1, .columns = line.columns });
            column = marker.printAt(.{}, options.marker, style);
            if (!chosen) marker.sub(.{}, .{ .rows = 1, .columns = column }).fill(" ", style);
        }
        _ = line.printAt(.{ .column = column }, item, style);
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
    const head: u16 = @intFromBool(options.header.len > 0);
    if (head == 1) writeCells(area.row(0), options.header, sizes, options.gap, options.header_style);

    const body = area.sub(.{ .row = head }, .{ .rows = area.rows, .columns = area.columns });
    const range = state.view(rows.len, body.rows);
    for (rows[range.start..range.end], range.start..) |cells, index| {
        const line = body.row(@intCast(index - range.start));
        const chosen = index == state.selected;
        const style = if (chosen) options.selected_style else options.style;
        if (chosen) line.fill(" ", style);
        writeCells(line, cells, sizes, options.gap, style);
    }
}

/// Gives the width of each column, without the gaps.
fn columnSizes(total: u16, options: TableOptions, storage: *[columns_max]u16) []u16 {
    std.debug.assert(options.widths.len <= columns_max);
    const sizes = storage[0..options.widths.len];
    const gaps = @as(u32, options.gap) * @as(u32, @intCast(options.widths.len -| 1));
    layout.split(u16, @intCast(total -| gaps), options.widths, sizes);

    return sizes;
}

fn writeCells(line: Region, cells: []const []const u8, sizes: []const u16, gap: u16, style: Style) void {
    var column: u16 = 0;
    for (cells[0..@min(cells.len, sizes.len)], sizes[0..@min(cells.len, sizes.len)]) |cell, size| {
        line.sub(.{ .column = column }, .{ .rows = 1, .columns = size }).print(cell, style);
        column +|= size +| gap;
    }
}
