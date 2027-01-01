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
/// The lines that one step of the wheel moves. A trackpad sends many steps.
wheel_lines: u8 = 1,
/// The half rows from the top of the thumb to the place that the user holds.
grip: usize = 0,
/// The text and the widths that `starts` is for.
key: ?Key = null,
/// Where each `stride`th line starts in the text, so that a draw does not read
/// all of the text before the view.
starts: [starts_max]usize = undefined,
starts_len: usize = 0,
stride: usize = 1,

const starts_max = 128;

const Key = struct { hash: u64, len: usize, width: u16, tab_width: u8 };

/// The settings of `draw`.
pub const DrawOptions = struct {
    /// The style of the text.
    style: terminal_module.Style = .{},
    /// The cells between two tab stops. 0 shows a tab as one space.
    tab_width: u8 = 4,
    /// Shows a bar at the right side when the text does not fit.
    scrollbar: ?scrollbar.ScrollbarOptions = .{},
};

/// Writes the part of `text` that the view shows. It wraps all of the text only
/// when the text or the width changed, so a scroll stays fast for a long text.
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
    /// The style, the tabs and the bar.
    options: DrawOptions,
) void {
    // The bar takes a column only when the text is taller than the view.
    const has_bar = options.scrollbar != null and area.columns > 1 and
        isTaller(text, area, options.tab_width);
    const width = area.columns - @intFromBool(has_bar);
    view.index(text, width, options.tab_width);
    view.page = area.rows;
    const end = view.total -| view.page;
    view.offset = if (view.follow) end else @min(view.offset, end);
    view.bounds = area.rect();
    view.bar = null;

    view.drawLines(area, text, width, options);
    if (has_bar) {
        const bar = area.sub(.{ .column = width }, .{ .rows = area.rows, .columns = 1 });
        view.bar = bar.rect();
        scrollbar.writeScrollbar(bar, view.scroll(), options.scrollbar.?);
    }
}

fn isTaller(text: []const u8, area: Region, tab_width: u8) bool {
    var lines: Lines = .{ .text = text, .width = area.columns, .tab_width = tab_width };
    for (0..area.rows) |_| {
        if (lines.next() == null) return false;
    }

    return lines.next() != null;
}

/// Counts the lines, and keeps where some of them start.
fn index(view: *TextView, text: []const u8, width: u16, tab_width: u8) void {
    const key: Key = .{ .hash = std.hash.Wyhash.hash(0, text), .len = text.len, .width = width, .tab_width = tab_width };
    if (view.key) |old| {
        if (std.meta.eql(old, key)) return;
    }
    view.key = key;
    view.total = 0;
    view.stride = 1;
    view.starts_len = 0;
    var lines: Lines = .{ .text = text, .width = width, .tab_width = tab_width };
    var start: usize = 0;
    while (lines.next()) |_| : (view.total += 1) {
        if (view.total % view.stride == 0) view.keep(start);
        start = text.len - lines.text.len;
    }
}

/// Adds a start. When the list is full, it keeps each second one.
fn keep(view: *TextView, start: usize) void {
    if (view.starts_len == starts_max) {
        for (0..starts_max / 2) |at| view.starts[at] = view.starts[at * 2];
        view.starts_len = starts_max / 2;
        view.stride *= 2;
    }
    view.starts[view.starts_len] = start;
    view.starts_len += 1;
}

fn drawLines(view: *const TextView, area: Region, text: []const u8, width: u16, options: DrawOptions) void {
    if (view.total == 0) return;
    const from = view.offset / view.stride;
    var lines: Lines = .{ .text = text[view.starts[from]..], .width = width, .tab_width = options.tab_width };
    var number = from * view.stride;
    while (lines.next()) |line| : (number += 1) {
        if (number < view.offset) continue;
        if (number - view.offset >= area.rows) break;
        const row = area.row(@intCast(number - view.offset));
        drawLine(row.sub(.{}, .{ .rows = 1, .columns = width }), line, options);
    }
}

/// Writes one line, with each tab up to the next tab stop.
fn drawLine(row: Region, line: []const u8, options: DrawOptions) void {
    if (options.tab_width == 0) return row.print(line, options.style);
    var column: u16 = 0;
    var parts = std.mem.splitScalar(u8, line, '\t');
    while (parts.next()) |part| {
        column = row.printAt(.{ .column = column }, part, options.style);
        if (parts.index == null) break;
        column +|= options.tab_width - column % options.tab_width;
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
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => false,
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
            const lines: isize = view.wheel_lines;
            view.move(if (mouse.action == .scroll_up) -lines else lines);
        },
        .press => {
            view.dragging = if (view.bar) |bar| bar.contains(point) else false;
            if (!view.dragging) return false;
            view.press(mouse.position.row);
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

/// Takes hold of the thumb. A press on the thumb does not move the view. A press
/// on the line moves the middle of the thumb there.
fn press(view: *TextView, row: u16) void {
    const bar = view.bar orelse return;
    const place = scrollbar.thumb(@intCast(bar.size.height), view.scroll()) orelse return;
    const half = halfRow(bar, row);
    // The thumb is on this cell when it covers one of its halves.
    if (half >= place.start and half - 1 < place.start + place.len) {
        view.grip = half - place.start;
        return;
    }
    view.grip = place.len / 2;
    view.seek(row);
}

/// Moves the view so that the thumb stays under the pointer.
fn seek(view: *TextView, row: u16) void {
    const bar = view.bar orelse return;
    const rows: usize = @intCast(bar.size.height);
    const place = scrollbar.thumb(rows, view.scroll()) orelse return;
    const room = rows * 2 - place.len;
    if (room == 0) return;
    const start = @min(halfRow(bar, row) -| view.grip, room);
    view.follow = false;
    view.offset = (start * (view.total - view.page) + room / 2) / room;
}

/// The half row of the middle of a cell of the bar.
fn halfRow(bar: Region.Rect, row: u16) usize {
    const inside: usize = @intCast(std.math.clamp(@as(i32, row) - bar.origin.y, 0, bar.size.height - 1));

    return inside * 2 + 1;
}
