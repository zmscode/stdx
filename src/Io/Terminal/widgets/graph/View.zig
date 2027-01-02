//! A graph that the user can move in and edit: selected nodes, a position and a
//! zoom level of the view, and nodes that the mouse moves. It can also show a
//! box of controls and a map over the graph.
//!
//! ```zig
//! var places: [nodes.len]graph.Place = undefined;
//! try graph.layout(calls, &places, .{});
//! var view: graph.View = .{ .has_controls = true, .minimap = .{ .rows = 8, .columns = 24 } };
//! // In each frame:
//! view.draw(area, calls, &places, .{});
//! // For each event:
//! if (view.handle(event, calls, &places) == .activated) {
//!     // Open the item that this node shows.
//!     const opened = view.selected.?;
//!     try writer.print("open {s}\n", .{nodes[opened].label});
//! }
//! // On a timer, so that a drag at the border moves the view:
//! _ = view.step(calls, &places);
//! ```

const std = @import("std");
const input_parser = @import("../../input/input_parser.zig");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const graph_module = @import("graph.zig");
const paint = @import("paint.zig");
const overlay = @import("overlay.zig");
const pointer = @import("pointer.zig");
const Zoom = @import("zoom.zig").Zoom;

const Graph = graph_module.Graph;
const Node = graph_module.Node;
const Edge = graph_module.Edge;
const Place = graph_module.Place;
const DrawOptions = paint.DrawOptions;
const Position = terminal_module.Position;
const Key = input_parser.Key;
const nodes_max = graph_module.nodes_max;

// docs:context const graph = @import("graph.zig");
// docs:context var nodes: [2]graph.Node = undefined;
// docs:context var edges: [1]graph.Edge = undefined;
// docs:context var calls: graph.Graph = undefined;
// docs:context var places: [4]graph.Place = undefined;
// docs:context var event: input_parser.Event = undefined;
// docs:context var mouse: input_parser.Mouse = undefined;
// docs:context const input_parser = @import("../../input/input_parser.zig");
// docs:context const Region = @import("../../screen/Region.zig");
// docs:context var key: input_parser.Key = undefined;
// docs:context var area: Region = undefined;
// docs:context var index: usize = 0;
// docs:context var found: usize = 0;
// docs:context var node_count: usize = 0;
// docs:context var edge_count: usize = 0;
// docs:context var redraw: bool = false;
// docs:context var names: std.ArrayList([]const u8) = .empty;

/// The type of this file.
const View = @This();

/// The columns of one step of a pan. A step down is one line.
const pan_columns = 4;

/// The index of the selected node. With more selected nodes, it is the main one.
selected: ?usize = null,
/// More selected nodes, which move and go together with `selected`.
chosen: DrawOptions.Chosen = .empty,
/// The index of the selected edge.
selected_edge: ?usize = null,
/// The zoomed cell of the graph at the top left of the view.
offset: DrawOptions.Offset = .{},
/// How far the view is from the graph.
zoom: Zoom = .full,
/// `true` for view only: the user can pan, zoom and select, and changes nothing.
is_locked: bool = false,
/// `true` when each click adds a node to the selection, and a drag on the
/// background draws a box. It is for a terminal that keeps Ctrl with the mouse.
is_multi: bool = false,
/// What the wheel does. Alt with the wheel pans, and Shift pans across.
wheel: Wheel = .zoom,
/// The number of turns of the wheel for one zoom level. A trackpad sends many
/// turns, so a larger number makes the zoom calmer. 0 has the effect of 1.
wheel_notches: u8 = 3,
/// The turns of the wheel towards the next zoom level: more than 0 is in.
wheel_turns: i16 = 0,
/// Shows buttons to zoom, fit and lock, at the bottom left.
has_controls: bool = false,
/// The size of a map over the bottom right of the graph, or `null` for none.
/// A click or a drag on the map moves the view.
minimap: ?terminal_module.Size = null,
/// Where the last `draw` put the view, for the mouse.
corner: Position = .{},
/// The size of the last `draw`.
size: terminal_module.Size = .{ .rows = 0, .columns = 0 },
/// The zoomed rectangle of the last `draw`.
extent: graph_module.Extent = .{},
/// What the mouse moves while its button is down.
drag: ?Drag = null,
/// `false` until the first `draw`, which puts the graph in the middle.
is_placed: bool = false,
/// `true` from `fit` to the next `draw`.
is_fit_wanted: bool = false,
/// The direction of the last `draw`.
direction: @FieldType(DrawOptions, "direction") = .top_down,
/// The ends of the edge that the user made or moved. The program changes its
/// edges when `handle` returns `.connected` or `.reconnected`.
connection: [2]u16 = .{ 0, 0 },
/// The index of the edge that the user moved, for `.reconnected`.
reconnected: usize = 0,
/// Where the last `draw` put the map, for the mouse.
map: ?overlay.Map = null,
/// The top left cell of the controls of the last `draw`.
controls_at: ?Position = null,

/// What the wheel does.
///
/// ```zig
/// var view: stdx.Io.Terminal.graph.View = .{ .wheel = .pan };
/// ```
pub const Wheel = enum {
    /// Changes the zoom level, and keeps the cell below the pointer.
    zoom,
    /// Moves the view up and down.
    pan,
};

/// A move of the mouse with its button down.
///
/// ```zig
/// const is_dragging = view.drag != null;
/// ```
pub const Drag = struct {
    /// What the mouse moves.
    kind: Kind,
    /// The node that the button went down on.
    node: ?usize = null,
    /// The index of the edge that gets a new end, for `.reconnect`.
    edge: usize = 0,
    /// The cell of the screen where the mouse was last.
    last: Position,
    /// The zoomed cell of the graph where the button went down.
    from: [2]i32,
    /// The move of the nodes so far, in cells of the graph.
    moved: [2]i32 = .{ 0, 0 },
    /// The width and height of `node` before a resize.
    size: [2]u16 = .{ 0, 0 },
    /// `true` after the mouse moved with its button down.
    is_moved: bool = false,

    /// The things that a drag can move.
    ///
    /// ```zig
    /// const makes_edge = if (view.drag) |drag| drag.kind == .link else false;
    /// ```
    pub const Kind = enum {
        /// The whole view.
        pan,
        /// The selected nodes.
        move,
        /// The end of a new edge.
        link,
        /// The head of an edge.
        reconnect,
        /// A box that selects the nodes in it.
        box,
        /// The bottom right corner of a node.
        resize,
        /// The part that shows, on the map.
        map,
    };
};

/// What an event did.
///
/// ```zig
/// if (view.handle(event, calls, &places) == .ignored) {
///     // Use the event for the keys of your program.
///     redraw = true;
/// }
/// ```
pub const Action = enum {
    /// The event is not for the view.
    ignored,
    /// The view changed, so draw again.
    changed,
    /// The user pressed Enter on the selected node.
    activated,
    /// The user dragged from the handle of a node to another: see `connection`.
    connected,
    /// The user dragged the head of the edge `reconnected` to another node: see
    /// `connection` for its new ends.
    reconnected,
    /// The user pressed Delete on the selection. Call `remove`, or do nothing.
    delete,
};

/// Draws the view of the graph, and its controls and map. The first call puts the
/// graph in the middle, and a small graph stays whole in view.
///
/// ```zig
/// view.draw(area, calls, &places, .{ .direction = .left_right });
/// ```
pub fn draw(
    /// The view.
    view: *View,
    /// Where it goes.
    area: Region,
    /// The nodes and edges.
    graph: Graph,
    /// The place of each node.
    places: []const Place,
    /// How it looks. The view sets `offset`, `zoom` and the selection.
    options: DrawOptions,
) void {
    view.corner = area.position;
    view.size = .{ .rows = area.rows, .columns = area.columns };
    view.direction = options.direction;
    var own = options;
    if (view.is_fit_wanted and area.rows > 0) view.applyFit(graph, places, own);
    own.zoom = view.zoom;
    view.extent = paint.bounds(graph, places, own);
    if (!view.is_placed and area.rows > 0) view.centreExtent(0);

    own.offset = view.offset;
    own.selected = view.selected;
    own.chosen = view.chosen;
    own.selected_edge = view.selected_edge;
    paint.draw(area, graph, places, own);
    overlay.draw(view, area, graph, places, own);
}

/// Draws a small map of the whole graph with the part that shows, such as in a
/// panel beside the view. A click or a drag on it then moves the view. Use the
/// field `minimap` for a map over the graph.
///
/// ```zig
/// view.drawMap(area.sub(.{}, .{ .rows = 8, .columns = 26 }), &places);
/// ```
pub fn drawMap(
    /// The view, after a `draw`.
    view: *View,
    /// Where the map goes. It fills all of it.
    area: Region,
    /// The places of the nodes.
    places: []const Place,
) void {
    overlay.drawMap(view, area, &.{}, places);
}

/// Gives the region inside the outline of a node, to draw a widget of your own.
/// See `inner` of the module.
///
/// ```zig
/// if (view.inner(area, places[2])) |body| body.print("12 ms", .{});
/// ```
///
/// Returns `null` at a level other than `full`, when a part is out of sight, and
/// when the controls or the map are over it.
pub fn inner(
    /// The view, after a `draw`.
    view: *const View,
    /// The region of the view.
    area: Region,
    /// The place of the node.
    place: Place,
) ?Region {
    if (view.zoom != .full) return null;
    const body = paint.inner(area, place, view.offset) orelse return null;

    return if (overlay.covers(view, body)) null else body;
}

/// Shows the whole graph at the nearest level that holds it, in the middle. The
/// next `draw` or `handle` does it. A graph that no level holds starts at its
/// top left.
///
/// ```zig
/// view.fit();
/// ```
pub fn fit(
    /// The view.
    view: *View,
) void {
    view.is_fit_wanted = true;
}

/// Finds the level and the position for `fit`.
fn applyFit(
    /// The view.
    view: *View,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []const Place,
    /// How the graph looks.
    options: DrawOptions,
) void {
    view.is_fit_wanted = false;
    // The controls are at the bottom, so the graph stays above them.
    const reserved: u16 = if (view.has_controls) overlay.controls_rows else 0;
    const rows = view.size.rows -| reserved;
    var own = options;
    for (std.enums.values(Zoom)) |level| {
        view.zoom = level;
        own.zoom = level;
        view.extent = paint.bounds(graph, places, own);
        if (view.extent.width <= view.size.columns and view.extent.height <= rows) break;
    }
    view.centreExtent(reserved);
}

/// Puts the drawing in the middle, or its top left when it is too large.
fn centreExtent(
    /// The view.
    view: *View,
    /// Lines at the bottom that stay free.
    reserved: u16,
) void {
    view.is_placed = true;
    const columns: i64 = view.size.columns;
    const rows: i64 = view.size.rows -| reserved;
    const spare_columns = @max(columns - view.extent.width, 0);
    const spare_rows = @max(rows - view.extent.height, 0);
    view.offset = .{
        .column = view.extent.column -| @as(i32, @intCast(@divFloor(spare_columns, 2))),
        .row = view.extent.row -| @as(i32, @intCast(@divFloor(spare_rows, 2))),
    };
}

/// Changes the zoom level, and keeps one cell of the screen on the same part of
/// the graph.
///
/// ```zig
/// view.zoomTo(.half, mouse.position);
/// ```
pub fn zoomTo(
    /// The view, after a `draw`.
    view: *View,
    /// The new level.
    zoom: Zoom,
    /// The cell of the screen that stays, or `null` for the middle of the view.
    at: ?Position,
) void {
    if (zoom == view.zoom) return;
    const column: i32 = if (at) |cell| @as(i32, cell.column) - view.corner.column else view.size.columns / 2;
    const row: i32 = if (at) |cell| @as(i32, cell.row) - view.corner.row else view.size.rows / 2;
    const old = view.zoom.unscale(view.offset.column +| column, view.offset.row +| row);
    const new = zoom.point(old[0], old[1]);
    view.zoom = zoom;
    view.offset = .{ .column = new[0] -| column, .row = new[1] -| row };
}

/// Moves the view so that a node is in its middle.
///
/// ```zig
/// view.centre(places[index]);
/// ```
pub fn centre(
    /// The view, after a `draw`.
    view: *View,
    /// The place of the node, in cells of the graph.
    place: Place,
) void {
    const shown = view.zoom.apply(place);
    view.offset = .{
        .column = shown.column +| shown.width / 2 -| view.size.columns / 2,
        .row = shown.row +| shown.height / 2 -| view.size.rows / 2,
    };
}

/// Moves the view as little as possible so that a node shows.
///
/// ```zig
/// view.selected = found;
/// view.reveal(places[found]);
/// ```
pub fn reveal(
    /// The view, after a `draw`.
    view: *View,
    /// The place of the node, in cells of the graph.
    place: Place,
) void {
    const shown = view.zoom.apply(place);
    const right = shown.column +| shown.width -| view.size.columns;
    const bottom = shown.row +| shown.height -| view.size.rows;
    view.offset.column = @min(@max(view.offset.column, right), shown.column);
    view.offset.row = @min(@max(view.offset.row, bottom), shown.row);
}

/// Tells if a node is in the selection.
///
/// ```zig
/// if (view.isSelected(index)) try names.append(gpa, nodes[index].label);
/// ```
///
/// Returns `true` for `selected` and for a node of `chosen`.
pub fn isSelected(
    /// The view.
    view: *const View,
    /// The index of a node.
    index: usize,
) bool {
    if (view.selected == index) return true;

    return index < nodes_max and view.chosen.isSet(index);
}

/// Tells if a node or an edge is selected, such as to decide what Escape does.
///
/// ```zig
/// if (key.is(.escape) and !view.hasSelection()) return;
/// ```
///
/// Returns `true` when the selection is not empty.
pub fn hasSelection(
    /// The view.
    view: *const View,
) bool {
    return view.selected != null or view.selected_edge != null or view.chosen.count() > 0;
}

/// Empties the selection.
///
/// ```zig
/// view.deselect();
/// ```
pub fn deselect(
    /// The view.
    view: *View,
) void {
    view.selected = null;
    view.selected_edge = null;
    view.chosen = .empty;
}

/// Selects each node.
///
/// ```zig
/// view.selectAll(nodes.len);
/// ```
pub fn selectAll(
    /// The view.
    view: *View,
    /// The number of nodes. At most `nodes_max` count.
    count: usize,
) void {
    view.deselect();
    const limit = @min(count, nodes_max);
    for (0..limit) |index| view.chosen.set(index);
    if (limit > 0) view.selected = 0;
}

/// Pans when a drag is near the border of the view, and moves what the drag
/// holds. Call it on a timer, such as 10 times each second.
///
/// ```zig
/// if (view.step(calls, &places)) redraw = true;
/// ```
///
/// Returns `true` when the view moved.
pub fn step(
    /// The view.
    view: *View,
    /// The nodes and edges.
    graph: Graph,
    /// The places, which a drag changes.
    places: []Place,
) bool {
    return pointer.step(view, graph, places);
}

/// What `remove` left.
///
/// ```zig
/// const left = view.remove(&nodes, &places, &edges);
/// node_count = left.node_count;
/// ```
pub const Removal = struct {
    /// The number of nodes that stay, at the start of the slice.
    node_count: usize,
    /// The number of edges that stay, at the start of the slice.
    edge_count: usize,
    /// The new index of each old node, or `null` for a removed one. Use it for
    /// your own indices, such as the members of a group.
    new_index: [nodes_max]?u16,
};

/// Takes the selected nodes and edges out of the slices, such as for `.delete`.
/// It also takes the edges of a removed node. A pinned node stays. The rest
/// keeps its order, and the selection is then empty.
///
/// ```zig
/// const left = view.remove(nodes[0..node_count], places[0..node_count], edges[0..edge_count]);
/// node_count = left.node_count;
/// edge_count = left.edge_count;
/// ```
///
/// Returns the new counts. Asserts that `places` has one item for each node.
pub fn remove(
    /// The view.
    view: *View,
    /// The nodes, at most `nodes_max`.
    nodes: []Node,
    /// The places of the nodes.
    places: []Place,
    /// The edges.
    edges: []Edge,
) Removal {
    std.debug.assert(places.len == nodes.len and nodes.len <= nodes_max);
    var left: Removal = .{ .node_count = 0, .edge_count = 0, .new_index = @splat(null) };
    for (nodes, places, 0..) |node, place, index| {
        if (view.isSelected(index) and !node.is_pinned) continue;
        left.new_index[index] = @intCast(left.node_count);
        nodes[left.node_count] = node;
        places[left.node_count] = place;
        left.node_count += 1;
    }
    for (edges, 0..) |edge, index| {
        if (view.selected_edge == index or edge.from >= nodes.len or edge.to >= nodes.len) continue;
        var kept = edge;
        kept.from = left.new_index[edge.from] orelse continue;
        kept.to = left.new_index[edge.to] orelse continue;
        edges[left.edge_count] = kept;
        left.edge_count += 1;
    }
    view.deselect();
    view.drag = null;

    return left;
}

/// Handles a key or the mouse.
///
/// - The arrows select the nearest node on that side. With Shift, and with
///   `h`, `j`, `k` and `l`, they pan.
/// - Tab and Shift-Tab select the next and the previous node. Ctrl-A selects all.
/// - `+` and `-` change the zoom level, `0` goes to `full`, `f` fits the whole
///   graph, and `c` centres the selected node.
/// - `i` locks and unlocks the view. `m` changes `is_multi`.
/// - Delete and Backspace return `.delete`.
/// - A click selects a node or an edge, and a click on the background selects
///   none. Ctrl or Alt with a click adds a node to the selection.
/// - A drag moves the selected nodes, or the view. Ctrl, Alt or the right button
///   draws a box that selects.
/// - A drag from the lower handle of a node makes an edge. A drag of the head of
///   an edge moves it. A drag of the corner `◢` changes the size of a node.
/// - Escape selects none. With no selection, the view ignores it.
/// - The wheel zooms at the pointer: see `wheel`.
///
/// ```zig
/// _ = view.handle(event, calls, &places);
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The view.
    view: *View,
    /// The event.
    event: input_parser.Event,
    /// The nodes and edges.
    graph: Graph,
    /// The places, which a drag changes.
    places: []Place,
) Action {
    const known = places[0..@min(graph.nodes.len, places.len)];
    const action: Action = switch (event) {
        .key => |key| view.handleKey(key, known),
        .mouse => |mouse| pointer.handle(view, mouse, graph, known),
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => .ignored,
    };
    if (view.is_fit_wanted and view.size.rows > 0) view.applyFit(graph, known, .{ .direction = view.direction });

    return action;
}

/// Handles a key. Returns what it did.
fn handleKey(
    /// The view.
    view: *View,
    /// The key.
    key: Key,
    /// The places of the nodes.
    places: []const Place,
) Action {
    if (key.mods.shift and view.pan(key.code)) return .changed;
    if (key.is(.enter)) return if (view.selected == null) .ignored else .activated;
    if (key.is(.delete) or key.is(.backspace)) {
        return if (view.is_locked or !view.hasSelection()) .ignored else .delete;
    }
    if (view.handleViewKey(key)) return .changed;
    if (places.len == 0) return .ignored;
    if (key.is(.ctrl('a'))) {
        view.selectAll(places.len);
        return .changed;
    }
    const current = if (view.selected) |index| @min(index, places.len - 1) else null;
    if (key.is(.char('c'))) {
        view.centre(places[current orelse return .ignored]);
        return .changed;
    }
    const next = nextNode(key, current, places) orelse return .ignored;
    view.deselect();
    view.selected = next;
    view.reveal(places[next]);

    return .changed;
}

/// Handles a key that needs no node. Returns `false` for another key.
fn handleViewKey(
    /// The view.
    view: *View,
    /// The key.
    key: Key,
) bool {
    if (key.is(.escape)) {
        if (!view.hasSelection()) return false;
        view.deselect();
        return true;
    }
    if (key.code != .char or key.mods.ctrl or key.mods.alt or key.mods.super) return false;
    switch (key.code.char) {
        'f' => view.fit(),
        '+', '=' => view.zoomTo(view.zoom.in(), null),
        '-' => view.zoomTo(view.zoom.out(), null),
        '0' => view.zoomTo(.full, null),
        'i' => view.is_locked = !view.is_locked,
        'm' => view.is_multi = !view.is_multi,
        'h' => _ = view.pan(.left),
        'j' => _ = view.pan(.down),
        'k' => _ = view.pan(.up),
        'l' => _ = view.pan(.right),
        else => return false,
    }

    return true;
}

/// Gives the node that a key selects, or `null` when the key selects none.
fn nextNode(
    /// The key.
    key: Key,
    /// The selected node.
    current: ?usize,
    /// The places of the nodes, which are not empty.
    places: []const Place,
) ?usize {
    const is_arrow = key.is(.up) or key.is(.down) or key.is(.left) or key.is(.right);
    if (is_arrow) return if (current) |from| nearest(key.code, from, places) orelse from else 0;
    if (key.code != .tab) return null;
    const from = current orelse return if (key.mods.shift) places.len - 1 else 0;

    return (from + if (key.mods.shift) places.len - 1 else 1) % places.len;
}

/// Finds the node that is nearest on the side of an arrow. A cell is about twice
/// as high as it is wide, so columns count half.
fn nearest(
    /// An arrow.
    arrow: input_parser.Code,
    /// The node to start from.
    from: usize,
    /// The places of the nodes.
    places: []const Place,
) ?usize {
    const start = middle(places[from]);
    var best: ?usize = null;
    var best_score: i64 = std.math.maxInt(i64);
    for (places, 0..) |place, index| {
        const at = middle(place);
        const across = @divTrunc(at[0] - start[0], 2);
        const down = at[1] - start[1];
        const is_upright = arrow == .up or arrow == .down;
        const along = if (is_upright) down else across;
        const ahead = if (arrow == .up or arrow == .left) -along else along;
        if (index == from or ahead <= 0) continue;
        const aside = if (is_upright) across else down;
        const score = ahead + 2 * @as(i64, @intCast(@abs(aside)));
        if (score >= best_score) continue;
        best = index;
        best_score = score;
    }

    return best;
}

/// Gives the middle of a place: its column and its row.
fn middle(
    /// The place.
    place: Place,
) [2]i64 {
    return .{ @as(i64, place.column) + place.width / 2, @as(i64, place.row) + place.height / 2 };
}

/// Moves the view for an arrow. Returns `false` for another key.
fn pan(
    /// The view.
    view: *View,
    /// The key.
    code: input_parser.Code,
) bool {
    const is_upright = code == .up or code == .down;
    const is_across = code == .left or code == .right;
    const sign: i32 = if (code == .up or code == .left) -1 else 1;
    if (is_upright) view.offset.row +|= sign;
    if (is_across) view.offset.column +|= sign * pan_columns;

    return is_upright or is_across;
}
