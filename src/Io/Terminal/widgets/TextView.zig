//! Long text that wraps and scrolls, such as a log, a file or a message.
//!
//! ```zig
//! var view: stdx.Io.Terminal.TextView = .{};
//! // For each event:
//! if (view.handle(event)) continue;
//! // In each frame:
//! view.draw(area, log_text, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../terminal.zig");
const input_parser = @import("../input/input_parser.zig");
const scrollbar = @import("../draw/scrollbar.zig");
const Region = @import("../screen/Region.zig");
const Lines = @import("../screen/wrap.zig").Lines;

const TextView = @This();

/// The first line of the view. A line is a line of the screen, after the wrap.
offset: usize = 0,
/// Keeps the view at the end, for a log that grows. A move up stops it, and End
/// starts it again.
follow: bool = false,
/// The lines of the last `draw`.
total: usize = 0,
/// The rows of the last `draw`.
page: usize = 1,
/// Where the last `draw` was, and where its bar was.
bounds: ?Region.Rect = null,
bar: ?Region.Rect = null,
/// `true` while the user drags the bar.
dragging: bool = false,

/// The lines that one step of the wheel moves.
const wheel_lines = 3;

/// The settings of `draw`.
pub const DrawOptions = struct {
    /// The style of the text.
    style: terminal_module.Style = .{},
    /// Shows a bar at the right side when the text does not fit.
    scrollbar: ?scrollbar.ScrollbarOptions = .{},
};

/// Writes the part of `text` that the view shows. Each call reads all of the text
/// to count its lines, so keep it below some megabytes.
///
/// ```zig
/// view.draw(area, file_text, .{ .style = .{ .dim = true } });
/// ```
pub fn draw(
    /// The view. It keeps the offset inside the text.
    view: *TextView,
    /// Where to write.
    area: Region,
    /// UTF-8 text.
    text: []const u8,
    /// The style and the bar.
    options: DrawOptions,
) void {
    var width = area.columns;
    var total = count(text, width);
    const has_bar = options.scrollbar != null and total > area.rows and width > 1;
    if (has_bar) {
        width -= 1;
        total = count(text, width);
    }
    view.total = total;
    view.page = area.rows;
    const end = total -| view.page;
    view.offset = if (view.follow) end else @min(view.offset, end);
    view.bounds = area.rect();
    view.bar = null;

    var lines: Lines = .{ .text = text, .width = width };
    var index: usize = 0;
    while (lines.next()) |line| : (index += 1) {
        if (index < view.offset) continue;
        if (index - view.offset >= area.rows) break;
        area.row(@intCast(index - view.offset)).print(line, options.style);
    }
    if (has_bar) {
        const bar = area.sub(.{ .column = width }, .{ .rows = area.rows, .columns = 1 });
        view.bar = bar.rect();
        scrollbar.writeScrollbar(bar, view.scroll(), options.scrollbar.?);
    }
}

/// Gives the position, for `draw.writeScrollbar` or for a line such as "3/40".
///
/// ```zig
/// const at = view.scroll();
/// ```
///
/// Returns the offset, the rows and the lines of the last `draw`.
pub fn scroll(
    /// The view.
    view: TextView,
) scrollbar.Scroll {
    return .{ .offset = view.offset, .page = view.page, .total = view.total };
}

/// Moves the view by `lines`, down when it is more than 0.
///
/// ```zig
/// view.move(-1);
/// ```
pub fn move(
    /// The view.
    view: *TextView,
    /// How far, and which way.
    lines: isize,
) void {
    if (lines < 0) view.follow = false;
    const distance = @abs(lines);
    const wanted = if (lines < 0) view.offset -| distance else view.offset +| distance;
    view.offset = @min(wanted, view.total -| view.page);
}

/// Scrolls with the arrow, page, Home and End keys, with the wheel over the view,
/// and with a drag of the bar. Give it key events only while the view has the
/// focus.
///
/// ```zig
/// if (view.handle(event)) continue;
/// ```
///
/// Returns `true` when it used the event.
pub fn handle(
    /// The view.
    view: *TextView,
    /// The event.
    event: input_parser.Event,
) bool {
    return switch (event) {
        .key => |key| view.handleKey(key),
        .mouse => |mouse| view.handleMouse(mouse),
        .resize, .focus, .colour_scheme, .text, .unknown => false,
    };
}

fn handleKey(view: *TextView, key: input_parser.Key) bool {
    if (!std.meta.eql(key.mods, .{})) return false;
    const page: isize = @intCast(view.page);
    switch (key.code) {
        .up => view.move(-1),
        .down => view.move(1),
        .page_up => view.move(-page),
        .page_down => view.move(page),
        .home => view.move(-@as(isize, @intCast(view.offset))),
        .end => {
            view.offset = view.total -| view.page;
            view.follow = true;
        },
        // lint:allow switch_else: each other key does not scroll.
        else => return false,
    }

    return true;
}

fn handleMouse(view: *TextView, mouse: input_parser.Mouse) bool {
    const point: Region.Point = .{ .x = mouse.position.column, .y = mouse.position.row };
    const is_over = if (view.bounds) |bounds| bounds.contains(point) else false;
    switch (mouse.action) {
        .scroll_up, .scroll_down => {
            if (!is_over) return false;
            view.move(if (mouse.action == .scroll_up) -wheel_lines else wheel_lines);
        },
        .press => {
            view.dragging = if (view.bar) |bar| bar.contains(point) else false;
            if (!view.dragging) return false;
            view.seek(mouse.position.row);
        },
        .drag => {
            if (!view.dragging) return false;
            view.seek(mouse.position.row);
        },
        .release, .move => {
            const was = view.dragging;
            view.dragging = false;

            return was;
        },
    }

    return true;
}

/// Moves the view to the place of `row` on the bar.
fn seek(view: *TextView, row: u16) void {
    const bar = view.bar orelse return;
    const height: usize = @intCast(bar.size.height);
    if (height < 2) return;
    const inside: usize = @intCast(std.math.clamp(@as(i32, row) - bar.origin.y, 0, bar.size.height - 1));
    const end = view.total -| view.page;
    view.follow = false;
    view.offset = inside * end / (height - 1);
}

fn count(text: []const u8, width: u16) usize {
    var lines: Lines = .{ .text = text, .width = width };
    var total: usize = 0;
    while (lines.next()) |_| total += 1;

    return total;
}
