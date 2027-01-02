//! What a `View` shows over its graph: the line of a new edge, the box of a
//! selection, the grip of a node, the map and the controls.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const draw_module = @import("../draw.zig");
const graph_module = @import("graph.zig");
const paint = @import("paint.zig");
const View = @import("View.zig");

// docs:context var view: @import("View.zig") = undefined;
// docs:context var area: @import("../../screen/Region.zig") = undefined;
// docs:context var body: @import("../../screen/Region.zig") = undefined;
// docs:context const calls: @import("graph.zig").Graph = .{ .nodes = &.{ .{ .label = "main" }, .{ .label = "parse" } }, .edges = &.{.{ .from = 0, .to = 1 }} };
// docs:context var places: [2]@import("graph.zig").Place = undefined;

const Graph = graph_module.Graph;
const Node = graph_module.Node;
const Place = graph_module.Place;
const DrawOptions = paint.DrawOptions;
const Position = terminal_module.Position;
const Style = terminal_module.Style;

/// The lines of the box of the controls.
pub const controls_rows = 3;

/// The buttons of the controls.
///
/// ```zig
/// // The view tells which button the mouse is on.
/// const is_fit = buttonAt(&view, .{ .row = 20, .column = 10 }) == Button.fit;
/// ```
pub const Button = enum {
    /// A level nearer.
    zoom_in,
    /// A level farther.
    zoom_out,
    /// The whole graph.
    fit,
    /// Level `full`. Its text is the level.
    reset,
    /// View only.
    lock,
    /// Each click adds to the selection.
    multi,
};

/// How a button looks when what it does is on.
const on_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .yellow } };

/// The cells of each button, without the lines between them.
const widths = [_]u16{ 3, 3, 5, 6, 6, 5 };
/// All cells of the controls: the buttons and the lines.
pub const controls_columns = 35;

/// Where the map of the last `draw` is.
///
/// ```zig
/// // A map of 8 by 24 cells that shows a graph of 100 by 40 cells.
/// const small: Map = .{
///     .corner = .{ .row = 10, .column = 50 },
///     .size = .{ .rows = 8, .columns = 24 },
///     .world = .{ .width = 100, .height = 40 },
/// };
/// ```
pub const Map = struct {
    /// The cell of the screen at the top left of the map.
    corner: Position,
    /// Its size.
    size: terminal_module.Size,
    /// The rectangle of the graph that it shows.
    world: Place,

    /// Gives the cell of the graph for a cell of the screen. A cell outside the
    /// map gives the nearest one.
    ///
    /// ```zig
    /// // Which cell of the graph did the user click on the map?
    /// const target = map.locate(.{ .row = 12, .column = 60 });
    /// const column = target[0];
    /// const row = target[1];
    /// ```
    pub fn locate(
        /// The map.
        map: Map,
        /// A cell of the screen.
        at: Position,
    ) [2]i32 {
        const column = @min(at.column -| map.corner.column, map.size.columns -| 1);
        const row = @min(at.row -| map.corner.row, map.size.rows -| 1);

        return .{
            map.world.column +| share(2 * column + 1, map.world.width, 2 * @max(map.size.columns, 1)),
            map.world.row +| share(2 * row + 1, map.world.height, 2 * @max(map.size.rows, 1)),
        };
    }

    /// Tells if the map has a cell of the screen.
    ///
    /// ```zig
    /// // Send the mouse to the map only when it is on the map.
    /// const on_map = map.contains(.{ .row = 12, .column = 60 });
    /// ```
    pub fn contains(
        /// The map.
        map: Map,
        /// A cell of the screen.
        at: Position,
    ) bool {
        const across = at.column >= map.corner.column and at.column - map.corner.column < map.size.columns;

        return across and at.row >= map.corner.row and at.row - map.corner.row < map.size.rows;
    }
};

/// Gives `part` of `parts` of a length.
fn share(
    /// The part.
    part: u32,
    /// The whole length.
    length: u32,
    /// The number of parts, not 0.
    parts: u32,
) i32 {
    return std.math.lossyCast(i32, @as(u64, part) * length / parts);
}

/// Tells if the controls or the map are over a part of a region.
///
/// ```zig
/// // Do not draw your own widget below the controls or the map.
/// if (!covers(&view, body)) body.clear();
/// ```
pub fn covers(
    /// The view, after a `draw`.
    view: *const View,
    /// The part.
    area: Region,
) bool {
    if (view.controls_at) |corner| {
        const box: Region.Rect = .init(corner.column, corner.row, controls_columns, controls_rows);
        if (box.intersects(area.rect())) return true;
    }
    const map = view.map orelse return false;
    // The frame of the map is 2 columns and 1 line wider on each side.
    const frame: Region.Rect = .init(
        @as(i32, map.corner.column) - 2,
        @as(i32, map.corner.row) - 1,
        map.size.columns + 4,
        map.size.rows + 2,
    );

    return frame.intersects(area.rect());
}

/// Draws all that goes over the graph.
///
/// ```zig
/// // After the graph, put the grip, the drag, the map and the controls.
/// draw(&view, area, calls, &places, .{});
/// ```
pub fn draw(
    /// The view.
    view: *View,
    /// The region of the view.
    area: Region,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes, in cells of the graph.
    places: []const Place,
    /// How the graph looks, with the offset and the level of the view.
    options: DrawOptions,
) void {
    drawGrip(view, area, graph, places, options);
    drawDrag(view, area, places, options);
    view.map = null;
    if (view.minimap) |size| drawFramedMap(view, area, graph.nodes, places, size);
    view.controls_at = null;
    if (view.has_controls) drawControls(view, area, options.glyphs);
}

/// Writes a character at a cell of the screen when the region has it.
fn put(
    /// The region.
    area: Region,
    /// A column of the screen.
    column: i32,
    /// A row of the screen.
    row: i32,
    /// One character.
    glyph: []const u8,
    /// How it looks.
    style: Style,
) void {
    const across = column - area.position.column;
    const down = row - area.position.row;
    if (across < 0 or down < 0 or across >= area.columns or down >= area.rows) return;
    _ = area.printAt(.{ .column = @intCast(across), .row = @intCast(down) }, glyph, style);
}

/// Marks the corner that changes the size of the selected node.
fn drawGrip(
    /// The view.
    view: *const View,
    /// The region of the view.
    area: Region,
    /// The nodes and edges.
    graph: Graph,
    /// The places of the nodes.
    places: []const Place,
    /// How the graph looks.
    options: DrawOptions,
) void {
    const index = view.selected orelse return;
    if (view.is_locked or view.zoom != .full or view.chosen.count() > 0) return;
    if (index >= places.len or index >= graph.nodes.len or graph.nodes[index].is_pinned) return;
    const place = places[index];
    const column = @as(i64, place.column) + place.width - 1 - view.offset.column + view.corner.column;
    const row = @as(i64, place.row) + place.height - 1 - view.offset.row + view.corner.row;
    const glyph: []const u8 = if (options.glyphs == .ascii) "%" else "◢";
    put(area, std.math.lossyCast(i32, column), std.math.lossyCast(i32, row), glyph, options.selected_style);
}

/// Draws the line of a new end of an edge, or the box of a selection.
fn drawDrag(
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
    if (!drag.is_moved) return;
    switch (drag.kind) {
        .pan, .move, .resize, .map => {},
        .box => drawBox(view, area, drag, options),
        .link, .reconnect => {
            const node = drag.node orelse return;
            if (node >= places.len) return;
            drawLink(view, area, view.zoom.apply(places[node]), drag.last, options);
        },
    }
}

/// Draws a line of dots from the handle of a node to the mouse.
fn drawLink(
    /// The view.
    view: *const View,
    /// The region of the view.
    area: Region,
    /// The zoomed place of the start node.
    place: Place,
    /// The cell of the mouse.
    to: Position,
    /// How the graph looks.
    options: DrawOptions,
) void {
    const is_down = view.direction == .top_down;
    const handle_column = place.column +| if (is_down) place.width / 2 else place.width -| 1;
    const handle_row = place.row +| if (is_down) place.height -| 1 else place.height / 2;
    const from_column = handle_column -| view.offset.column +| view.corner.column;
    const from_row = handle_row -| view.offset.row +| view.corner.row;
    const across = @as(i32, to.column) -| from_column;
    const down = @as(i32, to.row) -| from_row;
    const count: i32 = @intCast(std.math.clamp(@max(@abs(across), @abs(down)), 1, std.math.maxInt(u16)));
    const glyph: []const u8 = if (options.glyphs == .ascii) "." else "•";
    var step: i32 = 1;
    while (step <= count) : (step += 1) {
        const column = from_column +| @divTrunc(across *| step, count);
        const row = from_row +| @divTrunc(down *| step, count);
        put(area, column, row, glyph, options.selected_edge_style);
    }
}

/// Draws the broken outline of a box that selects.
fn drawBox(
    /// The view.
    view: *const View,
    /// The region of the view.
    area: Region,
    /// The drag of the box.
    drag: View.Drag,
    /// How the graph looks.
    options: DrawOptions,
) void {
    const start_column = drag.from[0] -| view.offset.column +| view.corner.column;
    const start_row = drag.from[1] -| view.offset.row +| view.corner.row;
    const left = @max(@min(start_column, drag.last.column), area.position.column);
    const right = @min(@max(start_column, drag.last.column), @as(i32, area.position.column) + area.columns);
    const top = @max(@min(start_row, drag.last.row), area.position.row);
    const bottom = @min(@max(start_row, drag.last.row), @as(i32, area.position.row) + area.rows);
    const is_ascii = options.glyphs == .ascii;
    const style = options.selected_edge_style;
    var column = left;
    while (column <= right) : (column += 1) {
        put(area, column, top, if (is_ascii) "-" else "╌", style);
        put(area, column, bottom, if (is_ascii) "-" else "╌", style);
    }
    var row = top;
    while (row <= bottom) : (row += 1) {
        put(area, left, row, if (is_ascii) "|" else "╎", style);
        put(area, right, row, if (is_ascii) "|" else "╎", style);
    }
    const corners = [4][]const u8{ "╭", "╮", "╰", "╯" };
    for (corners, 0..) |glyph, at| {
        put(area, if (at % 2 == 0) left else right, if (at < 2) top else bottom, if (is_ascii) "+" else glyph, style);
    }
}

/// Draws the map with a frame at the bottom right, when the view has room.
fn drawFramedMap(
    /// The view.
    view: *View,
    /// The region of the view.
    area: Region,
    /// The nodes, for their colours.
    nodes: []const Node,
    /// The places of the nodes.
    places: []const Place,
    /// The size inside the frame.
    size: terminal_module.Size,
) void {
    // The frame has one line on each side, and an empty column inside it.
    const columns = size.columns +| 4;
    const rows = size.rows +| 2;
    // The map takes at most half of each side, so that the graph stays in view.
    if (columns > area.columns / 2 or rows > area.rows / 2) return;
    const box = area.sub(.{ .row = area.rows - rows, .column = area.columns - columns }, .{ .rows = rows, .columns = columns });
    box.clear();
    const inside = draw_module.panel(box, .{ .style = .{ .foreground = .{ .basic = .bright_black } } });
    drawMap(view, inside, nodes, places);
}

/// Gives the rectangle around all nodes, which the map shows.
fn worldOf(
    /// The places of the nodes.
    places: []const Place,
) Place {
    var left: i32 = std.math.maxInt(i32);
    var top: i32 = std.math.maxInt(i32);
    var right: i32 = std.math.minInt(i32);
    var bottom: i32 = std.math.minInt(i32);
    for (places) |place| {
        left = @min(left, place.column);
        top = @min(top, place.row);
        right = @max(right, place.column +| place.width);
        bottom = @max(bottom, place.row +| place.height);
    }
    if (right <= left or bottom <= top) return .{};

    return .{
        .column = left -| 2,
        .row = top -| 1,
        .width = std.math.lossyCast(u16, right -| left +| 4),
        .height = std.math.lossyCast(u16, bottom -| top +| 2),
    };
}

/// Draws a map into a region, and records it for the mouse. With nodes, each one
/// has its colour.
///
/// ```zig
/// // A map in a panel of its own, with no node colours.
/// drawMap(&view, area, &.{}, &places);
/// ```
pub fn drawMap(
    /// The view.
    view: *View,
    /// Where the map goes.
    area: Region,
    /// The nodes, or none.
    nodes: []const Node,
    /// The places of the nodes.
    places: []const Place,
) void {
    const world = worldOf(places);
    if (world.width == 0 or area.rows == 0 or area.columns == 0) return;
    const size: terminal_module.Size = .{ .rows = area.rows, .columns = area.columns };
    view.map = .{ .corner = area.position, .size = size, .world = world };
    // The part of the graph that shows, in cells of the graph.
    const start = view.zoom.unscale(view.offset.column, view.offset.row);
    const span = view.zoom.unscale(view.size.columns, view.size.rows);
    const shown: Place = .{
        .column = start[0],
        .row = start[1],
        .width = std.math.lossyCast(u16, span[0]),
        .height = std.math.lossyCast(u16, span[1]),
    };
    const is_whole = shown.column <= world.column + 2 and shown.row <= world.row + 1 and
        shown.column +| shown.width >= world.column +| world.width - 2 and
        shown.row +| shown.height >= world.row +| world.height - 1;
    for (0..area.rows) |row| {
        for (0..area.columns) |column| {
            const part: Place = .{
                .column = world.column +| share(@intCast(column), world.width, area.columns),
                .row = world.row +| share(@intCast(row), world.height, area.rows),
                .width = @max(world.width / area.columns, 1),
                .height = @max(world.height / area.rows, 1),
            };
            const at: Position = .{ .column = @intCast(column), .row = @intCast(row) };
            const found = nodeIn(view, part, places);
            var style: Style = .{ .foreground = .{ .basic = .white } };
            // With the whole graph in view, a shade would tell nothing.
            if (!is_whole and overlaps(part, shown)) style.background = .{ .basic = .bright_black };
            if (found) |index| {
                if (index < nodes.len and nodes[index].style.foreground != .default) {
                    style.foreground = nodes[index].style.foreground;
                }
                if (view.isSelected(index)) style.foreground = .{ .basic = .bright_white };
            }
            _ = area.printAt(at, if (found != null) "■" else " ", style);
        }
    }
}

/// Gives a node in a part of the graph, a selected one first.
fn nodeIn(
    /// The view.
    view: *const View,
    /// The part of the graph.
    part: Place,
    /// The places of the nodes.
    places: []const Place,
) ?usize {
    var found: ?usize = null;
    for (places, 0..) |place, index| {
        if (!overlaps(part, place)) continue;
        if (view.isSelected(index)) return index;
        found = index;
    }

    return found;
}

/// Tells if two rectangles share a cell.
///
/// ```zig
/// // Do two nodes share a cell?
/// const do_collide = overlaps(places[0], places[1]);
/// ```
pub fn overlaps(
    /// One rectangle.
    one: Place,
    /// The other one.
    two: Place,
) bool {
    const across = one.column < two.column +| two.width and two.column < one.column +| one.width;

    return across and one.row < two.row +| two.height and two.row < one.row +| one.height;
}

/// Finds the button of the controls at a cell of the screen.
///
/// ```zig
/// // Is the click on a button of the controls? `null` means that it is not.
/// if (buttonAt(&view, .{ .row = 20, .column = 2 })) |button| {
///     if (button == .fit) view.fit();
/// }
/// ```
pub fn buttonAt(
    /// The view.
    view: *const View,
    /// A cell of the screen.
    at: Position,
) ?Button {
    const corner = view.controls_at orelse return null;
    if (at.row < corner.row or at.row - corner.row >= controls_rows or at.column < corner.column) return null;
    var right: u16 = 0;
    for (widths, 0..) |width, index| {
        right += width + 1;
        if (at.column - corner.column < right) return @fromBackingInt(@intCast(index));
    }

    return null;
}

/// Draws the box of the controls at the bottom left, when the view has room.
fn drawControls(
    /// The view.
    view: *View,
    /// The region of the view.
    area: Region,
    /// The characters of the drawing.
    glyphs: DrawOptions.Glyphs,
) void {
    if (area.columns < controls_columns or area.rows < controls_rows) return;
    const box = area.sub(.{ .row = area.rows - controls_rows }, .{ .rows = controls_rows, .columns = controls_columns });
    view.controls_at = box.position;
    box.clear();
    var percent: [8]u8 = undefined;
    // A percentage has at most 3 digits.
    const level = std.fmt.bufPrint(&percent, " {d}% ", .{view.zoom.percent()}) catch unreachable;
    const is_ascii = glyphs == .ascii;
    const labels = [_][]const u8{ " + ", if (is_ascii) " - " else " − ", " fit ", level, " lock ", " box " };
    const frame: Style = .{ .foreground = .{ .basic = .bright_black } };
    var column: u16 = 0;
    for (labels, widths, 0..) |label, width, index| {
        const is_on = (index == @backingInt(Button.lock) and view.is_locked) or
            (index == @backingInt(Button.multi) and view.is_multi);
        const style: Style = if (is_on) on_style else .{};
        drawCell(box, column, width, index == 0, glyphs, frame);
        _ = box.printAt(.{ .row = 1, .column = column + 1 }, label, style);
        column += width + 1;
    }
    const side: []const u8 = if (is_ascii) "|" else "│";
    _ = box.printAt(.{ .row = 1, .column = column }, side, frame);
    _ = box.printAt(.{ .column = column }, if (is_ascii) "+" else "╮", frame);
    _ = box.printAt(.{ .row = 2, .column = column }, if (is_ascii) "+" else "╯", frame);
}

/// Draws the frame on the left, the top and the bottom of one button.
fn drawCell(
    /// The box of the controls.
    box: Region,
    /// The column of the left line.
    column: u16,
    /// The cells inside.
    width: u16,
    /// `true` for the first button.
    is_first: bool,
    /// The characters of the drawing.
    glyphs: DrawOptions.Glyphs,
    /// How the lines look.
    style: Style,
) void {
    const is_ascii = glyphs == .ascii;
    const top: []const u8 = if (is_first) "╭" else "┬";
    const bottom: []const u8 = if (is_first) "╰" else "┴";
    _ = box.printAt(.{ .column = column }, if (is_ascii) "+" else top, style);
    _ = box.printAt(.{ .row = 1, .column = column }, if (is_ascii) "|" else "│", style);
    _ = box.printAt(.{ .row = 2, .column = column }, if (is_ascii) "+" else bottom, style);
    for (1..width + 1) |step| {
        const at: u16 = column + @as(u16, @intCast(step));
        _ = box.printAt(.{ .column = at }, if (is_ascii) "-" else "─", style);
        _ = box.printAt(.{ .row = 2, .column = at }, if (is_ascii) "-" else "─", style);
    }
}
