//! Which item of a list or a table is selected, and where the view starts. The
//! program keeps it from one frame to the next.
//!
//! ```zig
//! var state: stdx.Io.Terminal.ListState = .{};
//! // For each event:
//! _ = state.handle(key, names.len);
//! // In each frame:
//! stdx.Io.Terminal.draw.writeList(area, names, &state, .{});
//! ```

const std = @import("std");
const input_parser = @import("../../input/input_parser.zig");

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;
// docs:context const names: []const []const u8 = &.{};
// docs:context var state: stdx.Io.Terminal.ListState = undefined;
// docs:context const count: usize = 0;

/// The type of this file.
const ListState = @This();

/// The index of the selected item, from 0. It has no meaning when the list is
/// empty.
selected: usize = 0,
/// The first item that the view shows. `view` moves it.
offset: usize = 0,
/// The number of rows of the last view, for the page keys.
page: usize = 1,
/// The items to keep in sight above and below the selected one, so that the view
/// moves before the selection reaches the edge.
padding: usize = 0,

/// The items that fit in a view: those from `start` to the item before `end`.
///
/// ```zig
/// // Draw only the items in the view.
/// const range = state.view(names.len, area.rows);
/// const visible = names[range.start..range.end];
/// ```
pub const Range = struct {
    /// The first item.
    start: usize,
    /// The item after the last one.
    end: usize,
};

/// Selects an item. An index after the last item selects the last item.
///
/// ```zig
/// state.select(0, names.len);
/// ```
pub fn select(
    /// The state.
    state: *ListState,
    /// The item.
    index: usize,
    /// The number of items.
    count: usize,
) void {
    state.selected = @min(index, count -| 1);
}

/// Moves the selection with the Up, Down, Page Up, Page Down, Home and End keys.
/// A page is the number of rows of the last `view`. Letters such as `j` are the
/// choice of the program.
///
/// ```zig
/// if (state.handle(key, names.len)) continue;
/// ```
///
/// Returns `true` when the key is one of these with no modifier, also when the
/// selection cannot move.
pub fn handle(
    /// The state.
    state: *ListState,
    /// The key that the user pressed.
    key: input_parser.Key,
    /// The number of items.
    count: usize,
) bool {
    const last = count -| 1;
    const index = switch (key.code) {
        .up => state.selected -| 1,
        .down => state.selected +| 1,
        .page_up => state.selected -| state.page,
        .page_down => state.selected +| state.page,
        .home => 0,
        .end => last,
        // lint:allow switch_else: each other key is not for a list.
        else => return false,
    };
    // A key with Ctrl or another modifier is for the program.
    if (!std.meta.eql(key.mods, .{})) return false;
    state.select(index, count);

    return true;
}

/// Moves the view as little as possible, so that it shows the selected item.
/// Call it once in each frame. `draw.writeList` and `draw.writeTable` call it for
/// you. It also keeps `selected` inside the list, and keeps `rows` for the page
/// keys.
///
/// ```zig
/// const range = state.view(names.len, area.rows);
/// for (names[range.start..range.end], 0..) |name, row| area.row(@intCast(row)).print(name, .{});
/// ```
///
/// Returns the items to draw.
pub fn view(
    /// The state.
    state: *ListState,
    /// The number of items.
    count: usize,
    /// The number of rows of the view.
    rows: usize,
) Range {
    state.page = @max(rows, 1);
    state.select(state.selected, count);
    // A list that became shorter, or a view that became taller, leaves no gap.
    state.offset = @min(state.offset, count -| rows);
    // A small view cannot have the full padding at both sides.
    const padding = @min(state.padding, (rows -| 1) / 2);
    if (state.selected < state.offset + padding) state.offset = state.selected -| padding;
    if (rows > 0 and state.selected + padding >= state.offset + rows) {
        state.offset = @min(state.selected + padding + 1, count) -| rows;
    }

    return .{ .start = state.offset, .end = @min(state.offset + rows, count) };
}

/// Finds the item in a row of the view, for a mouse click.
///
/// ```zig
/// if (area.locate(mouse.position)) |cell| {
///     if (state.at(cell.row, names.len)) |index| state.select(index, names.len);
/// }
/// ```
///
/// Returns the index of the item, or `null` for a row after the last item or
/// below the last view.
pub fn at(
    /// The state.
    state: ListState,
    /// A row of the view. 0 is the top.
    row: usize,
    /// The number of items.
    count: usize,
) ?usize {
    const index = state.offset +| row;

    return if (index < count and row < state.page) index else null;
}
