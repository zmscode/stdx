//! A graph that the user can move in: a selected node, a position of the view,
//! and nodes that the mouse drags.
//!
//! ```zig
//! var places: [nodes.len]graph.Place = undefined;
//! try graph.layout(calls, &places, .{});
//! var view: graph.View = .{};
//! // In each frame:
//! view.draw(area, calls, &places, .{});
//! // For each event:
//! if (view.handle(event, calls, &places) == .activated) open(view.selected.?);
//! ```

const std = @import("std");
const input_parser = @import("../../input/input_parser.zig");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const graph_module = @import("graph.zig");
const paint = @import("paint.zig");

const Graph = graph_module.Graph;
const Place = graph_module.Place;
const DrawOptions = paint.DrawOptions;
const Position = terminal_module.Position;
const Key = input_parser.Key;
const Mouse = input_parser.Mouse;

/// The type of this file.
const View = @This();

/// The columns of one step of a pan. A step down is one line.
const pan_columns = 4;

/// The index of the selected node.
selected: ?usize = null,
/// The cell of the graph at the top left of the view.
offset: DrawOptions.Offset = .{},
/// Where the last `draw` put the view, for the mouse.
corner: Position = .{},
/// The size of the last `draw`.
size: terminal_module.Size = .{ .rows = 0, .columns = 0 },
/// The rectangle of the last `draw`, for `fit`.
extent: graph_module.Extent = .{},
/// What the mouse moves while its button is down.
drag: ?Drag = null,
/// `false` until the first `draw`, which puts the graph in the middle.
is_placed: bool = false,
/// The direction of the last `draw`.
direction: @FieldType(DrawOptions, "direction") = .top_down,
/// The ends of the edge that the user made with the mouse. The program adds the
/// edge when `handle` returns `.connected`.
connection: [2]u16 = .{ 0, 0 },

/// A move of the mouse with its button down.
///
/// ```zig
/// const is_dragging = view.drag != null;
/// ```
pub const Drag = struct {
    /// The node that moves, or `null` when the whole view moves.
    node: ?usize,
    /// The cell of the screen where the mouse was last.
    last: Position,
    /// `true` when the drag started on the handle of `node` and makes an edge.
    is_link: bool = false,
    /// `true` after the mouse moved with its button down.
    is_moved: bool = false,
};

/// What an event did.
///
/// ```zig
/// if (view.handle(event, calls, &places) == .ignored) handleKeys(event);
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
};

/// Draws the view of the graph. The first call puts the graph in the middle, and
/// a small graph stays whole in view.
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
    /// How it looks. The view sets `offset` and `selected`.
    options: DrawOptions,
) void {
    view.corner = area.position;
    view.size = .{ .rows = area.rows, .columns = area.columns };
    view.direction = options.direction;
    view.extent = paint.bounds(graph, places, options);
    if (!view.is_placed and area.rows > 0) view.fit();

    var own = options;
    own.offset = view.offset;
    own.selected = view.selected;
    paint.draw(area, graph, places, own);
    view.drawLink(area, places, own);
}

/// Draws a line of dots from a node to the mouse while the user makes an edge.
fn drawLink(
    /// The view.
    view: *const View,
    /// The region of the view.
    area: Region,
    /// The places of the nodes.
    places: []const Place,
    /// How the graph looks.
    options: DrawOptions,
) void {
    const drag = view.drag orelse return;
    const node = drag.node orelse return;
    if (!drag.is_link or node >= places.len) return;
    const from = view.handleOf(places[node]);
    const across = @as(i32, drag.last.column) - from[0];
    const down = @as(i32, drag.last.row) - from[1];
    const count: i32 = @intCast(std.math.clamp(@max(@abs(across), @abs(down)), 1, std.math.maxInt(u16)));
    var step: i32 = 1;
    while (step <= count) : (step += 1) {
        const column = from[0] +| @divTrunc(across *| step, count) -| view.corner.column;
        const row = from[1] +| @divTrunc(down *| step, count) -| view.corner.row;
        if (column < 0 or row < 0 or column >= area.columns or row >= area.rows) continue;
        const at: Position = .{ .column = @intCast(column), .row = @intCast(row) };
        _ = area.printAt(at, if (options.glyphs == .ascii) "." else "•", options.selected_edge_style);
    }
}

/// Gives the cell of the screen of the handle where edges leave a node.
fn handleOf(
    /// The view.
    view: *const View,
    /// The place of the node.
    place: Place,
) [2]i32 {
    const is_down = view.direction == .top_down;
    const column = place.column +| if (is_down) place.width / 2 else place.width -| 1;
    const row = place.row +| if (is_down) place.height -| 1 else place.height / 2;

    return .{
        column -| view.offset.column +| view.corner.column,
        row -| view.offset.row +| view.corner.row,
    };
}

/// Draws a small map of the whole graph with the part that shows, such as in a
/// corner over the view. The map shades the part that shows only when some of the
/// graph is outside it.
///
/// ```zig
/// view.drawMap(area.sub(.{}, .{ .rows = 8, .columns = 26 }), &places);
/// ```
pub fn drawMap(
    /// The view, after a `draw`.
    view: *const View,
    /// Where the map goes. It fills all of it.
    area: Region,
    /// The places of the nodes.
    places: []const Place,
) void {
    const extent = view.extent;
    if (extent.width == 0 or extent.height == 0) return;
    for (0..area.rows) |row| {
        for (0..area.columns) |column| {
            const part: Place = .{
                .column = extent.column +| scale(column, extent.width, area.columns),
                .row = extent.row +| scale(row, extent.height, area.rows),
                .width = std.math.lossyCast(u16, @max(extent.width / area.columns, 1)),
                .height = std.math.lossyCast(u16, @max(extent.height / area.rows, 1)),
            };
            const at: Position = .{ .column = @intCast(column), .row = @intCast(row) };
            const glyph: []const u8 = if (view.hasNode(part, places)) "■" else " ";
            _ = area.printAt(at, glyph, view.mapStyle(part, places));
        }
    }
}

/// Gives the cells of the graph before a cell of the map.
fn scale(
    /// The cell of the map.
    cell: usize,
    /// The cells of the graph.
    whole: u32,
    /// The cells of the map, not 0.
    cells: u16,
) i32 {
    return std.math.lossyCast(i32, @as(u64, cell) * whole / cells);
}

/// Tells if two rectangles share a cell.
fn overlaps(
    /// One rectangle.
    one: Place,
    /// The other one.
    two: Place,
) bool {
    const across = one.column < two.column +| two.width and two.column < one.column +| one.width;

    return across and one.row < two.row +| two.height and two.row < one.row +| one.height;
}

/// Tells if a node is in a part of the graph.
fn hasNode(
    /// The view.
    view: *const View,
    /// The part of the graph.
    part: Place,
    /// The places of the nodes.
    places: []const Place,
) bool {
    _ = view;
    for (places) |place| {
        if (overlaps(part, place)) return true;
    }

    return false;
}

/// Gives the look of a part of the map: the selected node, and the part of the
/// graph that shows.
fn mapStyle(
    /// The view.
    view: *const View,
    /// The part of the graph.
    part: Place,
    /// The places of the nodes.
    places: []const Place,
) terminal_module.Style {
    const shown: Place = .{
        .column = view.offset.column,
        .row = view.offset.row,
        .width = view.size.columns,
        .height = view.size.rows,
    };
    var style: terminal_module.Style = .{ .foreground = .{ .basic = .white } };
    const extent = view.extent;
    const fits = shown.column <= extent.column and shown.row <= extent.row and
        @as(i64, shown.column) + shown.width >= @as(i64, extent.column) + extent.width and
        @as(i64, shown.row) + shown.height >= @as(i64, extent.row) + extent.height;
    // With the whole graph in view, a shade would tell nothing.
    if (!fits and overlaps(part, shown)) style.background = .{ .basic = .bright_black };
    if (view.selected) |index| {
        if (index < places.len and overlaps(part, places[index])) style.foreground = .{ .basic = .cyan };
    }

    return style;
}

/// Moves the view so that the whole graph is in the middle. A graph that is
/// larger than the view starts at its top left. A terminal cannot make it smaller.
///
/// ```zig
/// view.fit();
/// ```
pub fn fit(
    /// The view, after a `draw`.
    view: *View,
) void {
    view.is_placed = true;
    const columns: i64 = view.size.columns;
    const rows: i64 = view.size.rows;
    const spare_columns = @max(columns - view.extent.width, 0);
    const spare_rows = @max(rows - view.extent.height, 0);
    view.offset = .{
        .column = view.extent.column -| @as(i32, @intCast(@divFloor(spare_columns, 2))),
        .row = view.extent.row -| @as(i32, @intCast(@divFloor(spare_rows, 2))),
    };
}

/// Moves the view so that a node is in its middle.
///
/// ```zig
/// view.centre(places[index]);
/// ```
pub fn centre(
    /// The view, after a `draw`.
    view: *View,
    /// The place of the node.
    place: Place,
) void {
    view.offset = .{
        .column = place.column +| place.width / 2 -| view.size.columns / 2,
        .row = place.row +| place.height / 2 -| view.size.rows / 2,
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
    /// The place of the node.
    place: Place,
) void {
    const right = place.column +| place.width -| view.size.columns;
    const bottom = place.row +| place.height -| view.size.rows;
    view.offset.column = @min(@max(view.offset.column, right), place.column);
    view.offset.row = @min(@max(view.offset.row, bottom), place.row);
}

/// Handles a key or the mouse.
///
/// - The arrows select the nearest node on that side. With Shift they pan.
/// - Tab and Shift-Tab select the next and the previous node.
/// - `c` centres the selected node, and `f` fits the whole graph.
/// - A click selects a node, and a click on the background selects none. A drag
///   moves the node, or the view.
/// - Escape selects none. With no selected node, the view ignores it.
/// - The wheel pans. With Shift it pans across.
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
    return switch (event) {
        .key => |key| view.handleKey(key, known),
        .mouse => |mouse| view.handleMouse(mouse, known),
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => .ignored,
    };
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
    if (key.is(.char('f'))) {
        view.fit();
        return .changed;
    }
    if (key.is(.escape) and view.selected != null) {
        view.selected = null;
        return .changed;
    }
    if (places.len == 0) return .ignored;
    const current = if (view.selected) |index| @min(index, places.len - 1) else null;
    if (key.is(.char('c'))) {
        view.centre(places[current orelse return .ignored]);
        return .changed;
    }
    const next = nextNode(key, current, places) orelse return .ignored;
    view.selected = next;
    view.reveal(places[next]);

    return .changed;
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

/// Gives the node at a cell of the screen, the top one first.
fn nodeAt(
    /// The view.
    view: *const View,
    /// A cell of the screen inside the view.
    position: Position,
    /// The places of the nodes.
    places: []const Place,
) ?usize {
    const column = view.offset.column +| (@as(i32, position.column) - view.corner.column);
    const row = view.offset.row +| (@as(i32, position.row) - view.corner.row);
    if (view.selected) |index| {
        if (index < places.len and places[index].contains(column, row)) return index;
    }
    var index = places.len;
    while (index > 0) {
        index -= 1;
        if (places[index].contains(column, row)) return index;
    }

    return null;
}

/// Handles the mouse. Returns what it did.
fn handleMouse(
    /// The view.
    view: *View,
    /// The event.
    mouse: Mouse,
    /// The places of the nodes.
    places: []Place,
) Action {
    const at = mouse.position;
    const inside = at.row >= view.corner.row and at.row - view.corner.row < view.size.rows and
        at.column >= view.corner.column and at.column - view.corner.column < view.size.columns;
    switch (mouse.action) {
        .press => {
            if (!inside or mouse.button != .left) return .ignored;
            const node = view.nodeAt(at, places);
            if (node != null) view.selected = node;
            var is_link = false;
            if (node) |index| {
                const handle_at = view.handleOf(places[index]);
                is_link = handle_at[0] == at.column and handle_at[1] == at.row;
            }
            view.drag = .{ .node = node, .last = at, .is_link = is_link };
        },
        .drag => if (view.drag) |drag| view.dragTo(drag, at, places) else return .ignored,
        .release => {
            const drag = view.drag orelse return .ignored;
            view.drag = null;
            // A click on the background, and not a pan, selects nothing.
            if (drag.node == null and !drag.is_moved) view.selected = null;
            if (drag.is_link) return view.link(drag.node.?, at, places);
        },
        .scroll_up, .scroll_down => {
            if (!inside) return .ignored;
            const is_up = mouse.action == .scroll_up;
            const code: input_parser.Code = if (mouse.mods.shift)
                (if (is_up) .left else .right)
            else
                (if (is_up) .up else .down);
            _ = view.pan(code);
        },
        .move => return .ignored,
    }

    return .changed;
}

/// Ends a new edge at the node under the mouse. Returns what it did.
fn link(
    /// The view.
    view: *View,
    /// The node where the edge starts.
    from: usize,
    /// Where the button went up.
    at: Position,
    /// The places of the nodes.
    places: []const Place,
) Action {
    if (at.column < view.corner.column or at.row < view.corner.row) return .changed;
    const to = view.nodeAt(at, places) orelse return .changed;
    if (to == from) return .changed;
    view.connection = .{ @intCast(from), @intCast(to) };

    return .connected;
}

/// Moves the node or the view by the move of the mouse.
fn dragTo(
    /// The view.
    view: *View,
    /// The move so far.
    drag: Drag,
    /// Where the mouse is now.
    at: Position,
    /// The places of the nodes.
    places: []Place,
) void {
    const columns = @as(i32, at.column) - drag.last.column;
    const rows = @as(i32, at.row) - drag.last.row;
    view.drag = .{ .node = drag.node, .last = at, .is_link = drag.is_link, .is_moved = true };
    if (drag.is_link) return;
    const node = drag.node orelse {
        // The graph follows the mouse, so the view goes the other way.
        view.offset.column -|= columns;
        view.offset.row -|= rows;
        return;
    };
    if (node >= places.len) return;
    places[node].column +|= columns;
    places[node].row +|= rows;
}
