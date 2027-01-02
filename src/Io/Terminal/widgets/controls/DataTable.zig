//! A table that the user sorts, filters and moves through. It has a header band
//! with a rule, lines between the columns, stripes, and a selected row. The
//! selection stays on the same row of the data when new values change the order.
//!
//! ```zig
//! const DataTable = stdx.Io.Terminal.DataTable;
//! const columns: []const DataTable.Column = &.{
//!     .{ .title = "service" },
//!     .{ .title = "cpu", .width = .{ .fixed = 5 }, .alignment = .right },
//! };
//! var table: DataTable = .{};
//! var order: [100]usize = undefined;
//! // In each frame:
//! const shown = table.arrange(rows, filter, &order);
//! table.draw(area, columns, rows, shown, .{});
//! // For each event:
//! _ = table.handle(key, columns.len, rows, shown);
//! _ = table.click(mouse, columns.len, rows, shown);
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const layout = @import("../../../../math/layout.zig");
const Region = @import("../../screen/Region.zig");
const Canvas = @import("../canvas.zig").Canvas;
const safe = @import("../text/safe.zig");
const scrollbar = @import("scrollbar.zig");
const ListState = @import("ListState.zig");
const Alignment = @import("../layout/rule.zig").Alignment;

const Style = terminal_module.Style;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;
// docs:context const rows: []const stdx.Io.Terminal.DataTable.Row = &.{};
// docs:context const columns: []const stdx.Io.Terminal.DataTable.Column = &.{};
// docs:context const filter: []const u8 = "";
// docs:context const shown: []const usize = &.{};
// docs:context var table: stdx.Io.Terminal.DataTable = undefined;
// docs:context var services: []const []const u8 = undefined;
// docs:context var open: *const fn ([]const u8) void = undefined;
// docs:context const theme_options: stdx.Io.Terminal.DataTable.DrawOptions = .{};

/// The type of this file: the state of one table.
const DataTable = @This();

/// The most columns of a table. More fail an assertion.
pub const columns_max = 16;

/// One cell.
///
/// ```zig
/// const cell: stdx.Io.Terminal.DataTable.Cell = .{ .text = "12 ms", .key = 12 };
/// ```
pub const Cell = struct {
    /// What shows. A control character shows as `?`.
    text: []const u8,
    /// The colour of the text and its shape. The background of the row stays.
    style: ?Style = null,
    /// The number to sort by. Without it in both cells, the text decides.
    key: ?f64 = null,
};

/// One row of the data.
///
/// ```zig
/// const row: stdx.Io.Terminal.DataTable.Row = .{ .id = 7, .cells = &.{.{ .text = "api" }} };
/// ```
pub const Row = struct {
    /// The cells, from the left.
    cells: []const Cell,
    /// Names the row, so the selection stays on it when the data changes. 0 means
    /// that the row has no name, and then the place stays.
    id: u64 = 0,
};

/// One column.
///
/// ```zig
/// const column: stdx.Io.Terminal.DataTable.Column = .{ .title = "p99", .width = .{ .fixed = 6 }, .hide_below = 50 };
/// ```
pub const Column = struct {
    /// The name in the header.
    title: []const u8,
    /// The cells of its text.
    width: layout.Length = .fill,
    /// Where the title and the cells go.
    alignment: Alignment = .left,
    /// The column does not show in a table with fewer cells across.
    hide_below: u16 = 0,
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.DataTable.DrawOptions = .{ .focused = false };
/// ```
pub const DrawOptions = struct {
    /// The header band.
    header_style: Style = .{ .bold = true },
    /// The rows.
    style: Style = .{},
    /// Each second row. `null` gives no stripes.
    stripe_style: ?Style = null,
    /// The selected row.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// The cell of the sorted column in the selected row. `null` means `selected_style`.
    selected_sort_style: ?Style = null,
    /// The lines between the columns and below the header.
    line_style: Style = .{ .dim = true },
    /// The title of the sorted column, and its arrow.
    sort_style: Style = .{ .bold = true, .underline = true },
    /// A table without the focus has no bold selection.
    focused: bool = true,
    /// Uses ASCII characters only.
    ascii: bool = false,
};

/// The selected row and the first row that shows.
list: ListState = .{},
/// The column that orders the rows.
sort_column: usize = 0,
/// `true` for the largest first.
descending: bool = false,
/// The `Row.id` of the selected row, or 0.
selected_id: u64 = 0,
/// Where `draw` put the table, for clicks.
bounds: ?Region.Rect = null,
/// The first cell after each column, from the left of the table. 0 for a column
/// that does not show.
ends: [columns_max]u16 = @splat(0),

/// Orders the rows that match a filter, and puts the selection on the row of
/// `selected_id`. Call it before `draw`, each time the data or the filter changes.
///
/// ```zig
/// var order: [100]usize = undefined;
/// const shown = table.arrange(rows, "api", &order);
/// ```
///
/// Returns the indices into `rows`, in the order to show. They are a part of
/// `buffer`. Rows past the length of `buffer` do not show.
pub fn arrange(
    /// The table.
    table: *DataTable,
    /// The data.
    rows: []const Row,
    /// Text that one cell of a row must hold, in any case of letters. `""` keeps
    /// all rows.
    filter: []const u8,
    /// Gets the indices.
    buffer: []usize,
) []usize {
    var count: usize = 0;
    for (rows, 0..) |row, index| {
        if (count == buffer.len) break;
        if (!matches(row, filter)) continue;
        buffer[count] = index;
        count += 1;
    }
    const shown = buffer[0..count];
    std.mem.sortUnstable(usize, shown, Order{ .table = table, .rows = rows }, Order.lessThan);
    if (table.selected_id != 0) {
        for (shown, 0..) |index, place| {
            if (rows[index].id == table.selected_id) table.list.selected = place;
        }
    }
    table.list.select(table.list.selected, count);

    return shown;
}

/// Tells if a row holds the text of the filter.
fn matches(
    /// The row.
    row: Row,
    /// The text, or `""`.
    filter: []const u8,
) bool {
    if (filter.len == 0) return true;
    for (row.cells) |cell| {
        if (std.ascii.findIgnoreCase(cell.text, filter) != null) return true;
    }

    return false;
}

/// What the sort compares.
const Order = struct {
    /// The column and the direction.
    table: *const DataTable,
    /// The data.
    rows: []const Row,

    /// Tells if the row at `one` comes before the row at `two`. Equal rows keep
    /// the order of the data.
    fn lessThan(
        /// The order.
        order: Order,
        /// An index of a row.
        one: usize,
        /// Another index.
        two: usize,
    ) bool {
        const result = compare(order.rows[one], order.rows[two], order.table.sort_column);
        if (result == .eq) return one < two;

        return (result == .lt) != order.table.descending;
    }
};

/// Compares two rows by one column: by the keys if both have one, else by the
/// text.
fn compare(
    /// A row.
    one: Row,
    /// Another row.
    two: Row,
    /// The column.
    column: usize,
) std.math.Order {
    const first: Cell = if (column < one.cells.len) one.cells[column] else .{ .text = "" };
    const second: Cell = if (column < two.cells.len) two.cells[column] else .{ .text = "" };
    if (first.key) |key| {
        if (second.key) |other| return std.math.order(key, other);
    }

    return std.ascii.orderIgnoreCase(first.text, second.text);
}

/// Sorts by a column. The same column again reverses the order.
///
/// ```zig
/// table.sortBy(2);
/// ```
pub fn sortBy(
    /// The table.
    table: *DataTable,
    /// The column, from 0.
    column: usize,
) void {
    if (column == table.sort_column) {
        table.descending = !table.descending;
    } else {
        table.sort_column = column;
        table.descending = false;
    }
}

/// Selects the row at a place of the shown rows.
fn choose(
    /// The table.
    table: *DataTable,
    /// The place.
    place: usize,
    /// The data.
    rows: []const Row,
    /// The result of `arrange`.
    shown: []const usize,
) void {
    table.list.select(place, shown.len);
    if (shown.len > 0) table.selected_id = rows[shown[table.list.selected]].id;
}

/// Gives the selected row.
///
/// ```zig
/// if (table.selectedRow(shown)) |index| open(services[index]);
/// ```
///
/// Returns its index into `rows`, or `null` when no row shows.
pub fn selectedRow(
    /// The table.
    table: DataTable,
    /// The result of `arrange`.
    shown: []const usize,
) ?usize {
    if (shown.len == 0) return null;

    return shown[@min(table.list.selected, shown.len - 1)];
}

/// Takes a key. Up, Down, PageUp, PageDown, Home and End move the selection.
/// Left and Right sort by the next column, and `r` reverses the order.
///
/// ```zig
/// if (table.handle(key, columns.len, rows, shown)) continue;
/// ```
///
/// Returns `true` when the table used the key.
pub fn handle(
    /// The table.
    table: *DataTable,
    /// The key.
    key: input_parser.Key,
    /// The number of columns.
    column_count: usize,
    /// The data.
    rows: []const Row,
    /// The result of `arrange`.
    shown: []const usize,
) bool {
    const last = column_count -| 1;
    if (std.meta.eql(key, .left) or std.meta.eql(key, .right)) {
        const next = if (std.meta.eql(key, .left)) table.sort_column -| 1 else @min(table.sort_column + 1, last);
        if (next != table.sort_column) table.sortBy(next);

        return true;
    }
    if (std.meta.eql(key, input_parser.Key.char('r'))) {
        table.descending = !table.descending;

        return true;
    }
    var moved = table.list;
    if (!moved.handle(key, shown.len)) return false;
    table.choose(moved.selected, rows, shown);

    return true;
}

/// Takes a mouse event on the table that `draw` made. A click on a title sorts by
/// that column, a click on a row selects it, and the wheel moves.
///
/// ```zig
/// if (table.click(mouse, columns.len, rows, shown)) continue;
/// ```
///
/// Returns `true` when the table used the event.
pub fn click(
    /// The table.
    table: *DataTable,
    /// The event.
    mouse: input_parser.Mouse,
    /// The number of columns.
    column_count: usize,
    /// The data.
    rows: []const Row,
    /// The result of `arrange`.
    shown: []const usize,
) bool {
    const bounds = table.bounds orelse return false;
    const position = mouse.position;
    if (!bounds.contains(.{ .x = position.column, .y = position.row })) return false;
    switch (mouse.action) {
        .scroll_up, .scroll_down => {
            const place = if (mouse.action == .scroll_up) table.list.selected -| 1 else table.list.selected + 1;
            table.choose(place, rows, shown);
        },
        .press => {
            const row: i32 = @as(i32, position.row) - bounds.origin.y;
            const column: i32 = @as(i32, position.column) - bounds.origin.x;
            if (row == 0) {
                table.sortAt(column, column_count);
            } else if (row >= 2 and table.list.offset + @as(usize, @intCast(row - 2)) < shown.len) {
                table.choose(table.list.offset + @as(usize, @intCast(row - 2)), rows, shown);
            }
        },
        .release, .drag, .move => return false,
    }

    return true;
}

/// Sorts by the column of a cell of the header.
fn sortAt(
    /// The table.
    table: *DataTable,
    /// The cell from the left.
    column: i32,
    /// The number of columns.
    column_count: usize,
) void {
    for (table.ends[0..@min(column_count, columns_max)], 0..) |end, index| {
        if (end != 0 and column < end) return table.sortBy(index);
    }
}

/// The cells of one column of a frame.
const Span = struct {
    /// The index of the column.
    index: usize,
    /// The first cell of its text.
    start: u16,
    /// The cells of its text.
    width: u16,
};

/// Gives a place and a width to each column that shows.
fn fit(
    /// The columns.
    columns: []const Column,
    /// The cells of the table.
    total: u16,
    /// Gets the spans.
    spans: *[columns_max]Span,
) []Span {
    var lengths: [columns_max]layout.Length = undefined;
    var count: usize = 0;
    for (columns, 0..) |column, index| {
        if (total < column.hide_below) continue;
        spans[count] = .{ .index = index, .start = 0, .width = 0 };
        lengths[count] = column.width;
        count += 1;
    }
    var widths: [columns_max]u16 = undefined;
    // A cell at each side, and 3 between two columns.
    const taken: u16 = @intCast(2 + 3 * (count -| 1));
    layout.split(u16, total -| taken, lengths[0..count], widths[0..count]);
    var start: u16 = 1;
    for (spans[0..count], widths[0..count]) |*span, width| {
        span.start = start;
        span.width = width;
        start +|= width + 3;
    }

    return spans[0..count];
}

/// Draws the header, a rule, and the rows that fit.
///
/// ```zig
/// table.draw(area, columns, rows, shown, theme_options);
/// ```
///
/// Asserts that there are at most `columns_max` columns.
pub fn draw(
    /// The table.
    table: *DataTable,
    /// Where it goes.
    area: Region,
    /// The columns.
    columns: []const Column,
    /// The data.
    rows: []const Row,
    /// The result of `arrange`.
    shown: []const usize,
    /// The styles.
    options: DrawOptions,
) void {
    std.debug.assert(columns.len <= columns_max);
    table.bounds = area.rect();
    const page: u16 = area.rows -| 2;
    const has_bar = shown.len > page;
    var storage: [columns_max]Span = undefined;
    const spans = fit(columns, area.columns -| @intFromBool(has_bar), &storage);
    table.ends = @splat(0);
    for (spans) |span| table.ends[span.index] = span.start + span.width + 2;
    table.drawHeader(area, columns, spans, options);

    const range = table.list.view(shown.len, page);
    const body = area.sub(.{ .row = 2 }, .{ .rows = page, .columns = area.columns });
    for (0..body.rows) |line_index| {
        const place = range.start + line_index;
        const row: ?Row = if (place < range.end) rows[shown[place]] else null;
        table.drawRow(body.row(@intCast(line_index)), columns, spans, row, place, options);
    }
    if (has_bar) {
        const bar = body.sub(.{ .column = area.columns -| 1 }, .{ .rows = body.rows, .columns = 1 });
        scrollbar.writeScrollbar(bar, .{ .offset = range.start, .page = page, .total = shown.len }, .{
            .track_style = options.line_style,
            .thumb_style = options.sort_style,
        });
    }
}

/// Draws the titles and the rule below them.
fn drawHeader(
    /// The table.
    table: *const DataTable,
    /// The whole table.
    area: Region,
    /// The columns.
    columns: []const Column,
    /// Those that show.
    spans: []const Span,
    /// The styles.
    options: DrawOptions,
) void {
    const head = area.row(0);
    head.fill(" ", options.header_style);
    const rule = area.row(1);
    rule.fill(if (options.ascii) "-" else "─", options.line_style);
    var line_style = options.line_style;
    line_style.background = options.header_style.background;
    for (spans, 0..) |span, at| {
        const column = columns[span.index];
        const sorted = span.index == table.sort_column;
        var style = options.header_style;
        if (sorted) style = over(options.header_style, options.sort_style);
        var buffer: [64]u8 = undefined;
        const arrows: [2][]const u8 = if (options.ascii) .{ " ^", " v" } else .{ " ▲", " ▼" };
        const arrow: []const u8 = if (sorted) arrows[@intFromBool(table.descending)] else "";
        // A title too long for the buffer loses the arrow.
        const title = std.fmt.bufPrint(&buffer, "{s}{s}", .{ column.title, arrow }) catch column.title;
        writeAligned(head, span, title, column.alignment, style);
        if (at == 0) continue;
        _ = head.printAt(.{ .column = span.start - 2 }, if (options.ascii) "|" else "│", line_style);
        _ = rule.printAt(.{ .column = span.start - 2 }, if (options.ascii) "+" else "┼", options.line_style);
    }
}

/// Draws one row, or an empty line with the lines between the columns.
fn drawRow(
    /// The table.
    table: *const DataTable,
    /// The line.
    line: Region,
    /// The columns.
    columns: []const Column,
    /// Those that show.
    spans: []const Span,
    /// The data, or `null` past the last row.
    row: ?Row,
    /// The place of the row among the shown ones.
    place: usize,
    /// The styles.
    options: DrawOptions,
) void {
    const selected = row != null and place == table.list.selected;
    var style = options.style;
    if (row != null and place % 2 == 1) style = options.stripe_style orelse style;
    if (selected) style = options.selected_style;
    if (selected and !options.focused) style.bold = false;
    line.fill(" ", style);
    for (spans, 0..) |span, at| {
        const column = columns[span.index];
        if (at > 0) {
            var between = options.line_style;
            between.background = style.background;
            _ = line.printAt(.{ .column = span.start - 2 }, if (options.ascii) "|" else "│", between);
        }
        const data = row orelse continue;
        if (span.index >= data.cells.len) continue;
        const cell = data.cells[span.index];
        var cell_style = if (cell.style) |own| over(style, own) else style;
        // The selected row keeps its own text colour, so that it stays readable.
        if (selected) cell_style.foreground = style.foreground;
        if (selected and span.index == table.sort_column) {
            cell_style = options.selected_sort_style orelse cell_style;
            const part: Region = line.sub(.{ .column = span.start - 1 }, .{ .rows = 1, .columns = span.width + 2 });
            part.fill(" ", cell_style);
        }
        writeAligned(line, span, cell.text, column.alignment, cell_style);
    }
}

/// Puts the colour and the shape of `top` on `base`, and keeps the background.
fn over(
    /// The style of the row.
    base: Style,
    /// The style of the cell.
    top: Style,
) Style {
    var style = base;
    if (top.foreground != .default) style.foreground = top.foreground;
    style.bold = base.bold or top.bold;
    style.dim = top.dim;
    style.italic = top.italic;
    style.underline = top.underline;

    return style;
}

/// Writes text in the cells of a column. Text that does not fit ends with `…`.
fn writeAligned(
    /// The line.
    line: Region,
    /// The column.
    span: Span,
    /// Any bytes.
    text: []const u8,
    /// Where it goes in the column.
    alignment: Alignment,
    /// How it looks.
    style: Style,
) void {
    var buffer: [safe.line_len_max]u8 = undefined;
    const short = safe.truncate(&buffer, text, span.width, .{});
    const free: u16 = span.width -| @as(u16, @intCast(safe.safeWidth(short)));
    const indent: u16 = switch (alignment) {
        .left => 0,
        .centre => free / 2,
        .right => free,
    };
    var canvas: Canvas = .of(line.sub(.{ .column = span.start + indent }, .{ .rows = 1, .columns = span.width - indent }));
    // A region has no errors.
    canvas.text(short, style) catch unreachable;
}
