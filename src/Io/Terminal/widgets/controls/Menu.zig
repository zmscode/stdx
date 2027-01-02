//! A list of actions over the screen, such as for a right click. While it is open,
//! it takes each key and click.
//!
//! ```zig
//! var menu: ?stdx.Io.Terminal.Menu = null;
//! // For each event:
//! if (menu) |*open| switch (open.handle(event)) {
//!     .chosen => |item| try act(item),
//!     .cancelled => menu = null,
//!     .used, .ignored => {},
//! } else if (event == .mouse and event.mouse.action == .press and event.mouse.button == .right) {
//!     menu = .{ .at = event.mouse.position };
//! }
//! // At the end of each frame, over the rest:
//! if (menu) |*open| try open.draw(screen.area(), .{ .items = &.{ "Open", "Delete" } });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const glyph_module = @import("../../screen/glyph.zig");
const draw_module = @import("../draw.zig");
const Region = @import("../../screen/Region.zig");

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var menu: stdx.Io.Terminal.Menu = undefined;
// docs:context var result: stdx.Io.Terminal.Menu.Result = undefined;
// docs:context var open_menu: ?stdx.Io.Terminal.Menu = undefined;
// docs:context var act: *const fn (usize) anyerror!void = undefined;

/// The type of this file.
const Menu = @This();
const Style = terminal_module.Style;
const Position = terminal_module.Position;

/// The cell of the screen where the menu opens, usually that of the click.
at: Position,
/// The index of the item under the pointer or the arrow keys, from 0.
selected: ?usize = null,
/// The number of items that the last `draw` showed.
count: usize = 0,
/// Where the last `draw` wrote the items, one on each row, in cells of the
/// screen.
rows: ?Region.Rect = null,
/// `true` after the pointer moved with a button down.
is_dragged: bool = false,

/// The settings of `draw`.
///
/// ```zig
/// // Two actions, with a dim border.
/// try menu.draw(screen.area(), .{ .items = &.{ "Open", "Delete" }, .style = .{ .dim = true } });
/// ```
pub const DrawOptions = struct {
    /// The text of each action. Those that do not fit are not shown, and a long
    /// text is cut.
    items: []const []const u8,
    /// The style of the border.
    style: Style = .{},
    /// The style of the items.
    text_style: Style = .{},
    /// The style of the selected item.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
};

/// What an event did to the menu.
///
/// ```zig
/// // Run the action, then close the menu.
/// switch (result) {
///     .chosen => |item| {
///         try act(item);
///         open_menu = null;
///     },
///     .cancelled => open_menu = null,
///     .used, .ignored => {},
/// }
/// ```
pub const Result = union(enum) {
    /// The event is not for a menu, such as a new window size.
    ignored,
    /// The menu took the event. It stays open.
    used,
    /// The user chose the item with this index. Close the menu.
    chosen: usize,
    /// The user pressed Escape or clicked outside. Close the menu.
    cancelled,
};

/// Writes the menu with its top left corner at `at`. When the menu does not fit
/// below `at`, it opens upwards. When it does not fit at the right, it moves to
/// the left. Call it after the rest of the frame.
///
/// It keeps the places of the items for the mouse events that `handle` gets.
///
/// ```zig
/// try menu.draw(screen.area(), .{ .items = &.{ "Open", "Rename" } });
/// ```
///
/// Errors: those of `draw.writeBox`.
pub fn draw(
    /// The menu.
    menu: *Menu,
    /// Usually the whole screen.
    area: Region,
    /// The items and the styles.
    options: DrawOptions,
) draw_module.Error!void {
    var widest: usize = 0;
    for (options.items) |item| widest = @max(widest, glyph_module.textWidth(item));
    const width: u16 = @intCast(@min(widest + 4, area.columns));
    const height: u16 = @intCast(@min(options.items.len + 2, area.rows));
    const row = menu.at.row -| area.position.row;
    const column = menu.at.column -| area.position.column;
    const box = area.sub(.{
        .row = if (row +| height <= area.rows) row else (row + 1) -| height,
        .column = @min(column, area.columns - width),
    }, .{ .rows = height, .columns = width });

    box.fill(" ", options.text_style);
    try draw_module.writeBox(box, &.{}, .{
        .width = box.columns,
        .height = box.rows,
        .style = options.style,
    });
    const inside = box.inset(1);
    menu.count = @min(options.items.len, inside.rows);
    menu.rows = inside.rect();
    if (menu.selected) |selected| {
        if (selected >= menu.count) menu.selected = null;
    }
    for (options.items[0..menu.count], 0..) |item, index| {
        const line = inside.row(@intCast(index));
        const style = if (menu.selected == index) options.selected_style else options.text_style;
        line.fill(" ", style);
        _ = line.printAt(.{ .column = 1 }, item, style);
    }
}

/// Moves with Up, Down and the pointer, chooses with Enter or a click, and closes
/// with Escape or a click outside the box. A drag from the click that opened the
/// menu, with its release on an item, also chooses. All buttons of the mouse
/// click. It does not look at the modifiers of a key.
///
/// The selection follows a pointer with no button down only when the terminal
/// reports such moves. It uses the places of the items from the last `draw`.
/// Call `draw` before the first event: a click is outside a menu that was not
/// drawn.
///
/// ```zig
/// const result = menu.handle(event);
/// ```
///
/// Returns what happened. It returns `.used` for all other keys, mouse events and
/// pasted text, and `.ignored` for the other events.
pub fn handle(
    /// The menu.
    menu: *Menu,
    /// The event.
    event: input_parser.Event,
) Result {
    return switch (event) {
        .key => |key| menu.handleKey(key),
        .mouse => |mouse| menu.handleMouse(mouse),
        .text => .used,
        .resize, .focus, .colour_scheme, .unknown, .wake => .ignored,
    };
}

/// Does the part of `handle` for a key. Returns what happened.
fn handleKey(
    /// The menu.
    menu: *Menu,
    /// The key that the user pressed.
    key: input_parser.Key,
) Result {
    const count = menu.count;
    // There is nothing to choose before `draw`, or with no items.
    if (count == 0 and key.code != .escape) return .used;
    switch (key.code) {
        .escape => return .cancelled,
        .enter => return if (menu.selected) |item| .{ .chosen = item } else .used,
        .up => menu.selected = if (menu.selected) |item| (item + count - 1) % count else count - 1,
        .down => menu.selected = if (menu.selected) |item| (item + 1) % count else 0,
        // lint:allow switch_else: the menu takes each other key, and does nothing.
        else => {},
    }

    return .used;
}

/// Does the part of `handle` for the mouse. Returns what happened.
fn handleMouse(
    /// The menu.
    menu: *Menu,
    /// The mouse event.
    mouse: input_parser.Mouse,
) Result {
    const item = menu.itemAt(mouse.position);
    switch (mouse.action) {
        .move => menu.selected = item,
        .drag => {
            menu.is_dragged = true;
            menu.selected = item;
        },
        .press => {
            if (item) |chosen| return .{ .chosen = chosen };
            if (!menu.isOnBox(mouse.position)) return .cancelled;
        },
        .release => {
            if (menu.is_dragged) {
                menu.is_dragged = false;
                if (item) |chosen| return .{ .chosen = chosen };
            }
        },
        .scroll_up, .scroll_down => {},
    }

    return .used;
}

/// Finds the item in a cell of the screen. Returns its index, or `null` when the
/// cell holds no item.
fn itemAt(
    /// The menu.
    menu: *const Menu,
    /// A cell of the screen.
    position: Position,
) ?usize {
    const rows = menu.rows orelse return null;
    if (!rows.contains(.{ .x = position.column, .y = position.row })) return null;
    const index: usize = @intCast(position.row - rows.origin.y);

    return if (index < menu.count) index else null;
}

/// Tells if a cell is on the menu. The border is part of the menu also. Returns
/// `false` before the first `draw`.
fn isOnBox(
    /// The menu.
    menu: *const Menu,
    /// A cell of the screen.
    position: Position,
) bool {
    const rows = menu.rows orelse return false;
    const column = @as(i32, position.column) - rows.origin.x;
    const row = @as(i32, position.row) - rows.origin.y;

    return column >= -1 and column <= rows.size.width and row >= -1 and row <= rows.size.height;
}
