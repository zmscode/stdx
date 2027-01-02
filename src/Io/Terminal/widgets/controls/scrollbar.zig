//! A bar that shows which part of a long text or list is on the screen.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;

// docs:context const bar: stdx.Io.Terminal.Region = undefined;

/// The settings of `writeScrollbar`.
///
/// ```zig
/// const options: ScrollbarOptions = .{ .thumb_style = .{ .bold = true } };
/// ```
pub const ScrollbarOptions = struct {
    /// The style of the line behind the thumb.
    track_style: Style = .{ .dim = true },
    /// The style of the part that shows where the view is.
    thumb_style: Style = .{},
};

/// Where a view is in its content.
///
/// ```zig
/// const scroll: Scroll = .{ .offset = 20, .page = 10, .total = 90 };
/// ```
pub const Scroll = struct {
    /// The first line of the view.
    offset: usize,
    /// The lines of the view.
    page: usize,
    /// All lines.
    total: usize,
};

/// The part of a bar that the thumb covers, in half rows from the top. The thumb
/// is the part that shows where the view is.
///
/// ```zig
/// const place: Thumb = .{ .start = 4, .len = 2 }; // the third row
/// ```
pub const Thumb = struct {
    /// The first half row.
    start: usize,
    /// The number of half rows, at least 2.
    len: usize,
};

/// Gives the place of the thumb in a bar of `rows` rows. Each row has two halves,
/// so the thumb moves in smaller steps.
///
/// ```zig
/// const place = thumb(10, .{ .offset = 20, .page = 10, .total = 90 });
/// ```
///
/// Returns the thumb, or `null` when all of the content fits or `rows` is 0. Very
/// large numbers overflow, and stop the program in a safe build: `rows` * 2 *
/// `total` must fit in a `usize`.
pub fn thumb(
    /// The rows of the bar.
    rows: usize,
    /// Where the view is.
    scroll: Scroll,
) ?Thumb {
    if (rows == 0 or scroll.total <= scroll.page) return null;
    const halves = rows * 2;
    const len = std.math.clamp(rounded(halves, scroll.page, scroll.total), 2, halves);
    const last = scroll.total - scroll.page;
    const start = rounded(halves - len, @min(scroll.offset, last), last);

    return .{ .start = start, .len = len };
}

/// Gives `scale * part / whole`, to the nearest whole number. `scale * part` must
/// fit in a `usize`.
fn rounded(
    /// The result for a whole `part`.
    scale: usize,
    /// The part.
    part: usize,
    /// The whole, not 0.
    whole: usize,
) usize {
    return (scale * part + whole / 2) / whole;
}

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
    const place = thumb(area.rows, scroll) orelse return;
    for (0..area.rows) |row| {
        const top = row * 2 >= place.start and row * 2 < place.start + place.len;
        const bottom = row * 2 + 1 >= place.start and row * 2 + 1 < place.start + place.len;
        // A thin line, a thick line, or half of each.
        const glyphs = [2][2][]const u8{ .{ "│", "╽" }, .{ "╿", "┃" } };
        const glyph = glyphs[@intFromBool(top)][@intFromBool(bottom)];
        _ = area.printAt(
            .{ .row = @intCast(row) },
            glyph,
            if (top or bottom) options.thumb_style else options.track_style,
        );
    }
}
