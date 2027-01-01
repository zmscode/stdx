//! A bar that shows which part of a long text or list is on the screen.

const terminal_module = @import("../terminal.zig");
const Region = @import("../screen/Region.zig");

const Style = terminal_module.Style;

/// The settings of `writeScrollbar`.
pub const ScrollbarOptions = struct {
    /// The style of the line behind the thumb.
    track_style: Style = .{ .dim = true },
    /// The style of the part that shows where the view is.
    thumb_style: Style = .{},
};

/// Where a view is in its content.
pub const Scroll = struct {
    /// The first line of the view.
    offset: usize,
    /// The lines of the view.
    page: usize,
    /// All lines.
    total: usize,
};

/// Writes a vertical bar into the first column of `area`. When all of the content
/// fits, it writes nothing.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeScrollbar(bar, .{ .offset = 20, .page = 10, .total = 90 }, .{});
/// ```
pub fn writeScrollbar(
    /// One column, as tall as the view.
    area: Region,
    /// Where the view is.
    scroll: Scroll,
    /// The styles.
    options: ScrollbarOptions,
) void {
    const rows: usize = area.rows;
    if (rows == 0 or scroll.total <= scroll.page) return;
    const length = @max(rows * scroll.page / scroll.total, 1);
    const last = scroll.total - scroll.page;
    const start = @min(scroll.offset, last) * (rows - @min(length, rows)) / last;
    for (0..rows) |row| {
        const is_thumb = row >= start and row < start + length;
        _ = area.printAt(
            .{ .row = @intCast(row) },
            if (is_thumb) "┃" else "│",
            if (is_thumb) options.thumb_style else options.track_style,
        );
    }
}
