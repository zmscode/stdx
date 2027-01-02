//! The last lines of a log, with a level and a time for each one. It filters by
//! level and by text, follows new lines and scrolls. The caller owns the lines.
//!
//! ```zig
//! var lines: [1000]stdx.Io.Terminal.LogView.Line = undefined;
//! var log: stdx.Io.Terminal.LogView = .{ .lines = &lines };
//! log.push(.info, "12:04:31", "server started");
//! // For each event:
//! if (log.handle(event)) continue;
//! // In each frame:
//! log.draw(area, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const scrollbar = @import("../controls/scrollbar.zig");
const safe = @import("../text/safe.zig");
const copy = @import("store.zig").copy;

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var log: stdx.Io.Terminal.LogView = undefined;
// docs:context var field: stdx.Io.Terminal.TextField = undefined;
// docs:context var err: anyerror = error.Unexpected;

/// The type of this file.
const LogView = @This();

/// The most bytes of the text of a line. A longer line is cut.
pub const text_len_max = 240;
/// The most bytes of the time of a line.
pub const time_len_max = 16;
/// The most bytes of the text that `setQuery` keeps.
pub const query_len_max = 64;

/// Holds the lines. The number of items is the size of the log.
lines: []Line,
/// The index of the oldest line.
start: usize = 0,
/// The number of lines.
len: usize = 0,
/// The number of old lines that new lines replaced.
dropped: u64 = 0,
/// Lines below this level do not show.
level_min: Level = .debug,
/// The bytes of the filter text. Use `setQuery`.
query: [query_len_max]u8 = undefined,
/// The number of bytes of the filter text.
query_len: u16 = 0,
/// The index of the first line of the view, in the lines that match.
offset: usize = 0,
/// Keeps the view at the newest line. A move up stops it, and End starts it.
follow: bool = true,
/// The rows for lines at the last `draw`.
page: usize = 1,
/// The number of lines that matched at the last `draw`.
matched: usize = 0,
/// Where the last `draw` was.
bounds: ?Region.Rect = null,

/// How important a line is.
///
/// ```zig
/// log.level_min = .warn; // Shows warnings and errors only.
/// ```
pub const Level = enum {
    /// Detail for the person who develops the program.
    debug,
    /// A usual fact.
    info,
    /// Something that needs care.
    warn,
    /// Something that failed.
    err,
};

/// One line of the log. The view fills it.
///
/// ```zig
/// var lines: [500]stdx.Io.Terminal.LogView.Line = undefined;
/// ```
pub const Line = struct {
    /// How important it is.
    level: Level,
    /// The bytes of the time.
    time: [time_len_max]u8,
    /// The number of bytes of the time.
    time_len: u16,
    /// The bytes of the text.
    text: [text_len_max]u8,
    /// The number of bytes of the text.
    text_len: u16,
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.LogView.DrawOptions = .{ .status = false };
/// ```
pub const DrawOptions = struct {
    /// Shows a last row with the filter and the counts.
    status: bool = true,
    /// Shows a bar at the right when not all lines fit.
    scrollbar: bool = true,
    /// Uses ASCII characters only for the status row and the cut mark.
    ascii: bool = false,
    /// How the text looks.
    text_style: Style = .{},
    /// `false` leaves out the time, for a narrow view.
    times: bool = true,
    /// How the time looks.
    time_style: Style = .{ .dim = true },
    /// How the tag of a debug line looks.
    debug_style: Style = .{ .dim = true },
    /// How the tag of an info line looks.
    info_style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// How the tag of a warning looks.
    warn_style: Style = .{ .foreground = .{ .basic = .yellow }, .bold = true },
    /// How the tag of an error looks.
    err_style: Style = .{ .foreground = .{ .basic = .red }, .bold = true },
    /// How the part that matches the filter text looks.
    match_style: Style = .{ .underline = true, .bold = true },
    /// How the status row looks.
    status_style: Style = .{ .dim = true },
};

/// Adds text. Each line of it is one line of the log. A full log drops its
/// oldest line. It copies the texts.
///
/// ```zig
/// log.push(.err, "12:05:02", @errorName(err));
/// ```
pub fn push(
    /// The log.
    log: *LogView,
    /// How important it is.
    level: Level,
    /// The time as text, or `""`.
    time: []const u8,
    /// The text. A new line at its end does not add an empty line.
    text: []const u8,
) void {
    var rest = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\r\n"), '\n');
    // More lines than the log holds would replace each other.
    for (0..log.lines.len) |_| {
        const part = rest.next() orelse break;
        log.add(level, time, std.mem.trimEnd(u8, part, "\r"));
    }
}

/// Removes all lines and the count of dropped lines. The filters stay.
///
/// ```zig
/// log.clear();
/// ```
pub fn clear(
    /// The log.
    log: *LogView,
) void {
    log.start = 0;
    log.len = 0;
    log.dropped = 0;
    log.offset = 0;
    log.matched = 0;
    log.follow = true;
}

/// Shows only the lines that contain `query`. It ignores the case of ASCII
/// letters, and keeps at most `query_len_max` bytes.
///
/// ```zig
/// log.setQuery(field.text());
/// ```
pub fn setQuery(
    /// The log.
    log: *LogView,
    /// The text to find. `""` shows all lines.
    query: []const u8,
) void {
    log.query_len = copy(&log.query, query);
}

/// Gives the number of lines that pass the filters.
///
/// ```zig
/// const count = log.matchCount();
/// ```
///
/// Returns the number.
pub fn matchCount(
    /// The log.
    log: *const LogView,
) usize {
    var count: usize = 0;
    for (0..log.len) |index| count += @intFromBool(log.matches(log.get(index)));

    return count;
}

/// Gives a line of the log.
///
/// ```zig
/// const newest = log.get(log.len - 1);
/// ```
///
/// Returns the line, which is valid until the next `push`.
pub fn get(
    /// The log.
    log: *const LogView,
    /// From 0 for the oldest line. It must be less than `len`.
    index: usize,
) *const Line {
    std.debug.assert(index < log.len);

    return &log.lines[(log.start + index) % log.lines.len];
}

/// Moves the view by `lines`, down when it is more than 0. A move up stops
/// `follow`.
///
/// ```zig
/// log.move(-10);
/// ```
pub fn move(
    /// The log.
    log: *LogView,
    /// The number of lines.
    lines: isize,
) void {
    const last = log.matchCount() -| log.page;
    // A view that follows is at the end, also before its first `draw`.
    const from = if (log.follow) last else @min(log.offset, last);
    const distance = @abs(lines);
    log.offset = if (lines < 0) from -| distance else @min(from +| distance, last);
    if (lines < 0) log.follow = false;
}

/// Scrolls with the arrow, page, Home and End keys and with the wheel. `f` turns
/// `follow` on and off. `l` goes to the next lowest level. Give it key events
/// only while the log has the focus.
///
/// ```zig
/// if (log.handle(event)) continue;
/// ```
///
/// Returns `true` when it used the event.
pub fn handle(
    /// The log.
    log: *LogView,
    /// The event.
    event: input_parser.Event,
) bool {
    if (event == .key) return log.handleKey(event.key);
    if (event != .mouse) return false;
    const mouse = event.mouse;
    const bounds = log.bounds orelse return false;
    if (!bounds.contains(.{ .x = mouse.position.column, .y = mouse.position.row })) return false;
    if (mouse.action != .scroll_up and mouse.action != .scroll_down) return false;
    log.move(if (mouse.action == .scroll_up) -3 else 3);

    return true;
}

/// Writes the lines that pass the filters, and the status row.
///
/// ```zig
/// log.draw(area, .{});
/// ```
pub fn draw(
    /// The log. It keeps the offset inside the lines.
    log: *LogView,
    /// Where it goes.
    area: Region,
    /// How it looks.
    options: DrawOptions,
) void {
    log.bounds = area.rect();
    const has_status = options.status and area.rows > 1;
    const rows = area.rows - @intFromBool(has_status);
    log.page = @max(rows, 1);
    log.matched = log.matchCount();
    const last = log.matched -| log.page;
    log.offset = if (log.follow) last else @min(log.offset, last);
    const has_bar = options.scrollbar and log.matched > rows and area.columns > 1;
    const columns = area.columns - @intFromBool(has_bar);

    var skipped: usize = 0;
    var row: u16 = 0;
    for (0..log.len) |index| {
        if (row >= rows) break;
        const line = log.get(index);
        if (!log.matches(line)) continue;
        if (skipped < log.offset) {
            skipped += 1;
            continue;
        }
        const target = area.sub(.{ .row = row }, .{ .rows = 1, .columns = columns });
        // A region has no errors.
        log.writeLine(target, line, options) catch unreachable;
        row += 1;
    }
    if (has_bar) {
        const bar = area.sub(.{ .column = columns }, .{ .rows = rows, .columns = 1 });
        scrollbar.writeScrollbar(bar, .{ .offset = log.offset, .page = rows, .total = log.matched }, .{});
    }
    if (has_status) log.writeStatus(area.row(rows), options) catch unreachable;
}

/// Adds one line with no new line in it.
fn add(
    /// The log, with at least one slot.
    log: *LogView,
    /// How important it is.
    level: Level,
    /// The time as text.
    time: []const u8,
    /// One line.
    text: []const u8,
) void {
    if (log.len == log.lines.len) {
        // A view that does not follow stays on the same lines.
        if (!log.follow and log.matches(log.get(0))) log.offset -|= 1;
        log.start = (log.start + 1) % log.lines.len;
        log.len -= 1;
        log.dropped +|= 1;
    }
    const line = &log.lines[(log.start + log.len) % log.lines.len];
    line.level = level;
    line.time_len = copy(&line.time, time);
    line.text_len = copy(&line.text, text);
    log.len += 1;
}

/// Tells if a line passes the filters.
fn matches(
    /// The log.
    log: *const LogView,
    /// The line.
    line: *const Line,
) bool {
    if (@backingInt(line.level) < @backingInt(log.level_min)) return false;

    return std.ascii.findIgnoreCase(line.text[0..line.text_len], log.query[0..log.query_len]) != null;
}

/// Does the part of `handle` for a key. Returns `true` when it used the key.
fn handleKey(
    /// The log.
    log: *LogView,
    /// The key.
    key: input_parser.Key,
) bool {
    if (!std.meta.eql(key.mods, .{})) return false;
    const page: isize = @intCast(@min(log.page, std.math.maxInt(i32)));
    switch (key.code) {
        .up => log.move(-1),
        .down => log.move(1),
        .page_up => log.move(-page),
        .page_down => log.move(page),
        .home => {
            log.offset = 0;
            log.follow = false;
        },
        .end => log.follow = true,
        .char => |char| return log.handleChar(char),
        // lint:allow switch_else: each other key does not move the log.
        else => return false,
    }

    return true;
}

/// Does the part of `handle` for a letter. Returns `true` when it used it.
fn handleChar(
    /// The log.
    log: *LogView,
    /// The code point.
    char: u21,
) bool {
    if (char == 'f') {
        // The view stays where it is when it stops.
        if (log.follow) log.offset = log.matchCount() -| log.page;
        log.follow = !log.follow;
        return true;
    }
    if (char != 'l') return false;
    log.level_min = switch (log.level_min) {
        .debug => .info,
        .info => .warn,
        .warn => .err,
        .err => .debug,
    };

    return true;
}

/// Writes one line: its time, its tag and its text.
///
/// Errors: those of `writeStyled`.
fn writeLine(
    /// The log.
    log: *const LogView,
    /// One row.
    area: Region,
    /// The line.
    line: *const Line,
    /// How it looks.
    options: DrawOptions,
) Error!void {
    var canvas: Canvas = .of(area);
    if (options.times and line.time_len > 0) {
        _ = try safe.writeCut(&canvas, line.time[0..line.time_len], area.columns, options.time_style, .{});
        try canvas.text(" ", options.text_style);
    }
    const tag: []const u8, const tag_style: Style = switch (line.level) {
        .debug => .{ "DBG", options.debug_style },
        .info => .{ "INF", options.info_style },
        .warn => .{ "WRN", options.warn_style },
        .err => .{ "ERR", options.err_style },
    };
    try canvas.text(tag, tag_style);
    try canvas.text(" ", options.text_style);

    const text = line.text[0..line.text_len];
    const query = log.query[0..log.query_len];
    const start = std.ascii.findIgnoreCase(text, query) orelse 0;
    const end = @min(text.len, start + query.len);
    const parts = [3][]const u8{ text[0..start], text[start..end], text[end..] };
    const mark: []const u8 = if (options.ascii) ".." else "…";
    var buffer: [safe.line_len_max]u8 = undefined;
    // The whole text is cut first, so that the mark shows only once.
    const room = area.columns -| canvas.region.cursor.column;
    const is_cut = safe.safeWidth(text) > room;
    var left: usize = room -| if (is_cut) safe.safeWidth(mark) else 0;
    for (parts, 0..) |part, index| {
        const style = if (index == 1) options.match_style else options.text_style;
        const shown = safe.truncate(&buffer, part, left, .{ .mark = "" });
        if (shown.len > 0) try canvas.text(shown, style);
        left -= safe.safeWidth(shown);
        if (safe.safeWidth(part) > safe.safeWidth(shown)) break;
    }
    if (is_cut) try canvas.text(mark, options.text_style);
}

/// Writes the row with the filters and the counts.
///
/// Errors: those of `writeStyled`.
fn writeStatus(
    /// The log.
    log: *const LogView,
    /// One row.
    area: Region,
    /// How it looks.
    options: DrawOptions,
) Error!void {
    const between: []const u8 = if (options.ascii) " | " else " · ";
    const follow: []const u8 = if (log.follow) "following" else "paused";
    var buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    // The buffer holds all parts, and a shorter row is no problem.
    out.print("{s}{s}level {t}+{s}{d}/{d} lines", .{ follow, between, log.level_min, between, log.matched, log.len }) catch {};
    if (log.dropped > 0) out.print("{s}{d} dropped", .{ between, log.dropped }) catch {};
    if (log.query_len > 0) out.print("{s}/{s}", .{ between, log.query[0..log.query_len] }) catch {};
    var canvas: Canvas = .of(area);
    _ = try safe.writeCut(&canvas, out.buffered(), area.columns, options.status_style, .{ .mark = if (options.ascii) ".." else "…" });
}
