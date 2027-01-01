//! Draws a graph with places into a region: the lines first, the boxes over them,
//! and then the heads and the labels of the edges.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const glyph_module = @import("../../screen/glyph.zig");
const safe = @import("../text/safe.zig");
const graph_module = @import("graph.zig");
const route_module = @import("route.zig");
const Direction = @import("layout.zig").Direction;

const Style = terminal_module.Style;
const Graph = graph_module.Graph;
const Node = graph_module.Node;
const Edge = graph_module.Edge;
const Shape = graph_module.Shape;
const Place = graph_module.Place;
const Extent = graph_module.Extent;
const Route = route_module.Route;

/// The settings of `draw`.
///
/// ```zig
/// const options: stdx.Io.Terminal.graph.DrawOptions = .{ .selected = 2, .glyphs = .ascii };
/// ```
pub const DrawOptions = struct {
    /// The cell of the graph at the top left of the region, to pan.
    offset: Offset = .{},
    /// Which way the edges point. Use the direction of the layout.
    direction: Direction = .top_down,
    /// The characters of the lines and the boxes.
    glyphs: Glyphs = .unicode,
    /// The index of a node to mark, with its edges. It gets a heavy outline, which
    /// shows also with no colour.
    selected: ?usize = null,
    /// How the outline of the selected node looks.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .cyan } },
    /// How the edges of the selected node look.
    selected_edge_style: Style = .{ .bold = true, .foreground = .{ .basic = .cyan } },

    /// A cell of the graph.
    ///
    /// ```zig
    /// const right: stdx.Io.Terminal.graph.DrawOptions = .{ .offset = .{ .column = 20 } };
    /// ```
    pub const Offset = struct {
        /// The column.
        column: i32 = 0,
        /// The row.
        row: i32 = 0,
    };

    /// The characters of a drawing.
    ///
    /// ```zig
    /// const plain: stdx.Io.Terminal.graph.DrawOptions = .{ .glyphs = .ascii };
    /// ```
    pub const Glyphs = enum {
        /// Box drawing characters.
        unicode,
        /// ASCII only.
        ascii,
    };
};

/// A cell of the graph.
const Cell = struct {
    /// The column.
    column: i32,
    /// The row.
    row: i32,
};

/// The sides of a cell that a line touches.
const Sides = packed struct(u4) {
    /// Up.
    up: bool = false,
    /// Right.
    right: bool = false,
    /// Down.
    down: bool = false,
    /// Left.
    left: bool = false,

    /// Gives the side of `from` that points to `to`, which is in one line with it.
    fn towards(
        /// The cell.
        from: Cell,
        /// Another cell.
        to: Cell,
    ) Sides {
        return .{
            .up = to.row < from.row,
            .right = to.column > from.column,
            .down = to.row > from.row,
            .left = to.column < from.column,
        };
    }
};

/// The line characters, by the bits of `Sides`.
const joins = [16][]const u8{
    " ",
    "╵",
    "╶",
    "╰",
    "╷",
    "│",
    "╭",
    "├",
    "╴",
    "╯",
    "─",
    "┴",
    "╮",
    "┤",
    "┬",
    "┼",
};

/// The characters of one outline.
const Border = struct {
    /// Top left, top right, bottom left and bottom right.
    corners: [4][]const u8,
    /// The top and the bottom.
    across: []const u8,
    /// The sides.
    side: []const u8,
    /// Where a line leaves the bottom.
    down: []const u8,
    /// Where a line leaves the right side.
    right: []const u8,
};

/// Gives the characters of an outline.
fn borderOf(
    /// The shape of the node.
    shape: Shape,
    /// The characters of the drawing.
    glyphs: DrawOptions.Glyphs,
    /// `true` for the selected node.
    is_selected: bool,
) Border {
    if (glyphs == .ascii) return asciiBorder(shape, is_selected);
    if (is_selected) {
        const corners: [4][]const u8 = if (shape == .diamond) .{ "╱", "╲", "╲", "╱" } else .{ "┏", "┓", "┗", "┛" };
        return .{ .corners = corners, .across = "━", .side = "┃", .down = "┳", .right = "┣" };
    }

    return switch (shape) {
        .box => .{ .corners = .{ "┌", "┐", "└", "┘" }, .across = "─", .side = "│", .down = "┬", .right = "├" },
        .rounded => .{ .corners = .{ "╭", "╮", "╰", "╯" }, .across = "─", .side = "│", .down = "┬", .right = "├" },
        .diamond => .{ .corners = .{ "╱", "╲", "╲", "╱" }, .across = "─", .side = "│", .down = "┬", .right = "├" },
        .double => .{ .corners = .{ "╔", "╗", "╚", "╝" }, .across = "═", .side = "║", .down = "╤", .right = "╟" },
    };
}

/// Gives the characters of an outline in ASCII.
fn asciiBorder(
    /// The shape of the node.
    shape: Shape,
    /// `true` for the selected node.
    is_selected: bool,
) Border {
    var border: Border = switch (shape) {
        .box => .{ .corners = @splat("+"), .across = "-", .side = "|", .down = "+", .right = "+" },
        .rounded => .{ .corners = .{ ".", ".", "'", "'" }, .across = "-", .side = "|", .down = "+", .right = "+" },
        .diamond => .{ .corners = .{ "/", "\\", "\\", "/" }, .across = "-", .side = "|", .down = "+", .right = "+" },
        .double => .{ .corners = @splat("#"), .across = "=", .side = "|", .down = "+", .right = "+" },
    };
    if (!is_selected) return border;
    border = .{ .corners = @splat("#"), .across = "=", .side = "#", .down = "+", .right = "+" };

    return border;
}

/// Writes cells of the graph into a region, and leaves out those outside it.
const Pen = struct {
    /// The region.
    area: Region,
    /// The settings.
    options: DrawOptions,

    /// Gives the cell of the region, or `null` outside it.
    fn locate(
        /// The pen.
        pen: Pen,
        /// A cell of the graph.
        cell: Cell,
    ) ?terminal_module.Position {
        const column = @as(i64, cell.column) - pen.options.offset.column;
        const row = @as(i64, cell.row) - pen.options.offset.row;
        if (column < 0 or row < 0 or column >= pen.area.columns or row >= pen.area.rows) return null;

        return .{ .column = @intCast(column), .row = @intCast(row) };
    }

    /// Writes one character, which takes `width` cells.
    fn put(
        /// The pen.
        pen: Pen,
        /// A cell of the graph.
        cell: Cell,
        /// One character.
        bytes: []const u8,
        /// Its number of cells.
        width: u2,
        /// How it looks.
        style: Style,
    ) void {
        const at = pen.locate(cell) orelse return;
        if (@as(u32, at.column) + width > pen.area.columns) return;
        _ = pen.area.printAt(at, bytes, style);
    }

    /// Writes safe text from a cell to the right.
    fn text(
        /// The pen.
        pen: Pen,
        /// The first cell.
        start: Cell,
        /// Safe UTF-8.
        bytes: []const u8,
        /// How it looks.
        style: Style,
    ) void {
        var column = start.column;
        var index: usize = 0;
        // Each turn reads at least one byte.
        while (index < bytes.len) {
            const glyph = glyph_module.next(bytes[index..]);
            index += glyph.len;
            if (glyph.width == 0) continue;
            pen.put(.{ .column = column, .row = start.row }, glyph.bytes, glyph.width, style);
            column += glyph.width;
        }
    }

    /// Gives the sides of the line character in a cell.
    fn sidesAt(
        /// The pen.
        pen: Pen,
        /// A cell of the region.
        at: terminal_module.Position,
    ) Sides {
        const screen = pen.area.screen;
        const row = @as(usize, pen.area.position.row) + at.row;
        const column = @as(usize, pen.area.position.column) + at.column;
        if (row >= screen.size.rows or column >= screen.size.columns) return .{};
        const bytes = screen.cells[row * screen.size.columns + column].bytes();
        const named = [_]struct { []const u8, u4 }{
            .{ "-", 10 }, .{ "|", 5 }, .{ "+", 15 },
            // A straight line has two sides, and `joins` gives it first for one side.
            .{ "─", 10 },
            .{ "│", 5 },
            .{ "╌", 10 },
            .{ "╎", 5 },
        };
        for (named) |pair| {
            if (std.mem.eql(u8, bytes, pair[0])) return @bitCast(pair[1]);
        }
        for (joins, 0..) |glyph, bits| {
            if (bits > 0 and std.mem.eql(u8, bytes, glyph)) return @bitCast(@as(u4, @intCast(bits)));
        }

        return .{};
    }

    /// Adds sides to the line character of a cell, which joins the lines that meet.
    fn join(
        /// The pen.
        pen: Pen,
        /// A cell of the graph.
        cell: Cell,
        /// The sides of the new line.
        sides: Sides,
        /// The edge of the line.
        edge: Edge,
        /// How the line looks.
        style: Style,
    ) void {
        const at = pen.locate(cell) orelse return;
        const bits: u4 = @as(u4, @bitCast(sides)) | @as(u4, @bitCast(pen.sidesAt(at)));
        const is_dashed = edge.line == .dashed;
        const glyph = switch (bits) {
            5 => if (pen.options.glyphs == .ascii) "|" else if (is_dashed) "╎" else "│",
            10 => if (pen.options.glyphs == .ascii) "-" else if (is_dashed) "╌" else "─",
            // One side keeps its half line, so that the next line reads it back.
            1, 4 => if (pen.options.glyphs == .ascii) "|" else joins[bits],
            2, 8 => if (pen.options.glyphs == .ascii) "-" else joins[bits],
            else => if (pen.options.glyphs == .ascii) "+" else joins[bits],
        };
        _ = pen.area.printAt(at, glyph, style);
    }

    /// Draws a straight part of a line, with both ends.
    fn segment(
        /// The pen.
        pen: Pen,
        /// One end.
        from: Cell,
        /// The other end, in the same row or column.
        to: Cell,
        /// The edge of the line.
        edge: Edge,
        /// How the line looks.
        style: Style,
    ) void {
        const is_across = from.row == to.row;
        const offset = if (is_across) pen.options.offset.column else pen.options.offset.row;
        const size: i32 = if (is_across) pen.area.columns else pen.area.rows;
        const one = if (is_across) from.column else from.row;
        const two = if (is_across) to.column else to.row;
        // Only the part in the region, so a long line costs no more than a short one.
        var at = @max(@min(one, two), offset);
        const last = @min(@max(one, two), offset +| (size - 1));
        while (at <= last) : (at += 1) {
            const cell: Cell = if (is_across) .{ .column = at, .row = from.row } else .{ .column = from.column, .row = at };
            var sides: u4 = @bitCast(Sides.towards(cell, from));
            sides |= @as(u4, @bitCast(Sides.towards(cell, to)));
            pen.join(cell, @bitCast(sides), edge, style);
        }
    }
};

/// Gives the cell of a corner of a route.
fn cellOf(
    /// The corner.
    point: route_module.Point,
    /// The direction of the flow.
    direction: Direction,
) Cell {
    return switch (direction) {
        .top_down => .{ .column = point.u, .row = point.v },
        .left_right => .{ .column = point.v, .row = point.u },
    };
}

/// Gives the cell where a line leaves the outline of its start node.
fn sourceCell(
    /// The line.
    route: Route,
    /// The direction of the flow.
    direction: Direction,
) Cell {
    var point = route.points[0];
    point.v -= 1;

    return cellOf(point, direction);
}

/// Gives the lines of all edges. An edge with a wrong index gets an empty line.
fn routeAll(
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []const Place,
    /// The direction of the flow.
    direction: Direction,
    /// Gets the lines.
    routes: *[graph_module.edges_max]Route,
) []const Route {
    const count = @min(graph.edges.len, routes.len);
    const known = @min(graph.nodes.len, places.len);
    for (graph.edges[0..count], routes[0..count]) |edge, *route| {
        route.len = 0;
        if (edge.from >= known or edge.to >= known) continue;
        route.* = route_module.find(places[0..known], edge.from, edge.to, direction);
    }

    return routes[0..count];
}

/// A label of an edge, cut, and its first cell.
const Label = struct {
    /// Its first cell.
    cell: Cell,
    /// The number of its cells.
    width: u16,
};

/// Gives the place of the label of an edge: beside the end of a line down, and in
/// the end of a line to the right.
fn labelOf(
    /// The edge.
    edge: Edge,
    /// Its line, which is not empty.
    route: Route,
    /// The direction of the flow.
    direction: Direction,
    /// Gets the text, with a space on each side in a line to the right.
    buffer: *[safe.line_len_max]u8,
) struct { Label, []const u8 } {
    const first = edge.label[0 .. std.mem.findScalar(u8, edge.label, '\n') orelse edge.label.len];
    const short = safe.truncate(buffer, first, graph_module.label_width_max, .{});
    const width: u16 = @intCast(safe.safeWidth(short));
    const head = cellOf(route.points[route.len - 1], direction);
    const cell: Cell = switch (direction) {
        .top_down => .{ .column = head.column + 2, .row = head.row - 1 },
        .left_right => .{ .column = head.column - width - 2, .row = head.row },
    };

    return .{ .{ .cell = cell, .width = width }, short };
}

/// Draws the lines of the edges that are marked, or of the others.
fn drawLines(
    /// The pen.
    pen: Pen,
    /// The nodes and edges.
    graph: Graph,
    /// The lines of the edges.
    routes: []const Route,
    /// `true` for the edges of the selected node.
    marked: bool,
) void {
    const direction = pen.options.direction;
    for (routes, graph.edges[0..routes.len]) |route, edge| {
        if (route.len == 0 or isMarked(edge, pen.options) != marked) continue;
        const style = if (marked) pen.options.selected_edge_style else edge.style;
        const start = cellOf(route.points[0], direction);
        // The first cell also joins the node that it leaves.
        pen.join(start, Sides.towards(start, sourceCell(route, direction)), edge, style);
        for (route.points[1..route.len], route.points[0 .. route.len - 1]) |to, from| {
            if (std.meta.eql(from, to)) continue;
            pen.segment(cellOf(from, direction), cellOf(to, direction), edge, style);
        }
    }
}

/// Tells if an edge is one of the selected node.
fn isMarked(
    /// The edge.
    edge: Edge,
    /// The settings.
    options: DrawOptions,
) bool {
    const selected = options.selected orelse return false;

    return edge.from == selected or edge.to == selected;
}

/// Draws one box with its label over anything below it.
fn drawNode(
    /// The pen.
    pen: Pen,
    /// The node.
    node: Node,
    /// Its place.
    place: Place,
    /// `true` for the selected node.
    is_selected: bool,
) void {
    const border = borderOf(node.shape, pen.options.glyphs, is_selected);
    const style = if (is_selected) pen.options.selected_style else node.style;
    const offset = pen.options.offset;
    const right = place.column +| place.width -| 1;
    const bottom = place.row +| place.height -| 1;
    var row = @max(place.row, offset.row);
    while (row <= @min(bottom, offset.row +| pen.area.rows)) : (row += 1) {
        const is_top = row == place.row;
        const is_edge = is_top or row == bottom;
        var column = @max(place.column, offset.column);
        while (column <= @min(right, offset.column +| pen.area.columns)) : (column += 1) {
            const cell: Cell = .{ .column = column, .row = row };
            const is_left = column == place.column;
            const is_side = is_left or column == right;
            const corner = @as(usize, @intFromBool(!is_top)) * 2 + @intFromBool(!is_left);
            if (is_edge) {
                pen.put(cell, if (is_side) border.corners[corner] else border.across, 1, style);
            } else pen.put(cell, if (is_side) border.side else " ", 1, if (is_side) style else .{});
        }
    }
    drawLabel(pen, node, place);
}

/// Writes the lines of the label of a node in its middle.
fn drawLabel(
    /// The pen.
    pen: Pen,
    /// The node.
    node: Node,
    /// Its place.
    place: Place,
) void {
    const room = place.width -| 4;
    var count: u16 = 1;
    for (node.label) |byte| count +|= @intFromBool(byte == '\n');
    count = @min(count, graph_module.label_lines_max, place.height -| 2);
    var row = place.row +| @divFloor(place.height -| count, 2);
    var lines = std.mem.splitScalar(u8, node.label, '\n');
    var style = node.label_style;
    if (pen.options.selected != null and node.label_style.bold) style.bold = true;
    for (0..count) |_| {
        const line = lines.next() orelse break;
        var buffer: [safe.line_len_max]u8 = undefined;
        const short = safe.truncate(&buffer, line, @min(room, graph_module.label_width_max), .{});
        const width: u16 = @intCast(safe.safeWidth(short));
        pen.text(.{ .column = place.column +| (place.width -| width) / 2, .row = row }, short, style);
        row +|= 1;
    }
}

/// Draws where the lines leave their nodes, their heads and their labels.
fn drawEnds(
    /// The pen.
    pen: Pen,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []const Place,
    /// The lines of the edges.
    routes: []const Route,
) void {
    const options = pen.options;
    const is_down = options.direction == .top_down;
    const unicode_head: []const u8 = if (is_down) "▼" else "▶";
    const ascii_head: []const u8 = if (is_down) "v" else ">";
    for (routes, graph.edges[0..routes.len]) |route, edge| {
        if (route.len == 0) continue;
        const marked = isMarked(edge, options);
        const style = if (marked) options.selected_edge_style else edge.style;
        const from = sourceCell(route, options.direction);
        if (places[edge.from].contains(from.column, from.row)) {
            const is_selected = options.selected == @as(usize, edge.from);
            const border = borderOf(graph.nodes[edge.from].shape, options.glyphs, is_selected);
            const node_style = if (is_selected) options.selected_style else graph.nodes[edge.from].style;
            pen.put(from, if (is_down) border.down else border.right, 1, node_style);
        }
        const head = cellOf(route.points[route.len - 1], options.direction);
        pen.put(head, if (options.glyphs == .ascii) ascii_head else unicode_head, 1, style);
    }
    for (routes, graph.edges[0..routes.len]) |route, edge| {
        if (route.len == 0 or edge.label.len == 0) continue;
        var buffer: [safe.line_len_max]u8 = undefined;
        const label, const text = labelOf(edge, route, options.direction, &buffer);
        const style = if (isMarked(edge, options)) options.selected_edge_style else edge.style;
        if (!is_down) {
            pen.put(label.cell, " ", 1, style);
            pen.put(.{ .column = label.cell.column + label.width + 1, .row = label.cell.row }, " ", 1, style);
        }
        const inset: i32 = if (is_down) 0 else 1;
        pen.text(.{ .column = label.cell.column + inset, .row = label.cell.row }, text, style);
    }
}

/// Draws a graph into a region, and empties the rest of the region. Boxes and
/// lines outside the region are cut. It does not allocate.
///
/// ```zig
/// graph.draw(screen.area(), calls, places, .{ .selected = 0 });
/// ```
///
/// A node with no place, and an edge to it, do not show.
pub fn draw(
    /// Where it goes.
    area: Region,
    /// The nodes and edges.
    graph: Graph,
    /// The place of each node, from `layout` or from the program.
    places: []const Place,
    /// The part that shows, and how it looks.
    options: DrawOptions,
) void {
    area.clear();
    if (area.rows == 0 or area.columns == 0) return;
    const pen: Pen = .{ .area = area, .options = options };
    var buffer: [graph_module.edges_max]Route = undefined;
    const routes = routeAll(graph, places, options.direction, &buffer);
    drawLines(pen, graph, routes, false);
    drawLines(pen, graph, routes, true);

    const count = @min(graph.nodes.len, places.len);
    for (graph.nodes[0..count], places[0..count], 0..) |node, place, index| {
        if (options.selected != index) drawNode(pen, node, place, false);
    }
    // The selected node is on top of the others.
    if (options.selected) |index| {
        if (index < count) drawNode(pen, graph.nodes[index], places[index], true);
    }
    drawEnds(pen, graph, places, routes);
}

/// The smallest and the largest cells of a drawing.
const Range = struct {
    /// The smallest column and row.
    least: Cell = .{ .column = route_module.limit, .row = route_module.limit },
    /// The column and the row after the largest ones.
    end: Cell = .{ .column = -route_module.limit, .row = -route_module.limit },

    /// Takes a run of cells in one row.
    fn add(
        /// The range.
        range: *Range,
        /// The first cell.
        cell: Cell,
        /// The number of cells.
        width: i32,
    ) void {
        range.least.column = @min(range.least.column, cell.column);
        range.least.row = @min(range.least.row, cell.row);
        range.end.column = @max(range.end.column, cell.column +| width);
        range.end.row = @max(range.end.row, cell.row +| 1);
    }
};

/// Finds the rectangle around the nodes, the lines and the labels, such as for
/// the size of a screen or the limits of panning.
///
/// ```zig
/// const all = graph.bounds(calls, places, .{});
/// ```
///
/// Returns the rectangle, which is empty with no nodes. Lines can leave the
/// nodes on the left or above, so its `column` and `row` can be negative.
pub fn bounds(
    /// The nodes and edges.
    graph: Graph,
    /// The place of each node.
    places: []const Place,
    /// The settings of the drawing. Only `direction` has an effect.
    options: DrawOptions,
) Extent {
    const count = @min(graph.nodes.len, places.len);
    if (count == 0) return .{};
    var range: Range = .{};
    for (places[0..count]) |place| {
        range.add(.{ .column = place.column, .row = place.row }, place.width);
        range.add(.{ .column = place.column, .row = place.row +| place.height -| 1 }, place.width);
    }
    var buffer: [graph_module.edges_max]Route = undefined;
    const routes = routeAll(graph, places, options.direction, &buffer);
    for (routes, graph.edges[0..routes.len]) |route, edge| {
        for (route.points[0..route.len]) |point| range.add(cellOf(point, options.direction), 1);
        if (route.len == 0 or edge.label.len == 0) continue;
        var text: [safe.line_len_max]u8 = undefined;
        const label, _ = labelOf(edge, route, options.direction, &text);
        range.add(label.cell, label.width);
    }

    return .{
        .column = range.least.column,
        .row = range.least.row,
        .width = @intCast(@max(range.end.column -| range.least.column, 0)),
        .height = @intCast(@max(range.end.row -| range.least.row, 0)),
    };
}
