//! Draws a graph with places into a region: the lines first, the boxes over them,
//! and then the heads and the labels of the edges.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const glyph_module = @import("../../screen/glyph.zig");
const safe = @import("../text/safe.zig");
const graph_module = @import("graph.zig");
const route_module = @import("route.zig");
const Zoom = @import("zoom.zig").Zoom;
const Direction = @import("layout.zig").Direction;

// docs:context const calls: @import("graph.zig").Graph = .{ .nodes = &.{ .{ .label = "main" }, .{ .label = "parse" } }, .edges = &.{.{ .from = 0, .to = 1 }} };
// docs:context const graph = @import("graph.zig");
// docs:context var options: @import("paint.zig").DrawOptions = .{};
// docs:context var count: usize = 0;
// docs:context var view: @import("View.zig") = undefined;
// docs:context var index: usize = 0;
// docs:context var area: @import("../../screen/Region.zig") = undefined;
// docs:context var screen: @import("../../screen/Screen.zig") = undefined;
// docs:context var places: []@import("graph.zig").Place = undefined;
// docs:context var selected: ?usize = null;
// docs:context const draw = @import("../draw.zig");
// docs:context const latency = [_]u64{ 3, 5, 4 };

const Style = terminal_module.Style;
const Graph = graph_module.Graph;
const Node = graph_module.Node;
const Edge = graph_module.Edge;
const Shape = graph_module.Shape;
const Place = graph_module.Place;
const Extent = graph_module.Extent;
const Route = route_module.Route;

/// The most dots of one straight line.
const slant_dots_max = 4096;
/// The most cells of one part of a line that moving dots use.
const flow_cells_max = 1024;
/// The cells from one moving dot to the next.
const flow_gap = 5;
/// The most groups that show.
const groups_max = 64;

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
    /// Shows a dot where each edge leaves and enters a node.
    handles: bool = true,
    /// Shows a grid of dots behind the graph, which moves with it.
    grid: bool = false,
    /// How the grid looks.
    grid_style: Style = .{ .foreground = .{ .basic = .bright_black } },
    /// A count that moves the dots of animated edges.
    tick: u64 = 0,
    /// The level. At a level other than `full`, `offset` counts zoomed cells.
    zoom: Zoom = .full,
    /// More nodes that show as selected, such as a group that the user moves.
    chosen: Chosen = .empty,
    /// The index of an edge to mark.
    selected_edge: ?usize = null,

    /// A set of node indices.
    ///
    /// ```zig
    /// var chosen: stdx.Io.Terminal.graph.DrawOptions.Chosen = .empty;
    /// chosen.set(2);
    /// ```
    pub const Chosen = std.bit_set.Static(graph_module.nodes_max);

    /// Tells if a node shows as selected.
    ///
    /// ```zig
    /// if (options.isSelected(index)) count += 1;
    /// ```
    ///
    /// Returns `true` for `selected` and for a node of `chosen`.
    pub fn isSelected(
        /// The settings.
        options: DrawOptions,
        /// The index of a node.
        index: usize,
    ) bool {
        if (options.selected == index) return true;

        return index < graph_module.nodes_max and options.chosen.isSet(index);
    }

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

/// Gives the characters of an outline. A node with round corners keeps them when
/// it is selected, so its marks show the selection with no colour.
fn borderOf(
    /// The shape of the node.
    shape: Shape,
    /// The characters of the drawing.
    glyphs: DrawOptions.Glyphs,
    /// `true` for the selected node.
    is_selected: bool,
) Border {
    if (glyphs == .ascii) return asciiBorder(shape, is_selected);
    if (is_selected and !isRound(shape)) {
        return .{ .corners = .{ "┏", "┓", "┗", "┛" }, .across = "━", .side = "┃", .down = "┳", .right = "┣" };
    }

    return switch (shape) {
        .box => .{ .corners = .{ "┌", "┐", "└", "┘" }, .across = "─", .side = "│", .down = "┬", .right = "├" },
        .rounded => .{ .corners = .{ "╭", "╮", "╰", "╯" }, .across = "─", .side = "│", .down = "┬", .right = "├" },
        .diamond => .{ .corners = .{ "╭", "╮", "╰", "╯" }, .across = "─", .side = "│", .down = "┬", .right = "├" },
        .double => .{ .corners = .{ "╔", "╗", "╚", "╝" }, .across = "═", .side = "║", .down = "╤", .right = "╟" },
    };
}

/// Tells if a shape has round corners.
fn isRound(
    /// The shape of the node.
    shape: Shape,
) bool {
    return shape == .rounded or shape == .diamond;
}

/// Writes the marks in the sides of a diamond, and of a selected node with round
/// corners.
fn drawMarks(
    /// The pen.
    pen: Pen,
    /// The shape of the node.
    shape: Shape,
    /// Its place.
    place: Place,
    /// `true` for the selected node.
    is_selected: bool,
    /// How the outline looks.
    style: Style,
) void {
    const is_ascii = pen.options.glyphs == .ascii;
    const row = place.row +| place.height / 2;
    const left = place.column;
    const right = place.column +| place.width -| 1;
    if (shape == .diamond) {
        pen.put(.{ .column = left, .row = row }, if (is_ascii) "<" else "◇", 1, style);
        pen.put(.{ .column = right, .row = row }, if (is_ascii) ">" else "◇", 1, style);
    }
    if (!is_selected or !isRound(shape) or is_ascii) return;
    pen.put(.{ .column = left +| 1, .row = row }, "▸", 1, style);
    pen.put(.{ .column = right -| 1, .row = row }, "◂", 1, style);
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
            .{ "┈", 10 },
            .{ "┊", 5 },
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
        const is_across = bits == 10;
        const plain: []const u8 = if (is_across) "-" else "|";
        const glyph = switch (bits) {
            5, 10 => if (pen.options.glyphs == .ascii) plain else straight(edge.line, is_across),
            // One side keeps its half line, so that the next line reads it back.
            1, 4 => if (pen.options.glyphs == .ascii) "|" else joins[bits],
            2, 8 => if (pen.options.glyphs == .ascii) "-" else joins[bits],
            else => if (pen.options.glyphs == .ascii) "+" else joins[bits],
        };
        _ = pen.area.printAt(at, glyph, style);
    }

    /// Draws a straight line of Braille dots between the middles of two cells.
    fn slant(
        /// The pen.
        pen: Pen,
        /// The first cell.
        from: Cell,
        /// The last cell.
        to: Cell,
        /// How the line looks.
        style: Style,
    ) void {
        const across = (@as(i64, to.column) - from.column) * 2;
        const down = (@as(i64, to.row) - from.row) * 4;
        const count: i64 = @intCast(@min(@max(@abs(across), @abs(down), 1), slant_dots_max));
        var step: i64 = 0;
        while (step <= count) : (step += 1) {
            const x = @as(i64, from.column) * 2 + 1 + @divFloor(across * step, count);
            const y = @as(i64, from.row) * 4 + 1 + @divFloor(down * step, count);
            pen.dot(x, y, style);
        }
    }

    /// Adds one Braille dot to the dots that its cell has.
    fn dot(
        /// The pen.
        pen: Pen,
        /// Dots from the left of the graph.
        x: i64,
        /// Dots from the top of the graph.
        y: i64,
        /// How the cell looks.
        style: Style,
    ) void {
        const cell: Cell = .{
            .column = std.math.lossyCast(i32, @divFloor(x, 2)),
            .row = std.math.lossyCast(i32, @divFloor(y, 4)),
        };
        const at = pen.locate(cell) orelse return;
        const bits = [4][2]u8{ .{ 0x01, 0x08 }, .{ 0x02, 0x10 }, .{ 0x04, 0x20 }, .{ 0x40, 0x80 } };
        var mask = bits[@intCast(@mod(y, 4))][@intCast(@mod(x, 2))];
        const bytes = pen.bytesAt(at);
        if (bytes.len == 3 and bytes[0] == 0xe2 and bytes[1] & 0xfc == 0xa0) {
            mask |= ((bytes[1] & 0x03) << 6) | (bytes[2] & 0x3f);
        }
        const braille = [3]u8{ 0xe2, 0xa0 | (mask >> 6), 0x80 | (mask & 0x3f) };
        const glyph: []const u8 = if (pen.options.glyphs == .ascii) "." else &braille;
        _ = pen.area.printAt(at, glyph, style);
    }

    /// Gives the character in a cell of the region.
    fn bytesAt(
        /// The pen.
        pen: Pen,
        /// A cell of the region.
        at: terminal_module.Position,
    ) []const u8 {
        const screen = pen.area.screen;
        const row = @as(usize, pen.area.position.row) + at.row;
        const column = @as(usize, pen.area.position.column) + at.column;
        if (row >= screen.size.rows or column >= screen.size.columns) return "";

        return screen.cells[row * screen.size.columns + column].bytes();
    }

    /// Gives the character of a cell a new colour, and keeps the character.
    fn recolour(
        /// The pen.
        pen: Pen,
        /// A cell of the graph.
        cell: Cell,
        /// The new look.
        style: Style,
    ) void {
        const at = pen.locate(cell) orelse return;
        var buffer: [16]u8 = undefined;
        const bytes = pen.bytesAt(at);
        const copy = buffer[0..@min(bytes.len, buffer.len)];
        @memcpy(copy, bytes[0..copy.len]);
        _ = pen.area.printAt(at, copy, style);
    }

    /// Writes a dot in a cell of a line, in the colour that the cell has.
    fn bead(
        /// The pen.
        pen: Pen,
        /// A cell of the graph.
        cell: Cell,
    ) void {
        const at = pen.locate(cell) orelse return;
        const screen = pen.area.screen;
        const row = @as(usize, pen.area.position.row) + at.row;
        const column = @as(usize, pen.area.position.column) + at.column;
        if (row >= screen.size.rows or column >= screen.size.columns) return;
        const target = &screen.cells[row * screen.size.columns + column];
        const old = target.*;
        _ = pen.area.printAt(at, if (pen.options.glyphs == .ascii) "*" else "•", .{});
        target.foreground = old.foreground;
        target.background = old.background;
        target.attributes = old.attributes;
    }

    /// Draws the dots that move along an animated line.
    fn flow(
        /// The pen.
        pen: Pen,
        /// The line.
        route: Route,
    ) void {
        // The cells of the line so far.
        var walked: u64 = 0;
        const shift = flow_gap - pen.options.tick % flow_gap;
        for (route.points[1..route.len], route.points[0 .. route.len - 1]) |to, from| {
            const one = cellOf(from, pen.options.direction);
            const two = cellOf(to, pen.options.direction);
            const len: usize = @min(@abs(two.column -| one.column) + @abs(two.row -| one.row), flow_cells_max);
            for (0..len) |step| {
                if ((walked + step + shift) % flow_gap != 0) continue;
                const move: i32 = @intCast(step);
                const cell: Cell = .{
                    .column = one.column +| std.math.sign(two.column -| one.column) * move,
                    .row = one.row +| std.math.sign(two.row -| one.row) * move,
                };
                pen.bead(cell);
            }
            walked += len;
        }
    }

    /// Marks the outline of a node where a line meets it: with a dot, or with the
    /// join of the outline.
    fn handle(
        /// The pen.
        pen: Pen,
        /// The nodes and edges.
        graph: Graph,
        /// The places of the nodes.
        places: []const Place,
        /// The node.
        index: usize,
        /// The cell of its outline.
        cell: Cell,
        /// How the line looks.
        style: Style,
    ) void {
        const place = places[index];
        if (!place.contains(cell.column, cell.row)) return;
        const node = graph.nodes[index];
        // The title keeps its cells.
        const title: u16 = @intCast(@min(safe.safeWidth(node.title), place.width));
        const is_title = title > 0 and cell.row == place.row and cell.column <= place.column +| title +| 2;
        if (is_title) return;
        // A node that is one or two lines high is a solid bar with no outline.
        if (place.height < 3) return;
        const is_selected = pen.options.isSelected(index);
        var look = if (is_selected) pen.options.selected_style else node.style;
        if (!pen.options.handles) {
            const border = borderOf(node.shape, pen.options.glyphs, is_selected);
            if (cell.row == place.row +| place.height -| 1) return pen.put(cell, border.down, 1, look);
            if (cell.column == place.column +| place.width -| 1) pen.put(cell, border.right, 1, look);
            return;
        }
        look.foreground = style.foreground;
        pen.put(cell, if (pen.options.glyphs == .ascii) "o" else "●", 1, look);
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

/// Gives the character of a straight part of a line.
fn straight(
    /// The kind of line.
    line: graph_module.Line,
    /// `true` for a line from side to side.
    is_across: bool,
) []const u8 {
    return switch (line) {
        .solid => if (is_across) "─" else "│",
        .dashed => if (is_across) "╌" else "╎",
        .dotted => if (is_across) "┈" else "┊",
    };
}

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
    const first = cellOf(route.points[0], direction);
    const next = for (route.points[1..route.len]) |point| {
        const cell = cellOf(point, direction);
        if (!std.meta.eql(cell, first)) break cell;
    } else first;

    return .{
        .column = first.column -| std.math.sign(next.column -| first.column),
        .row = first.row -| std.math.sign(next.row -| first.row),
    };
}

/// Gives the side that the head of a line points to: the way of its last part.
fn headingOf(
    /// The line, which is not empty.
    route: Route,
    /// The direction of the flow.
    direction: Direction,
) Sides {
    const head = cellOf(route.points[route.len - 1], direction);
    var index = route.len - 1;
    while (index > 0) {
        index -= 1;
        const cell = cellOf(route.points[index], direction);
        if (!std.meta.eql(cell, head)) return .towards(cell, head);
    }

    return if (direction == .top_down) .{ .down = true } else .{ .right = true };
}

/// Gives the character of a head.
fn headGlyph(
    /// The side that it points to.
    heading: Sides,
    /// The characters of the drawing.
    glyphs: DrawOptions.Glyphs,
) []const u8 {
    const is_ascii = glyphs == .ascii;
    if (heading.up) return if (is_ascii) "^" else "▲";
    if (heading.down) return if (is_ascii) "v" else "▼";
    if (heading.left) return if (is_ascii) "<" else "◀";

    return if (is_ascii) ">" else "▶";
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
    const heading = headingOf(route, direction);
    var cell: Cell = .{ .column = head.column +| 2, .row = head.row -| 1 };
    if (heading.up) cell.row = head.row +| 1;
    if (heading.right) cell = .{ .column = head.column -| width -| 2, .row = head.row };
    // An edge that goes back has its text in the middle of its lane.
    if (route.len == 4 and (heading.left or heading.up)) {
        const one = cellOf(route.points[1], direction);
        const two = cellOf(route.points[2], direction);
        const middle: Cell = .{
            .column = @divFloor(one.column +| two.column, 2),
            .row = @divFloor(one.row +| two.row, 2),
        };
        cell = .{ .column = middle.column +| 2, .row = middle.row };
        if (one.row == two.row) cell.column = middle.column -| width / 2;
    }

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
    for (routes, graph.edges[0..routes.len], 0..) |route, edge, index| {
        if (route.len == 0 or isMarked(edge, index, pen.options) != marked) continue;
        const style = if (marked) pen.options.selected_edge_style else edge.style;
        if (edge.path == .straight) {
            pen.slant(cellOf(route.points[0], direction), cellOf(route.points[route.len - 1], direction), style);
            continue;
        }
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
    /// Its index.
    index: usize,
    /// The settings.
    options: DrawOptions,
) bool {
    if (options.selected_edge == index) return true;
    const selected = options.selected orelse return false;

    return edge.from == selected or edge.to == selected;
}

/// Tells if edges of different looks leave one node. Their shared first part then
/// has the look of the node, so that no edge takes the colour of another. The
/// selected node and its edges keep the look of the selection.
fn isShared(
    /// The nodes and edges.
    graph: Graph,
    /// The number of edges with a line.
    count: usize,
    /// The node.
    from: usize,
    /// The settings.
    options: DrawOptions,
) bool {
    if (from >= graph.nodes.len) return false;
    var first: ?Style = null;
    for (graph.edges[0..count], 0..) |edge, index| {
        if (edge.from != from) continue;
        if (isMarked(edge, index, options)) return false;
        const style = first orelse {
            first = edge.style;
            continue;
        };
        if (!std.meta.eql(style, edge.style)) return true;
    }

    return false;
}

/// Gives the shared first part of the lines of a node the look of the node.
fn drawTrunks(
    /// The pen.
    pen: Pen,
    /// The nodes and edges.
    graph: Graph,
    /// The lines of the edges.
    routes: []const Route,
) void {
    const direction = pen.options.direction;
    for (routes, graph.edges[0..routes.len]) |route, edge| {
        if (route.len < 2 or edge.path != .step) continue;
        if (!isShared(graph, routes.len, edge.from, pen.options)) continue;
        const from = cellOf(route.points[0], direction);
        const to = cellOf(route.points[1], direction);
        const length = @min(@abs(to.column -| from.column) + @abs(to.row -| from.row), flow_cells_max);
        var cell = from;
        for (0..length + 1) |_| {
            pen.recolour(cell, graph.nodes[edge.from].style);
            cell.column +|= std.math.sign(to.column -| from.column);
            cell.row +|= std.math.sign(to.row -| from.row);
        }
    }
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
    if (place.height < 3) return drawBar(pen, node, place, is_selected);
    const border = borderOf(node.shape, pen.options.glyphs, is_selected);
    var style = if (is_selected) pen.options.selected_style else node.style;
    // Many fonts draw a bold arc apart from its lines. The marks show the selection.
    if (is_selected and isRound(node.shape)) style.bold = false;
    var body: Style = .{};
    // The fill stops inside the outline, so the corners stay round.
    if (node.fill) |fill| body.background = fill;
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
            } else pen.put(cell, if (is_side) border.side else " ", 1, if (is_side) style else body);
        }
    }
    drawTitle(pen, node.title, place, style);
    drawLabel(pen, node, place);
    drawMarks(pen, node.shape, place, is_selected, style);
}

/// Draws a node of a small zoom level: a solid bar in the colour of its outline,
/// with the first line of its label or its title.
fn drawBar(
    /// The pen.
    pen: Pen,
    /// The node.
    node: Node,
    /// Its place, one or two lines high.
    place: Place,
    /// `true` for a selected node.
    is_selected: bool,
) void {
    const outline = if (is_selected) pen.options.selected_style else node.style;
    var style: Style = .{ .foreground = .{ .basic = .black }, .background = outline.foreground, .bold = is_selected };
    if (outline.foreground == .default) style.background = .{ .basic = .white };
    const right = place.column +| place.width;
    for (0..place.height) |line| {
        const row = place.row +| @as(i32, @intCast(line));
        var column = place.column;
        while (column < right) : (column += 1) pen.put(.{ .column = column, .row = row }, " ", 1, style);
    }
    if (pen.options.zoom == .far or place.width < 5) return;
    const name = if (node.label.len > 0) node.label else node.title;
    const first = name[0 .. std.mem.findScalar(u8, name, '\n') orelse name.len];
    var buffer: [safe.line_len_max]u8 = undefined;
    const short = safe.truncate(&buffer, first, @min(place.width - 2, graph_module.label_width_max), .{});
    const width: u16 = @intCast(safe.safeWidth(short));
    pen.text(.{ .column = place.column +| (place.width -| width) / 2, .row = place.row }, short, style);
}

/// Writes a title in the top line of a frame.
fn drawTitle(
    /// The pen.
    pen: Pen,
    /// The text.
    title: []const u8,
    /// The frame.
    place: Place,
    /// How it looks.
    style: Style,
) void {
    const room = place.width -| 4;
    if (title.len == 0 or room == 0) return;
    var buffer: [safe.line_len_max]u8 = undefined;
    const first = title[0 .. std.mem.findScalar(u8, title, '\n') orelse title.len];
    const short = safe.truncate(&buffer, first, @min(room, graph_module.label_width_max), .{});
    const end: i32 = place.column +| 2 +| @as(i32, @intCast(safe.safeWidth(short)));
    var bold = style;
    bold.bold = true;
    pen.put(.{ .column = place.column +| 1, .row = place.row }, " ", 1, style);
    pen.text(.{ .column = place.column +| 2, .row = place.row }, short, bold);
    pen.put(.{ .column = end, .row = place.row }, " ", 1, style);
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
    // A zoomed node has no space beside its text, so that the text fits.
    const room = place.width -| @as(u16, if (pen.options.zoom == .full) 4 else 2);
    var count: u16 = 1;
    for (node.label) |byte| count +|= @intFromBool(byte == '\n');
    count = @min(count, graph_module.label_lines_max, place.height -| 2);
    var row = place.row +| @divFloor(place.height -| count, 2);
    var lines = std.mem.splitScalar(u8, node.label, '\n');
    var style = node.label_style;
    if (node.fill) |fill| style.background = fill;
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
    for (routes, graph.edges[0..routes.len], 0..) |route, edge, index| {
        if (route.len == 0) continue;
        const style = if (isMarked(edge, index, options)) options.selected_edge_style else edge.style;
        const head = cellOf(route.points[route.len - 1], options.direction);
        const heading = headingOf(route, options.direction);
        if (edge.animated and edge.path == .step) pen.flow(route);
        const leaves = if (isShared(graph, routes.len, edge.from, options)) graph.nodes[edge.from].style else style;
        pen.handle(graph, places, edge.from, sourceCell(route, options.direction), leaves);
        pen.put(head, headGlyph(heading, options.glyphs), 1, style);
        const behind: Cell = .{
            .column = head.column +| @as(i32, @intFromBool(heading.right)) - @intFromBool(heading.left),
            .row = head.row +| @as(i32, @intFromBool(heading.down)) - @intFromBool(heading.up),
        };
        if (options.handles) pen.handle(graph, places, edge.to, behind, style);
    }
    if (options.zoom == .far) return;
    for (routes, graph.edges[0..routes.len], 0..) |route, edge, index| {
        if (route.len == 0 or edge.label.len == 0) continue;
        var buffer: [safe.line_len_max]u8 = undefined;
        const label, const text = labelOf(edge, route, options.direction, &buffer);
        const style = if (isMarked(edge, index, options)) options.selected_edge_style else edge.style;
        if (!is_down) {
            pen.put(label.cell, " ", 1, style);
            pen.put(.{ .column = label.cell.column + label.width + 1, .row = label.cell.row }, " ", 1, style);
        }
        const inset: i32 = if (is_down) 0 else 1;
        pen.text(.{ .column = label.cell.column + inset, .row = label.cell.row }, text, style);
    }
}

/// Draws the grid of dots, at each sixth column and third line of the graph.
fn drawGrid(
    /// The pen.
    pen: Pen,
) void {
    const offset = pen.options.offset;
    var row: i32 = offset.row +| @mod(-@mod(offset.row, 3), 3);
    while (row < offset.row +| pen.area.rows) : (row +|= 3) {
        var column: i32 = offset.column +| @mod(-@mod(offset.column, 6), 6);
        while (column < offset.column +| pen.area.columns) : (column +|= 6) {
            const mark: []const u8 = if (pen.options.glyphs == .ascii) "." else "·";
            pen.put(.{ .column = column, .row = row }, mark, 1, pen.options.grid_style);
        }
    }
}

/// Gives the frame of a group: around its members, with a space. It is empty
/// for a group with no member that has a place.
fn frameOf(
    /// The group.
    group: graph_module.Group,
    /// The places of the nodes.
    places: []const Place,
) Place {
    var range: Range = .{};
    for (group.members[0..@min(group.members.len, graph_module.nodes_max)]) |member| {
        if (member >= places.len) continue;
        const place = places[member];
        range.add(.{ .column = place.column, .row = place.row }, place.width);
        range.add(.{ .column = place.column, .row = place.row +| place.height -| 1 }, place.width);
    }
    if (range.end.column <= range.least.column) return .{};

    return .{
        .column = range.least.column -| 2,
        .row = range.least.row -| 1,
        .width = std.math.lossyCast(u16, range.end.column -| range.least.column +| 4),
        .height = std.math.lossyCast(u16, range.end.row -| range.least.row +| 2),
    };
}

/// Draws the frames of the groups, below the lines and the nodes.
fn drawGroups(
    /// The pen.
    pen: Pen,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []const Place,
) void {
    for (graph.groups[0..@min(graph.groups.len, groups_max)]) |group| {
        const frame = frameOf(group, places);
        if (frame.width == 0) continue;
        drawFrame(pen, frame, group.style);
        drawTitle(pen, group.title, frame, group.style);
    }
}

/// Draws the broken outline of a group.
fn drawFrame(
    /// The pen.
    pen: Pen,
    /// The rectangle.
    frame: Place,
    /// How it looks.
    style: Style,
) void {
    const border = borderOf(.rounded, pen.options.glyphs, false);
    const line: Edge = .{ .from = 0, .to = 0, .line = .dashed };
    const right = frame.column +| frame.width -| 1;
    const bottom = frame.row +| frame.height -| 1;
    // The ends of each side go past the middle, and the corners then cover them.
    for ([_]i32{ frame.row, bottom }) |row| {
        pen.segment(.{ .column = frame.column, .row = row }, .{ .column = right, .row = row }, line, style);
    }
    for ([_]i32{ frame.column, right }) |column| {
        pen.segment(.{ .column = column, .row = frame.row }, .{ .column = column, .row = bottom }, line, style);
    }
    const corners = [4]Cell{
        .{ .column = frame.column, .row = frame.row },
        .{ .column = right, .row = frame.row },
        .{ .column = frame.column, .row = bottom },
        .{ .column = right, .row = bottom },
    };
    for (corners, border.corners) |cell, glyph| pen.put(cell, glyph, 1, style);
}

/// Gives the region inside the outline of a node, to draw a widget of your own
/// into it. Use `Node.width_min` and `height_min` to make room.
///
/// ```zig
/// if (graph.inner(area, places[2], view.offset)) |body| {
///     try draw.writeSparkline(body, &latency, .{});
/// }
/// ```
///
/// Returns the region, or `null` when a part of it is out of sight.
pub fn inner(
    /// The region of the whole graph, as for `draw`.
    area: Region,
    /// The place of the node.
    place: Place,
    /// The offset of the drawing, such as `View.offset`.
    offset: DrawOptions.Offset,
) ?Region {
    const column = @as(i64, place.column) + 1 - offset.column;
    const row = @as(i64, place.row) + 1 - offset.row;
    const width = place.width -| 2;
    const height = place.height -| 2;
    if (column < 0 or row < 0 or column + width > area.columns or row + height > area.rows) return null;

    return area.sub(
        .{ .column = @intCast(column), .row = @intCast(row) },
        .{ .columns = width, .rows = height },
    );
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
    var scaled: [graph_module.nodes_max]Place = undefined;
    drawZoomed(area, graph, options.zoom.applyAll(places, &scaled), options);
}

/// Draws a graph with places in zoomed cells.
fn drawZoomed(
    /// Where it goes, not empty.
    area: Region,
    /// The nodes and edges.
    graph: Graph,
    /// The zoomed place of each node.
    places: []const Place,
    /// The part that shows, and how it looks.
    options: DrawOptions,
) void {
    const pen: Pen = .{ .area = area, .options = options };
    var buffer: [graph_module.edges_max]Route = undefined;
    const routes = routeAll(graph, places, options.direction, &buffer);
    if (options.grid) drawGrid(pen);
    drawGroups(pen, graph, places);
    drawLines(pen, graph, routes, false);
    drawLines(pen, graph, routes, true);
    drawTrunks(pen, graph, routes);

    const count = @min(graph.nodes.len, places.len);
    for (graph.nodes[0..count], places[0..count], 0..) |node, place, index| {
        if (!options.isSelected(index)) drawNode(pen, node, place, false);
    }
    // The selected nodes are on top of the others.
    for (graph.nodes[0..count], places[0..count], 0..) |node, place, index| {
        if (options.isSelected(index) and options.selected != index) drawNode(pen, node, place, true);
    }
    if (options.selected) |index| {
        if (index < count) drawNode(pen, graph.nodes[index], places[index], true);
    }
    drawEnds(pen, graph, places, routes);
}

/// Finds the edge with a line in a cell, the last one first.
///
/// ```zig
/// // Which edge is below the pointer?
/// if (edgeAt(calls, places, .top_down, 4, 3)) |found| {
///     if (found.is_head) selected = found.index;
/// }
/// ```
pub fn edgeAt(
    /// The nodes and edges.
    graph: Graph,
    /// The zoomed place of each node.
    places: []const Place,
    /// The direction of the flow.
    direction: Direction,
    /// A column of the zoomed graph.
    column: i32,
    /// A row of the zoomed graph.
    row: i32,
) ?struct { index: usize, is_head: bool } {
    var buffer: [graph_module.edges_max]Route = undefined;
    const routes = routeAll(graph, places, direction, &buffer);
    var found: ?usize = null;
    var index = routes.len;
    while (index > 0) {
        index -= 1;
        const route = routes[index];
        if (route.len == 0) continue;
        const head = cellOf(route.points[route.len - 1], direction);
        if (head.column == column and head.row == row) return .{ .index = index, .is_head = true };
        for (route.points[1..route.len], route.points[0 .. route.len - 1]) |to, from| {
            const one = cellOf(from, direction);
            const two = cellOf(to, direction);
            const is_in_columns = column >= @min(one.column, two.column) and column <= @max(one.column, two.column);
            const is_in_rows = row >= @min(one.row, two.row) and row <= @max(one.row, two.row);
            if (is_in_columns and is_in_rows) found = found orelse index;
        }
    }

    return if (found) |line| .{ .index = line, .is_head = false } else null;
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
    /// The settings of the drawing. Only `direction` and `zoom` have an effect.
    options: DrawOptions,
) Extent {
    var scaled: [graph_module.nodes_max]Place = undefined;

    return boundsZoomed(graph, options.zoom.applyAll(places, &scaled), options);
}

/// Finds the rectangle around a graph with places in zoomed cells.
fn boundsZoomed(
    /// The nodes and edges.
    graph: Graph,
    /// The zoomed place of each node.
    places: []const Place,
    /// The settings of the drawing.
    options: DrawOptions,
) Extent {
    const count = @min(graph.nodes.len, places.len);
    if (count == 0) return .{};
    var range: Range = .{};
    for (places[0..count]) |place| {
        range.add(.{ .column = place.column, .row = place.row }, place.width);
        range.add(.{ .column = place.column, .row = place.row +| place.height -| 1 }, place.width);
    }
    for (graph.groups[0..@min(graph.groups.len, groups_max)]) |group| {
        const frame = frameOf(group, places[0..count]);
        if (frame.width == 0) continue;
        range.add(.{ .column = frame.column, .row = frame.row }, frame.width);
        range.add(.{ .column = frame.column, .row = frame.row +| frame.height -| 1 }, frame.width);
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
