//! A list with a filter line: the program gives the items and the typed text.
//!
//! ```zig
//! var matches: [256]u32 = undefined;
//! var filter: stdx.Io.Terminal.Filter = .{ .matches = &matches };
//! // After the typed text or the items change:
//! filter.update(names, field.text());
//! // In each frame:
//! filter.draw(area, names, field.text(), .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const ListState = @import("ListState.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var names: []const []const u8 = undefined;
// docs:context var field: stdx.Io.Terminal.TextField = undefined;
// docs:context var open: *const fn ([]const u8) void = undefined;

/// The type of this file.
const Filter = @This();

/// Holds the indices of the items that match. Items after its length are left out.
matches: []u32,
/// The number of matches.
count: usize = 0,
/// The number of items of the last `update`.
total: usize = 0,
/// The selected match and the view.
list: ListState = .{},

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Filter.Options = .{ .match_style = .{ .underline = true } };
/// ```
pub const Options = struct {
    /// Before the typed text.
    prompt: []const u8 = "/ ",
    /// Before the selected item.
    cursor: []const u8 = "> ",
    /// How the selected item looks.
    selected_style: Style = .{ .bold = true },
    /// How the part that matches looks.
    match_style: Style = .{ .underline = true },
    /// How the count looks.
    count_style: Style = .{ .dim = true },
};

/// Finds the first place of `query` in `text`. It ignores the case of ASCII
/// letters.
///
/// Returns the byte where it starts, or `null`.
///
/// ```zig
/// const start = stdx.Io.Terminal.Filter.matchStart("src/Trace.zig", "trace"); // 4
/// ```
pub fn matchStart(
    /// The text of an item.
    text: []const u8,
    /// What the user typed.
    query: []const u8,
) ?usize {
    return std.ascii.findIgnoreCase(text, query);
}

/// Finds the items that contain `query`, in their order. The selected item stays
/// selected when it still matches. Call it when the items or the query change.
///
/// ```zig
/// filter.update(names, "trac");
/// ```
pub fn update(
    /// The filter.
    filter: *Filter,
    /// The items.
    items: []const []const u8,
    /// What the user typed. An empty text matches each item.
    query: []const u8,
) void {
    const before = filter.selectedItem();
    filter.count = 0;
    filter.total = items.len;
    var selected: usize = 0;
    for (items, 0..) |item, index| {
        if (filter.count == filter.matches.len) break;
        if (matchStart(item, query) == null) continue;
        if (before != null and index == before.?) selected = filter.count;
        filter.matches[filter.count] = @intCast(index);
        filter.count += 1;
    }
    filter.list.select(selected, filter.count);
}

/// Gives the index of the selected item in the items of `update`.
///
/// ```zig
/// if (filter.selectedItem()) |index| open(names[index]);
/// ```
///
/// Returns the index, or `null` with no match.
pub fn selectedItem(
    /// The filter.
    filter: *const Filter,
) ?usize {
    if (filter.count == 0) return null;

    return filter.matches[@min(filter.list.selected, filter.count - 1)];
}

/// Writes the filter line with the count, and below it the matches that fit. Move
/// the selection with `filter.list.handle(key, filter.count)`.
///
/// ```zig
/// filter.draw(area, names, field.text(), .{});
/// ```
pub fn draw(
    /// The filter.
    filter: *Filter,
    /// Where it goes.
    area: Region,
    /// The items of the last `update`.
    items: []const []const u8,
    /// The query of the last `update`.
    query: []const u8,
    /// How it looks.
    options: Options,
) void {
    if (area.rows == 0) return;
    // A region has no errors.
    filter.writeQuery(area, query, options) catch unreachable;
    const rows = area.rows - 1;
    const range = filter.list.view(filter.count, rows);
    for (range.start..range.end, 1..) |match, row| {
        const index = filter.matches[match];
        if (index >= items.len) continue;
        var canvas: Canvas = .of(area.row(@intCast(row)));
        const is_selected = match == filter.list.selected;
        writeItem(&canvas, items[index], query, is_selected, options) catch unreachable;
    }
}

/// Writes the line of the typed text, with the count at its right.
///
/// Errors: those of `writeStyled`.
fn writeQuery(
    /// The filter.
    filter: *const Filter,
    /// The region of the whole widget.
    area: Region,
    /// What the user typed.
    query: []const u8,
    /// How it looks.
    options: Options,
) Error!void {
    var canvas: Canvas = .of(area.row(0));
    var buffer: [48]u8 = undefined;
    // Two numbers of a `usize` fit.
    const text = std.fmt.bufPrint(&buffer, "{d} of {d}", .{ filter.count, filter.total }) catch unreachable;
    const prompt_width = safe.safeWidth(options.prompt);
    const shows_count = text.len + prompt_width < area.columns;
    // The count has its own cells, and a space before it.
    const taken = prompt_width + if (shows_count) text.len + 1 else 0;
    try canvas.text(options.prompt, .{});
    _ = try safe.writeCut(&canvas, query, area.columns -| taken, .{}, .{ .cut = .start });
    if (!shows_count) return;
    try canvas.moveTo(.{ .column = area.columns - @as(u16, @intCast(text.len)) });
    try canvas.text(text, options.count_style);
}

/// Writes one match, with the matched part marked.
///
/// Errors: those of `writeStyled`.
fn writeItem(
    /// Gets the item.
    canvas: *Canvas,
    /// Its text.
    item: []const u8,
    /// What the user typed.
    query: []const u8,
    /// `true` for the selected one.
    is_selected: bool,
    /// How it looks.
    options: Options,
) Error!void {
    const style: Style = if (is_selected) options.selected_style else .{};
    if (is_selected) {
        try canvas.text(options.cursor, style);
    } else {
        try canvas.repeat(" ", safe.safeWidth(options.cursor), .{});
    }
    const start = matchStart(item, query) orelse 0;
    const end = @min(item.len, start + query.len);
    const max = safe.line_len_max;
    _ = try safe.writeCut(canvas, item[0..start], max, style, .{});
    var marked = options.match_style;
    marked.bold = marked.bold or style.bold;
    _ = try safe.writeCut(canvas, item[start..end], max, marked, .{});
    _ = try safe.writeCut(canvas, item[end..], max, style, .{});
}
