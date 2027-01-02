//! The mouse of a `View`: what a press takes, what a drag moves and what a
//! release does.

const std = @import("std");
const input_parser = @import("../../input/input_parser.zig");
const terminal_module = @import("../../terminal.zig");
const graph_module = @import("graph.zig");
const layout_module = @import("layout.zig");
const paint = @import("paint.zig");
const overlay = @import("overlay.zig");
const View = @import("View.zig");

// docs:context var view: @import("View.zig") = undefined;
// docs:context const mouse: @import("../../input/input_parser.zig").Mouse = undefined;
// docs:context const calls: @import("graph.zig").Graph = .{ .nodes = &.{ .{ .label = "main" }, .{ .label = "parse" } }, .edges = &.{.{ .from = 0, .to = 1 }} };
// docs:context var places: [2]@import("graph.zig").Place = undefined;

const Graph = graph_module.Graph;
const Place = graph_module.Place;
const Position = terminal_module.Position;
const Mouse = input_parser.Mouse;
const Action = View.Action;
const nodes_max = graph_module.nodes_max;

/// The cells from the border where a drag pans.
const border_cells = 2;
/// The most cells of a side of a node after a resize.
const side_max = 200;

/// Handles the mouse. Returns what it did.
///
/// ```zig
/// // Give each mouse event to the view. A new edge is then in `connection`.
/// const action = handle(&view, mouse, calls, &places);
/// if (action == .connected) {
///     const from, const to = view.connection;
///     try writer.print("{d} -> {d}\n", .{ from, to });
/// }
/// ```
pub fn handle(
    /// The view.
    view: *View,
    /// The event.
    mouse: Mouse,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []Place,
) Action {
    const at = mouse.position;
    const inside = at.row >= view.corner.row and at.row - view.corner.row < view.size.rows and
        at.column >= view.corner.column and at.column - view.corner.column < view.size.columns;
    const on_map = if (view.map) |map| map.contains(at) else false;
    switch (mouse.action) {
        .press => {
            if (mouse.button == .middle or mouse.button == .none or (!inside and !on_map)) return .ignored;
            press(view, mouse, graph, places);
        },
        .drag => {
            if (view.drag == null) return .ignored;
            dragTo(view, at, graph, places);
        },
        .release => return release(view, at, graph, places),
        .scroll_up, .scroll_down => {
            if (!inside) return .ignored;
            scroll(view, mouse);
        },
        .move => return .ignored,
    }

    return .changed;
}

/// Zooms or pans for one turn of the wheel.
fn scroll(
    /// The view.
    view: *View,
    /// The event.
    mouse: Mouse,
) void {
    const is_up = mouse.action == .scroll_up;
    if (mouse.mods.shift) {
        view.offset.column +|= if (is_up) -4 else 4;
    } else if (mouse.mods.alt or view.wheel == .pan) {
        view.offset.row +|= if (is_up) -2 else 2;
    } else zoomStep(view, is_up, mouse.position);
}

/// Counts a turn of the wheel, and zooms after `wheel_notches` turns one way.
fn zoomStep(
    /// The view.
    view: *View,
    /// `true` for a turn that zooms in.
    is_in: bool,
    /// The cell below the pointer.
    at: Position,
) void {
    // A turn the other way starts the count again.
    if ((view.wheel_turns > 0) != is_in) view.wheel_turns = 0;
    view.wheel_turns += if (is_in) 1 else -1;
    if (@abs(view.wheel_turns) < view.wheel_notches) return;
    view.wheel_turns = 0;
    view.zoomTo(if (is_in) view.zoom.in() else view.zoom.out(), at);
}

/// Gives the zoomed cell of the graph at a cell of the screen.
fn cellAt(
    /// The view.
    view: *const View,
    /// A cell of the screen.
    at: Position,
) [2]i32 {
    return .{
        view.offset.column +| (@as(i32, at.column) - view.corner.column),
        view.offset.row +| (@as(i32, at.row) - view.corner.row),
    };
}

/// Gives the node at a zoomed cell, a selected one first, then the last one.
fn nodeAt(
    /// The view.
    view: *const View,
    /// The zoomed cell.
    cell: [2]i32,
    /// The zoomed places.
    shown: []const Place,
) ?usize {
    if (view.selected) |index| {
        if (index < shown.len and shown[index].contains(cell[0], cell[1])) return index;
    }
    var index = shown.len;
    while (index > 0) {
        index -= 1;
        if (shown[index].contains(cell[0], cell[1])) return index;
    }

    return null;
}

/// Starts a drag, or uses a button of the controls.
fn press(
    /// The view.
    view: *View,
    /// The event.
    mouse: Mouse,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []const Place,
) void {
    const at = mouse.position;
    if (overlay.buttonAt(view, at)) |button| return pushButton(view, button);
    var drag: View.Drag = .{ .kind = .pan, .last = at, .from = cellAt(view, at) };
    if (view.map) |map| {
        if (map.contains(at)) {
            drag.kind = .map;
            view.drag = drag;
            return showOnMap(view, at);
        }
    }
    var buffer: [nodes_max]Place = undefined;
    const shown = view.zoom.applyAll(places, &buffer);
    const adds = view.is_multi or mouse.mods.ctrl or mouse.mods.alt or mouse.mods.shift;
    const node = nodeAt(view, drag.from, shown);
    if (mouse.button == .right) {
        drag.kind = .box;
    } else if (node) |index| {
        pressNode(view, &drag, index, adds, graph, shown);
    } else pressBeside(view, &drag, adds, graph, shown);
    view.drag = drag;
}

/// Starts a drag beside the nodes: on an edge, or on the background.
fn pressBeside(
    /// The view.
    view: *View,
    /// The drag, which gets its kind.
    drag: *View.Drag,
    /// `true` when the drag draws a box.
    adds: bool,
    /// The nodes and edges.
    graph: Graph,
    /// The zoomed places.
    shown: []const Place,
) void {
    const found = paint.edgeAt(graph, shown, view.direction, drag.from[0], drag.from[1]) orelse {
        if (adds) drag.kind = .box;
        return;
    };
    view.deselect();
    view.selected_edge = found.index;
    if (!found.is_head or view.is_locked) return;
    drag.kind = .reconnect;
    drag.edge = found.index;
    drag.node = graph.edges[found.index].from;
}

/// Starts a drag on a node: a new edge, a new size or a move.
fn pressNode(
    /// The view.
    view: *View,
    /// The drag, which gets its kind.
    drag: *View.Drag,
    /// The node.
    index: usize,
    /// `true` when the click adds to the selection or takes from it.
    adds: bool,
    /// The nodes and edges.
    graph: Graph,
    /// The zoomed places.
    shown: []const Place,
) void {
    drag.node = index;
    if (adds) return toggleChosen(view, index);
    const place = shown[index];
    const is_down = view.direction == .top_down;
    const handle_column = place.column +| if (is_down) place.width / 2 else place.width -| 1;
    const handle_row = place.row +| if (is_down) place.height -| 1 else place.height / 2;
    const is_corner = drag.from[0] == place.column +| place.width -| 1 and drag.from[1] == place.row +| place.height -| 1;
    const is_pinned = graph.nodes[index].is_pinned;
    const can_edit = !view.is_locked and place.height >= 3;
    const was_selected = view.selected == index;
    if (!view.isSelected(index)) view.deselect();
    view.selected_edge = null;
    view.selected = index;
    if (can_edit and drag.from[0] == handle_column and drag.from[1] == handle_row) {
        drag.kind = .link;
    } else if (can_edit and was_selected and is_corner and view.zoom == .full and !is_pinned and view.chosen.count() == 0) {
        drag.kind = .resize;
        drag.size = .{ place.width, place.height };
    } else if (!view.is_locked and !is_pinned) drag.kind = .move;
}

/// Adds a node to the selection, or takes it out.
fn toggleChosen(
    /// The view.
    view: *View,
    /// The node.
    index: usize,
) void {
    if (view.selected) |old| view.chosen.set(old);
    view.selected_edge = null;
    if (view.chosen.isSet(index)) {
        view.chosen.unset(index);
        view.selected = view.chosen.findFirstSet();
        return;
    }
    view.chosen.set(index);
    view.selected = index;
}

/// Does what a button of the controls tells.
fn pushButton(
    /// The view.
    view: *View,
    /// The button.
    button: overlay.Button,
) void {
    switch (button) {
        .zoom_in => view.zoomTo(view.zoom.in(), null),
        .zoom_out => view.zoomTo(view.zoom.out(), null),
        .fit => view.fit(),
        .reset => view.zoomTo(.full, null),
        .lock => view.is_locked = !view.is_locked,
        .multi => view.is_multi = !view.is_multi,
    }
}

/// Puts the cell of the graph below the mouse on the map in the middle.
fn showOnMap(
    /// The view.
    view: *View,
    /// The cell of the screen.
    at: Position,
) void {
    const map = view.map orelse return;
    const target = map.locate(at);
    const middle = view.zoom.point(target[0], target[1]);
    view.offset = .{
        .column = middle[0] -| view.size.columns / 2,
        .row = middle[1] -| view.size.rows / 2,
    };
}

/// Moves what the drag holds to the mouse.
fn dragTo(
    /// The view.
    view: *View,
    /// Where the mouse is now.
    at: Position,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []Place,
) void {
    var drag = view.drag orelse return;
    const columns = @as(i32, at.column) - drag.last.column;
    const rows = @as(i32, at.row) - drag.last.row;
    drag.last = at;
    drag.is_moved = true;
    switch (drag.kind) {
        .pan => {
            // The graph follows the mouse, so the view goes the other way.
            view.offset.column -|= columns;
            view.offset.row -|= rows;
        },
        .map => showOnMap(view, at),
        .link, .reconnect, .move, .box, .resize => {},
    }
    view.drag = drag;
    follow(view, graph, places);
}

/// Puts the nodes, the size or the box where the drag now is.
fn follow(
    /// The view.
    view: *View,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []Place,
) void {
    var drag = view.drag orelse return;
    const cell = cellAt(view, drag.last);
    const total = view.zoom.unscale(cell[0] -| drag.from[0], cell[1] -| drag.from[1]);
    switch (drag.kind) {
        .pan, .map, .link, .reconnect => {},
        .box => chooseBox(view, drag.from, cell, places),
        .resize => resize(graph, places, drag, total),
        .move => {
            for (places, graph.nodes[0..places.len], 0..) |*place, node, index| {
                if (!view.isSelected(index) or node.is_pinned) continue;
                place.column +|= total[0] -| drag.moved[0];
                place.row +|= total[1] -| drag.moved[1];
            }
            drag.moved = total;
        },
    }
    view.drag = drag;
}

/// Gives a node its new size. It stays large enough for its label.
fn resize(
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []Place,
    /// The drag of the corner.
    drag: View.Drag,
    /// The move of the corner, in cells of the graph.
    total: [2]i32,
) void {
    const index = drag.node orelse return;
    if (index >= places.len) return;
    var least: [1]Place = .{.{}};
    layout_module.measure(.{ .nodes = graph.nodes[index..][0..1] }, &least);
    const width = std.math.clamp(@as(i32, drag.size[0]) +| total[0], least[0].width, @max(least[0].width, side_max));
    const height = std.math.clamp(@as(i32, drag.size[1]) +| total[1], least[0].height, @max(least[0].height, side_max));
    places[index].width = @intCast(width);
    places[index].height = @intCast(height);
}

/// Selects the nodes that touch the box.
fn chooseBox(
    /// The view.
    view: *View,
    /// The zoomed cell where the box started.
    from: [2]i32,
    /// The zoomed cell where it ends.
    to: [2]i32,
    /// The places of the nodes.
    places: []const Place,
) void {
    const box: Place = .{
        .column = @min(from[0], to[0]),
        .row = @min(from[1], to[1]),
        .width = std.math.lossyCast(u16, @abs(to[0] -| from[0]) +| 1),
        .height = std.math.lossyCast(u16, @abs(to[1] -| from[1]) +| 1),
    };
    view.deselect();
    for (places, 0..) |place, index| {
        if (!overlay.overlaps(box, view.zoom.apply(place))) continue;
        view.chosen.set(index);
        view.selected = view.selected orelse index;
    }
}

/// Ends a drag. Returns what it did.
fn release(
    /// The view.
    view: *View,
    /// Where the button went up.
    at: Position,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []Place,
) Action {
    const held = view.drag orelse return .ignored;
    // The last move can come only with the release.
    if (held.is_moved and !std.meta.eql(held.last, at)) dragTo(view, at, graph, places);
    const drag = view.drag orelse return .ignored;
    view.drag = null;
    // A click on the background, and not a pan, selects nothing.
    if (drag.kind == .pan and !drag.is_moved and view.selected_edge == null) view.deselect();
    if (drag.kind != .link and drag.kind != .reconnect) return .changed;
    if (!drag.is_moved or at.column < view.corner.column or at.row < view.corner.row) return .changed;
    var buffer: [nodes_max]Place = undefined;
    const shown = view.zoom.applyAll(places, &buffer);
    const to = nodeAt(view, cellAt(view, at), shown) orelse return .changed;
    const from = drag.node orelse return .changed;
    if (drag.kind == .link) {
        if (to == from) return .changed;
        view.connection = .{ @intCast(from), @intCast(to) };
        return .connected;
    }
    if (drag.edge >= graph.edges.len or to == graph.edges[drag.edge].to) return .changed;
    view.connection = .{ @intCast(from), @intCast(to) };
    view.reconnected = drag.edge;

    return .reconnected;
}

/// Pans when a drag is near the border. Returns `true` when the view moved.
///
/// ```zig
/// // On a timer, so that a drag at the border moves the view.
/// const moved = step(&view, calls, &places);
/// ```
pub fn step(
    /// The view.
    view: *View,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []Place,
) bool {
    const drag = view.drag orelse return false;
    if (!drag.is_moved or drag.kind == .pan or drag.kind == .map) return false;
    const column = @as(i32, drag.last.column) - view.corner.column;
    const row = @as(i32, drag.last.row) - view.corner.row;
    var across: i32 = 0;
    var down: i32 = 0;
    if (column < border_cells) across = -2;
    if (column >= @as(i32, view.size.columns) - border_cells) across = 2;
    if (row < border_cells) down = -1;
    if (row >= @as(i32, view.size.rows) - border_cells) down = 1;
    if (across == 0 and down == 0) return false;
    view.offset.column +|= across;
    view.offset.row +|= down;
    follow(view, graph, places[0..@min(graph.nodes.len, places.len)]);

    return true;
}
