//! The position of a view of rows, and the keys and the wheel that move it.
//! `CodeBlock` and `DiffView` use it.
//!
//! ```zig
//! var scroller: stdx.Io.Terminal.Scroller = .{};
//! if (scroller.handle(event)) continue;
//! ```

const std = @import("std");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const scrollbar = @import("../controls/scrollbar.zig");

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const bar: stdx.Io.Terminal.Region = undefined;
// docs:context const line_count: usize = 0;
// docs:context var scroller: stdx.Io.Terminal.Scroller = undefined;

/// The type of this file.
const Scroller = @This();

/// The first row in view, from 0.
offset: usize = 0,
/// The cells that the view is moved to the right.
column: usize = 0,
/// The rows of the content at the last draw.
total: usize = 0,
/// The rows of the view at the last draw.
page: usize = 1,
/// The largest `column` at the last draw.
column_max: usize = 0,
/// Where the last draw was, for the wheel. `null` before the first draw.
bounds: ?Region.Rect = null,
/// The rows that one step of the wheel moves.
wheel_lines: u8 = 1,

/// The cells of one press of Left or Right.
const columns_step = 8;

/// Moves the view by `lines`, down when it is more than 0. It stays inside the
/// content of the last draw.
///
/// ```zig
/// scroller.move(-1);
/// ```
pub fn move(
    /// The position.
    scroller: *Scroller,
    /// The number of rows. A negative number moves up.
    lines: isize,
) void {
    const distance = @abs(lines);
    const wanted = if (lines < 0) scroller.offset -| distance else scroller.offset +| distance;
    scroller.offset = @min(wanted, scroller.total -| scroller.page);
}

/// Keeps the position inside new content. The draw of a view calls it.
///
/// ```zig
/// scroller.fit(area.rect(), line_count, area.rows);
/// ```
pub fn fit(
    /// The position.
    scroller: *Scroller,
    /// Where the view is.
    bounds: Region.Rect,
    /// The rows of the content.
    total: usize,
    /// The rows of the view.
    page: usize,
) void {
    scroller.bounds = bounds;
    scroller.total = total;
    scroller.page = page;
    scroller.offset = @min(scroller.offset, total -| page);
}

/// Gives the position for `draw.writeScrollbar`.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeScrollbar(bar, scroller.scroll(), .{});
/// ```
///
/// Returns the offset, the page and the total.
pub fn scroll(
    /// The position.
    scroller: Scroller,
) scrollbar.Scroll {
    return .{ .offset = scroller.offset, .page = scroller.page, .total = scroller.total };
}

/// Scrolls with the arrow, page, Home and End keys, and with the wheel over the
/// view. A key with a modifier does nothing.
///
/// ```zig
/// if (scroller.handle(event)) continue;
/// ```
///
/// Returns `true` when it used the event, also when the view did not move.
pub fn handle(
    /// The position.
    scroller: *Scroller,
    /// The event.
    event: input_parser.Event,
) bool {
    return switch (event) {
        .key => |key| scroller.handleKey(key),
        .mouse => |mouse| scroller.handleMouse(mouse),
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => false,
    };
}

/// Does the part of `handle` for a key. Returns `true` when it used the key.
fn handleKey(
    /// The position.
    scroller: *Scroller,
    /// The key.
    key: input_parser.Key,
) bool {
    if (!std.meta.eql(key.mods, .{})) return false;
    const page: isize = @intCast(@min(scroller.page, std.math.maxInt(u16)));
    switch (key.code) {
        .up => scroller.move(-1),
        .down => scroller.move(1),
        .page_up => scroller.move(-page),
        .page_down => scroller.move(page),
        .left => scroller.column -|= columns_step,
        .right => scroller.column = @min(scroller.column +| columns_step, scroller.column_max),
        .home => {
            scroller.column = 0;
            scroller.offset = 0;
        },
        .end => scroller.offset = scroller.total -| scroller.page,
        // lint:allow switch_else: each other key does not scroll.
        else => return false,
    }

    return true;
}

/// Does the part of `handle` for the mouse. Returns `true` for a wheel step over
/// the view.
fn handleMouse(
    /// The position.
    scroller: *Scroller,
    /// The mouse event.
    mouse: input_parser.Mouse,
) bool {
    const bounds = scroller.bounds orelse return false;
    if (!bounds.contains(.{ .x = mouse.position.column, .y = mouse.position.row })) return false;
    const lines: isize = scroller.wheel_lines;
    switch (mouse.action) {
        .scroll_up => scroller.move(-lines),
        .scroll_down => scroller.move(lines),
        .press, .release, .drag, .move => return false,
    }

    return true;
}
