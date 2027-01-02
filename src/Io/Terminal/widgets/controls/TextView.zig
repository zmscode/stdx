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
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const scrollbar = @import("scrollbar.zig");
const glyph_module = @import("../../screen/glyph.zig");
const Region = @import("../../screen/Region.zig");
const Lines = @import("../../screen/wrap.zig").Lines;
const StyledText = @import("../../screen/StyledText.zig");
const drawText = @import("../../screen/line.zig").drawText;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var view: stdx.Io.Terminal.TextView = undefined;
// docs:context const log_text: []const u8 = "";
// docs:context const source: []const u8 = "";
// docs:context const file_text: []const u8 = "";
// docs:context const finding: struct { line: usize } = undefined;

/// The type of this file.
const TextView = @This();
const Style = terminal_module.Style;

/// The index of the first line of the view, from 0. A line is a line of the
/// screen, after the wrap.
offset: usize = 0,
/// Keeps the view at the end, for a log that grows. A move up, `show` or a drag
/// of the bar stops it, and End starts it again.
follow: bool = false,
/// The lines of the last `draw`.
total: usize = 0,
/// The rows of the last `draw`.
page: usize = 1,
/// Where the last `draw` was, in cells of the screen.
bounds: ?Region.Rect = null,
/// Where the last `draw` wrote the text, without the line numbers and the bar, in
/// cells of the screen. Give it to `Selection.allow`.
text_place: ?Region.Rect = null,
/// Where the bar of the last `draw` was, or `null` when it had no bar.
bar: ?Region.Rect = null,
/// `true` while the user drags the bar.
dragging: bool = false,
/// The lines that one step of the wheel moves. A trackpad sends many steps.
wheel_lines: u8 = 1,
/// The half rows from the top of the thumb to the place that the user holds.
grip: usize = 0,
/// The cells that the view is moved to the right, when it does not wrap.
column: usize = 0,
/// The line that `show` asked for. The next `draw` moves to it.
wanted: ?usize = null,
/// `false` when the last `draw` did not wrap.
is_wrapped: bool = true,
/// The cells of the longest line, when the view does not wrap. 0 when it wraps.
longest: usize = 0,
/// The columns for the text at the last `draw`, without the numbers and the bar.
width: usize = 0,
/// The text and the widths that `starts` is for.
key: ?Key = null,
/// Where each `stride`th line starts in the text, so that a draw does not read
/// all of the text before the view.
starts: [starts_max]usize = undefined,
/// The number of the line of the text at each start, from 0.
numbers: [starts_max]usize = undefined,
/// The number of items in `starts` and `numbers`.
starts_len: usize = 0,
/// The lines of the screen between two kept starts.
stride: usize = 1,

/// The most starts that a view keeps.
const starts_max = 128;
/// The cells of one press of Left or Right.
const columns_step = 8;

/// What decides where the lines of the screen start.
const Key = struct { hash: u64, len: usize, width: usize, tab_width: u8 };

/// A line of the text that stands out.
///
/// ```zig
/// // Mark line 12, and move the view to it.
/// view.show(12);
/// view.draw(area, source, .{ .mark = .{ .line = 12, .style = .{ .background = .{ .basic = .yellow } } } });
/// ```
pub const Mark = struct {
    /// The number of the line, from 1.
    line: usize,
    /// Goes over the styles of the line. It fills the whole width of the text.
    style: Style,
};

/// The settings of `draw`.
///
/// ```zig
/// // Source code: line numbers, and no wrap.
/// view.draw(area, source, .{ .wrap = false, .line_numbers = .{ .dim = true }, .tab_width = 8 });
/// ```
pub const DrawOptions = struct {
    /// The style of the text.
    style: Style = .{},
    /// Styles for parts of the text, in the order of the text and with no overlap,
    /// such as those of a `StyledText`.
    spans: []const StyledText.Span = &.{},
    /// Cuts long lines at words. With `false`, Left and Right move the view
    /// sideways, as for source code.
    wrap: bool = true,
    /// Shows the number of each line, in this style.
    line_numbers: ?Style = null,
    /// A line that stands out. `show` moves the view to a line.
    mark: ?Mark = null,
    /// The cells between two tab stops. 0 shows a tab as one space.
    tab_width: u8 = 4,
    /// Shows a bar at the right side when the text has more lines than the view.
    /// `null` shows no bar.
    scrollbar: ?scrollbar.ScrollbarOptions = .{},
};

/// Writes the part of `text` that the view shows. It wraps all of the text only
/// when the text, the width or the tab width changed, so a scroll stays fast for
/// a long text. Each call still reads all of the text, to find a change. The view
/// does not keep `text`.
///
/// ```zig
/// view.draw(area, file_text, .{ .style = .{ .dim = true } });
/// ```
pub fn draw(
    /// The view. It gets the sizes for `handle`, and keeps the offset inside the
    /// text.
    view: *TextView,
    /// Where to write.
    area: Region,
    /// UTF-8 text.
    text: []const u8,
    /// The style, the tabs and the bar.
    options: DrawOptions,
) void {
    const gutter = gutterWidth(area, text, options);
    const body = area.sub(.{ .column = gutter }, .{ .rows = area.rows, .columns = area.columns - gutter });
    // The bar takes a column only when the text is taller than the view.
    const has_bar = options.scrollbar != null and body.columns > 1 and isTaller(text, body, options);
    const columns = body.columns - @intFromBool(has_bar);
    view.is_wrapped = options.wrap;
    view.width = columns;
    view.index(text, if (options.wrap) columns else std.math.maxInt(usize), options.tab_width);
    view.page = area.rows;
    const end = view.total -| view.page;
    view.offset = if (view.follow) end else @min(view.offset, end);
    view.column = if (options.wrap) 0 else @min(view.column, view.longest -| columns);
    view.reveal(text);
    view.bounds = area.rect();
    view.bar = null;
    view.text_place = area.sub(.{ .column = gutter }, .{ .rows = area.rows, .columns = columns }).rect();

    view.drawLines(area, text, gutter, columns, options);
    if (has_bar) {
        const bar = body.sub(.{ .column = columns }, .{ .rows = area.rows, .columns = 1 });
        view.bar = bar.rect();
        scrollbar.writeScrollbar(bar, view.scroll(), options.scrollbar.?);
    }
}

/// Moves the view to a line of the text at the next `draw`, with some lines
/// above it in sight. It stops `follow`, and moves a view that does not wrap to
/// the left edge. A line after the end is the same as the last line.
///
/// ```zig
/// view.show(finding.line);
/// ```
pub fn show(
    /// The view.
    view: *TextView,
    /// The number of the line of the text, from 1. 0 is the same as 1.
    line: usize,
) void {
    view.wanted = line;
    view.follow = false;
}

/// Gives the cells for the line numbers and the space after them. Returns 0 when
/// there are no numbers, and never more than the columns of `area`.
fn gutterWidth(
    /// The region of the view.
    area: Region,
    /// All of the text.
    text: []const u8,
    /// Tells if the view shows numbers.
    options: DrawOptions,
) u16 {
    if (options.line_numbers == null) return 0;
    var rest = std.mem.countScalar(u8, text, '\n') + 1;
    var digits: u16 = 1;
    while (rest >= 10) : (rest /= 10) digits += 1;

    return @min(digits + 1, area.columns);
}

/// Tells if the text has more lines than the area. Returns `true` when it does.
/// It reads only the first lines.
fn isTaller(
    /// All of the text.
    text: []const u8,
    /// The region for the text.
    area: Region,
    /// Gives the wrap and the tab width.
    options: DrawOptions,
) bool {
    var lines: Lines = .{
        .text = text,
        .width = if (options.wrap) area.columns else std.math.maxInt(usize),
        .tab_width = options.tab_width,
    };
    for (0..area.rows) |_| {
        if (lines.next() == null) return false;
    }

    return lines.next() != null;
}

/// Counts the lines, and keeps where some of them start. It does nothing when
/// `key` did not change.
fn index(
    /// The view.
    view: *TextView,
    /// All of the text.
    text: []const u8,
    /// The most cells of a line, or the largest `usize` for no wrap.
    width: usize,
    /// The cells between two tab stops.
    tab_width: u8,
) void {
    const key: Key = .{ .hash = std.hash.Wyhash.hash(0, text), .len = text.len, .width = width, .tab_width = tab_width };
    if (view.key) |old| {
        if (std.meta.eql(old, key)) return;
    }
    view.key = key;
    view.total = 0;
    view.stride = 1;
    view.starts_len = 0;
    view.longest = 0;
    var lines: Lines = .{ .text = text, .width = width, .tab_width = tab_width };
    var start: usize = 0;
    var number: usize = 0;
    while (lines.next()) |line| : (view.total += 1) {
        if (view.total > 0 and text[start - 1] == '\n') number += 1;
        if (view.total % view.stride == 0) view.keep(start, number);
        // Only a view that does not wrap has a use for the longest line.
        if (width == std.math.maxInt(usize)) view.longest = @max(view.longest, cellsOf(line, tab_width));
        start = text.len - lines.text.len;
    }
}

/// Gives the number of cells of a line, with its tabs.
fn cellsOf(
    /// One line, with no line end.
    line: []const u8,
    /// The cells between two tab stops. 0 makes a tab one cell.
    tab_width: u8,
) usize {
    var cells: usize = 0;
    var parts = std.mem.splitScalar(u8, line, '\t');
    while (parts.next()) |part| {
        cells += glyph_module.textWidth(part);
        if (parts.index == null) break;
        cells += if (tab_width == 0) 1 else tab_width - cells % tab_width;
    }

    return cells;
}

/// Adds a start. When the list is full, it first keeps only each second one, and
/// doubles `stride`.
fn keep(
    /// The view.
    view: *TextView,
    /// The index of the first byte of the line of the screen.
    start: usize,
    /// The number of its line of the text, from 0.
    number: usize,
) void {
    if (view.starts_len == starts_max) {
        for (0..starts_max / 2) |at| {
            view.starts[at] = view.starts[at * 2];
            view.numbers[at] = view.numbers[at * 2];
        }
        view.starts_len = starts_max / 2;
        view.stride *= 2;
    }
    view.starts[view.starts_len] = start;
    view.numbers[view.starts_len] = number;
    view.starts_len += 1;
}

/// One line of the screen, and where it is in the text.
const Line = struct {
    /// The part of the text on the line.
    bytes: []const u8,
    /// The number of the line of the text, from 0.
    number: usize,
    /// `false` for the next parts of a wrapped line.
    is_first: bool,
};

/// Gives the lines of the screen from one of the kept starts.
const Walk = struct {
    /// All of the text.
    text: []const u8,
    /// Wraps the rest of the text.
    lines: Lines,
    /// The number of the next line of the screen.
    row: usize,
    /// The number of its line of the text.
    number: usize,
    /// `true` at the kept start, where `number` is correct already.
    is_at_start: bool = true,

    /// Gives the next line of the screen. Returns `null` after the last one.
    fn next(
        /// The walk.
        walk: *Walk,
    ) ?Line {
        const start = walk.text.len - walk.lines.text.len;
        const bytes = walk.lines.next() orelse return null;
        const is_first = start == 0 or walk.text[start - 1] == '\n';
        if (is_first and !walk.is_at_start) walk.number += 1;
        walk.is_at_start = false;
        defer walk.row += 1;

        return .{ .bytes = bytes, .number = walk.number, .is_first = is_first };
    }
};

/// Starts at the kept start `at`. Returns the walk.
fn walkFrom(
    /// The view, after `index`.
    view: *const TextView,
    /// The text that `index` read.
    text: []const u8,
    /// An index of `starts`, less than `starts_len`.
    at: usize,
) Walk {
    const key = view.key.?;

    return .{
        .text = text,
        .lines = .{ .text = text[view.starts[at]..], .width = key.width, .tab_width = key.tab_width },
        .row = at * view.stride,
        .number = view.numbers[at],
    };
}

/// Moves to the line that `show` asked for, with one third of a page above it.
fn reveal(
    /// The view, after `index`.
    view: *TextView,
    /// The text that `index` read.
    text: []const u8,
) void {
    const line = view.wanted orelse return;
    view.wanted = null;
    if (view.total == 0) return;
    const number = line -| 1;
    var at: usize = 0;
    while (at + 1 < view.starts_len and view.numbers[at + 1] < number) at += 1;
    var walk = view.walkFrom(text, at);
    var found = view.total - 1;
    while (walk.next()) |part| {
        if (part.number >= number) {
            found = walk.row - 1;
            break;
        }
    }
    view.offset = @min(found -| view.page / 3, view.total -| view.page);
    view.column = 0;
}

/// Writes the lines of the view, with their numbers.
fn drawLines(
    /// The view, after `index`.
    view: *const TextView,
    /// The region of the view.
    area: Region,
    /// The text that `index` read.
    text: []const u8,
    /// The cells for the numbers.
    gutter: u16,
    /// The cells for the text.
    columns: u16,
    /// The styles and the tabs.
    options: DrawOptions,
) void {
    if (view.total == 0) return;
    var walk = view.walkFrom(text, view.offset / view.stride);
    while (walk.next()) |line| {
        if (walk.row <= view.offset) continue;
        const index_of_row = walk.row - 1 - view.offset;
        if (index_of_row >= area.rows) break;
        const row = area.row(@intCast(index_of_row));
        const mark: ?Style = if (options.mark) |mark| if (mark.line == line.number + 1) mark.style else null else null;
        const body = row.sub(.{ .column = gutter }, .{ .rows = 1, .columns = columns });
        if (mark) |style| body.fill(" ", style);
        if (line.is_first) drawNumber(row, gutter, line.number + 1, mark orelse options.line_numbers);
        drawText(body, text, line.bytes, .{
            .style = options.style,
            .spans = options.spans,
            .mark = mark,
            .tab_width = options.tab_width,
            .skip = view.column,
        });
    }
}

/// Writes the number of a line at the right side of the gutter. It writes nothing
/// when `gutter` is 0.
fn drawNumber(
    /// The line of the screen.
    row: Region,
    /// The cells for the numbers.
    gutter: u16,
    /// The number, from 1.
    number: usize,
    /// How the number looks. `null` is the usual style.
    style: ?Style,
) void {
    if (gutter == 0) return;
    var buffer: [24]u8 = undefined;
    const digits = std.fmt.bufPrint(&buffer, "{d}", .{number}) catch return;
    const column: u16 = @intCast(gutter -| 1 -| digits.len);
    _ = row.printAt(.{ .column = column }, digits, style orelse .{});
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

/// Moves the view by `lines`, down when it is more than 0. It stays inside the
/// text of the last `draw`. A move up stops `follow`.
///
/// ```zig
/// view.move(-1);
/// ```
pub fn move(
    /// The view.
    view: *TextView,
    /// The number of lines of the screen. A negative number moves up.
    lines: isize,
) void {
    if (lines < 0) view.follow = false;
    const distance = @abs(lines);
    const wanted = if (lines < 0) view.offset -| distance else view.offset +| distance;
    view.offset = @min(wanted, view.total -| view.page);
}

/// Scrolls with the arrow, page, Home and End keys, with the wheel over the view,
/// and with a drag of the bar. Left and Right move 8 cells, only when the view
/// does not wrap. A key with a modifier does nothing. Give it key events only
/// while the view has the focus.
///
/// ```zig
/// if (view.handle(event)) continue;
/// ```
///
/// Returns `true` when it used the event, also when the view did not move.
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

/// Does the part of `handle` for a key. Returns `true` when it used the key.
fn handleKey(
    /// The view.
    view: *TextView,
    /// The key that the user pressed.
    key: input_parser.Key,
) bool {
    if (!std.meta.eql(key.mods, .{})) return false;
    const page: isize = @intCast(view.page);
    switch (key.code) {
        .up => view.move(-1),
        .down => view.move(1),
        .page_up => view.move(-page),
        .page_down => view.move(page),
        .left, .right => {
            if (view.is_wrapped) return false;
            const last = view.longest -| view.width;
            view.column = if (key.code == .left) view.column -| columns_step else @min(view.column + columns_step, last);
        },
        .home => {
            view.column = 0;
            view.move(-@as(isize, @intCast(view.offset)));
        },
        .end => {
            view.offset = view.total -| view.page;
            view.follow = true;
        },
        // lint:allow switch_else: each other key does not scroll.
        else => return false,
    }

    return true;
}

/// Does the part of `handle` for the mouse. Returns `true` when it used the
/// event.
fn handleMouse(
    /// The view.
    view: *TextView,
    /// The mouse event.
    mouse: input_parser.Mouse,
) bool {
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
/// on the track moves the middle of the thumb there.
fn press(
    /// The view.
    view: *TextView,
    /// The line of the screen of the press.
    row: u16,
) void {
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
fn seek(
    /// The view.
    view: *TextView,
    /// The line of the screen of the pointer.
    row: u16,
) void {
    const bar = view.bar orelse return;
    const rows: usize = @intCast(bar.size.height);
    const place = scrollbar.thumb(rows, view.scroll()) orelse return;
    const room = rows * 2 - place.len;
    if (room == 0) return;
    const start = @min(halfRow(bar, row) -| view.grip, room);
    view.follow = false;
    view.offset = (start * (view.total - view.page) + room / 2) / room;
}

/// Gives the half row of the middle of a cell of the bar. A row outside the bar
/// gives the first or the last cell.
fn halfRow(
    /// Where the bar is. It has at least one line.
    bar: Region.Rect,
    /// A line of the screen.
    row: u16,
) usize {
    const inside: usize = @intCast(std.math.clamp(@as(i32, row) - bar.origin.y, 0, bar.size.height - 1));

    return inside * 2 + 1;
}
