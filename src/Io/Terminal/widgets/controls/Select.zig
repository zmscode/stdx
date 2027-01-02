//! A dropdown: one item of a list. The list opens over the screen.
//!
//! ```zig
//! var mode: stdx.Io.Terminal.Select = .{ .items = &.{ "Debug", "ReleaseSafe" }, .selected = 0 };
//! // For each event:
//! _ = mode.handle(event);
//! // In each frame, and the list after the rest of the frame:
//! mode.draw(area, .{ .focused = true });
//! mode.drawList(screen.area(), .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control = @import("control.zig");
const safe = @import("../text/safe.zig");
const rule_module = @import("../layout/rule.zig");
const box_module = @import("../layout/box.zig");
const ListState = @import("ListState.zig");

const Style = terminal_module.Style;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var mode: stdx.Io.Terminal.Select = undefined;
// docs:context var apply: *const fn (usize) void = undefined;

/// The type of this file.
const Select = @This();

/// The text of each item. The program owns them.
items: []const []const u8,
/// The chosen item, or `null` for none.
selected: ?usize = null,
/// `true` while the list shows.
is_open: bool = false,
/// The highlighted item of the open list, and its view.
list: ListState = .{},
/// Where the last `draw` wrote the closed control, in cells of the screen.
place: ?Region.Rect = null,
/// Where the last `drawList` wrote the items.
list_place: ?Region.Rect = null,

/// The characters of the control.
///
/// ```zig
/// mode.draw(area, .{ .marks = .ascii });
/// ```
pub const Marks = struct {
    /// Before the chosen item.
    left: []const u8 = " ",
    /// After the chosen item.
    right: []const u8 = " ▼ ",
    /// Before the highlighted item of the list.
    cursor: []const u8 = "› ",
    /// The lines of the box of the list.
    line: rule_module.Line = .rounded,

    /// ASCII only.
    pub const ascii: Marks = .{ .left = "[ ", .right = " v ]", .cursor = "> ", .line = .ascii };
};

/// How `draw` and `drawList` look.
///
/// ```zig
/// const options: stdx.Io.Terminal.Select.Options = .{ .placeholder = "choose a mode" };
/// ```
pub const Options = struct {
    /// `true` when the control has the focus.
    focused: bool = false,
    /// Shows, dim, while no item is chosen.
    placeholder: []const u8 = "choose",
    /// The most rows of items in the list.
    rows_max: u16 = 8,
    /// How the closed control looks.
    style: Style = .{},
    /// How the field of the value looks, behind `style`.
    field_style: Style = .{ .background = .{ .rgb = .{ .r = 52, .g = 55, .b = 72 } } },
    /// How the part with the arrow looks.
    arrow_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// How the closed control looks with the focus.
    focused_style: Style = .{ .bold = true },
    /// How the border of the list looks.
    border_style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// How an item of the list looks.
    item_style: Style = .{},
    /// How the highlighted item looks.
    highlight_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// The characters.
    marks: Marks = .{},
};

/// Gives the text of the chosen item.
///
/// ```zig
/// const name = mode.chosen() orelse return;
/// ```
///
/// Returns the item, or `null` with no chosen item.
pub fn chosen(
    /// The control.
    select: Select,
) ?[]const u8 {
    const index = select.selected orelse return null;

    return if (index < select.items.len) select.items[index] else null;
}

/// Gives the cells of the widest item.
fn widest(
    /// The control.
    select: Select,
    /// The text for no item.
    placeholder: []const u8,
) usize {
    var width = safe.safeWidth(placeholder);
    for (select.items) |item| width = @max(width, safe.safeWidth(item));

    return width;
}

/// Writes the closed control on the first line of `area`. Its width fits the
/// widest item, so that it does not change with the choice.
///
/// ```zig
/// mode.draw(area, .{});
/// ```
pub fn draw(
    /// The control. It keeps its place for the mouse.
    select: *Select,
    /// Where it goes.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    const marks = options.marks;
    const extra = safe.safeWidth(marks.left) + safe.safeWidth(marks.right);
    const width: u16 = @intCast(@min(select.widest(options.placeholder) +| extra, area.columns));
    const line = area.sub(.{}, .{ .rows = 1, .columns = width });
    select.place = line.rect();
    var style = if (options.focused) options.focused_style else options.style;
    if (style.background == .default) style.background = options.field_style.background;
    line.fill(" ", style);
    var column = control.put(line, 0, marks.left, style);
    var text_style = style;
    if (select.chosen() == null) text_style.dim = true;
    // The right mark keeps its cells.
    const right: u16 = @intCast(@min(safe.safeWidth(marks.right), line.columns));
    const room = line.sub(.{}, .{ .rows = 1, .columns = line.columns - right });
    _ = control.put(room, column, select.chosen() orelse options.placeholder, text_style);
    column = line.columns - right;
    _ = control.put(line, column, marks.right, options.arrow_style);
}

/// Writes the open list below the control, or above it when there is more room.
/// It writes nothing while the control is closed. Call it after the rest of the
/// frame, and after `draw`.
///
/// ```zig
/// mode.drawList(screen.area(), .{});
/// ```
pub fn drawList(
    /// The control. It keeps the place of the list for the mouse.
    select: *Select,
    /// The space for the list, usually the whole screen.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    select.list_place = null;
    const place = select.place orelse return;
    if (!select.is_open or select.items.len == 0) return;

    const whole = area.rect();
    const row: u16 = @intCast(std.math.clamp(place.origin.y - whole.origin.y, 0, area.rows));
    const column: u16 = @intCast(std.math.clamp(place.origin.x - whole.origin.x, 0, area.columns));
    const wanted: u16 = @intCast(@min(select.items.len, options.rows_max) + 2);
    const below = area.rows -| (row +| 1);
    const is_up = below < wanted and row > below;
    const height = @min(wanted, if (is_up) row else below);
    const cursor_width = safe.safeWidth(options.marks.cursor);
    const width: u16 = @intCast(@min(
        @max(select.widest(options.placeholder) +| cursor_width +| 3, @as(usize, @intCast(place.size.width))),
        area.columns,
    ));
    const popup = area.sub(
        .{ .row = if (is_up) row - height else row +| 1, .column = @min(column, area.columns - width) },
        .{ .rows = height, .columns = width },
    );
    popup.clear();
    // A region has no errors.
    box_module.writeBox(popup, &.{}, .{
        .width = popup.columns,
        .height = popup.rows,
        .line = options.marks.line,
        .style = options.border_style,
    }) catch unreachable;
    select.writeItems(popup.inset(1), options);
}

/// Writes the items of the open list.
fn writeItems(
    /// The control.
    select: *Select,
    /// The inside of the box.
    inside: Region,
    /// How it looks.
    options: Options,
) void {
    select.list_place = inside.rect();
    const range = select.list.view(select.items.len, inside.rows);
    const indent: u16 = @intCast(@min(safe.safeWidth(options.marks.cursor), inside.columns));
    for (range.start..range.end, 0..) |index, at| {
        const line = inside.row(@intCast(at));
        const is_lit = index == select.list.selected;
        const style = if (is_lit) options.highlight_style else options.item_style;
        if (is_lit) {
            line.fill(" ", style);
            _ = control.put(line, 0, options.marks.cursor, style);
        }
        _ = control.put(line, indent, select.items[index], style);
    }
}

/// Opens the list, with the chosen item highlighted. It does nothing with no items.
///
/// ```zig
/// mode.open();
/// ```
pub fn open(
    /// The control.
    select: *Select,
) void {
    if (select.items.len == 0) return;
    select.is_open = true;
    select.list.select(select.selected orelse 0, select.items.len);
}

/// Closed: Enter, Space and a click open the list, and Left and Right change the
/// choice. Open: the keys of a list move, Enter or a click chooses, and Escape or
/// a click outside closes. Tab closes the list, and stays free for the program.
///
/// While the list is open, send each event here before the other widgets.
///
/// ```zig
/// if (mode.handle(event) == .changed) apply(mode.selected.?);
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The control.
    select: *Select,
    /// The event.
    event: input_parser.Event,
) control.Result {
    switch (event) {
        .key => |key| return if (select.is_open) select.listKey(key) else select.closedKey(key),
        .mouse => |mouse| return select.handleMouse(mouse),
        .text => return if (select.is_open) .used else .ignored,
        .resize, .focus, .colour_scheme, .unknown, .wake => return .ignored,
    }
}

/// Does the part of `handle` for a key while closed. Returns what the key did.
fn closedKey(
    /// The control.
    select: *Select,
    /// The key.
    key: input_parser.Key,
) control.Result {
    if (key.is(.enter) or key.is(.char(' '))) {
        select.open();

        return .used;
    }
    if (!key.is(.left) and !key.is(.right)) return .ignored;
    if (select.items.len == 0) return .used;
    const last = select.items.len - 1;
    const now = select.selected orelse return select.choose(0);

    return select.choose(if (key.is(.left)) @min(now -| 1, last) else @min(now +| 1, last));
}

/// Does the part of `handle` for a key while open. Returns what the key did.
fn listKey(
    /// The control.
    select: *Select,
    /// The key.
    key: input_parser.Key,
) control.Result {
    if (select.list.handle(key, select.items.len)) return .used;
    if (key.is(.enter) or key.is(.char(' '))) {
        select.is_open = false;

        return select.choose(select.list.selected);
    }
    if (key.code == .escape or key.code == .tab) select.is_open = false;

    return if (key.code == .tab) .ignored else .used;
}

/// Chooses an item. Returns `.changed` when the choice changed.
fn choose(
    /// The control.
    select: *Select,
    /// The item.
    index: usize,
) control.Result {
    if (index >= select.items.len or select.selected == index) return .used;
    select.selected = index;

    return .changed;
}

/// Does the part of `handle` for the mouse. Returns what the event did.
fn handleMouse(
    /// The control.
    select: *Select,
    /// The event.
    mouse: input_parser.Mouse,
) control.Result {
    if (!select.is_open) {
        if (!control.isClick(select.place, mouse)) return .ignored;
        select.open();

        return .used;
    }
    switch (mouse.action) {
        .press => {
            select.is_open = false;
            const rect = select.list_place orelse return .used;
            if (!control.contains(rect, mouse)) return .used;

            return select.choose(select.list.offset + @as(usize, @intCast(mouse.position.row - rect.origin.y)));
        },
        .scroll_up => select.list.select(select.list.selected -| 1, select.items.len),
        .scroll_down => select.list.select(select.list.selected +| 1, select.items.len),
        .release, .drag, .move => {},
    }

    return .used;
}
