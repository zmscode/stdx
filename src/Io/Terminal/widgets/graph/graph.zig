//! Node graphs and flowcharts, such as a call graph. The program owns the nodes
//! and the edges, `layout` gives each node a place, and `draw` shows them.
//!
//! See `docs/graph.md`.
//!
//! ```zig
//! const graph = stdx.Io.Terminal.graph;
//! const calls: graph.Graph = .{
//!     .nodes = &.{ .{ .label = "main" }, .{ .label = "parse" } },
//!     .edges = &.{.{ .from = 0, .to = 1 }},
//! };
//! // A report: lay out the graph and write it as lines.
//! try graph.write(gpa, terminal, calls, .{});
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const terminal_module = @import("../../terminal.zig");
const Screen = @import("../../screen/Screen.zig");
const layout_module = @import("layout.zig");
const paint = @import("paint.zig");

const Style = terminal_module.Style;

// docs:context var calls: Graph = undefined;
// docs:context var places: []Place = undefined;
// docs:context var all: Extent = .{};
// docs:context var column: i32 = 0;
// docs:context var row: i32 = 0;
// docs:context var index: usize = 0;
// docs:context var selected: usize = 0;

pub const View = @import("View.zig");
pub const Zoom = @import("zoom.zig").Zoom;
pub const layout = layout_module.layout;
pub const measure = layout_module.measure;
pub const draw = paint.draw;
pub const bounds = paint.bounds;
pub const DrawOptions = paint.DrawOptions;
pub const inner = paint.inner;
pub const LayoutOptions = layout_module.LayoutOptions;
pub const LayoutError = layout_module.LayoutError;

/// The most nodes of one graph.
pub const nodes_max = 256;
/// The most edges of one graph.
pub const edges_max = 512;
/// The most lines of the label of a node. Later lines do not show.
pub const label_lines_max = 8;
/// The most cells of one line of a label. A longer line is cut.
pub const label_width_max = 40;

/// The nodes and the edges. The program owns both, and an edge names a node by its
/// index.
///
/// ```zig
/// const chain: stdx.Io.Terminal.graph.Graph = .{
///     .nodes = &.{ .{ .label = "read" }, .{ .label = "write" } },
///     .edges = &.{.{ .from = 0, .to = 1 }},
/// };
/// ```
pub const Graph = struct {
    /// The boxes, at most `nodes_max`.
    nodes: []const Node,
    /// The arrows, at most `edges_max`.
    edges: []const Edge = &.{},
    /// Frames around nodes that belong together, at most 64.
    groups: []const Group = &.{},
};

/// A frame with a title around some nodes, such as the functions of one file.
/// The layout does not know about it, so give it nodes that are near.
///
/// ```zig
/// const group: stdx.Io.Terminal.graph.Group = .{ .title = "parser", .members = &.{ 1, 2 } };
/// ```
pub const Group = struct {
    /// The text in the top line of the frame.
    title: []const u8 = "",
    /// The indices of the nodes inside.
    members: []const u16,
    /// How the frame and the title look.
    style: Style = .{ .foreground = .{ .basic = .blue } },
};

/// The outline of a node.
///
/// ```zig
/// const decision: stdx.Io.Terminal.graph.Node = .{ .label = "valid?", .shape = .diamond };
/// ```
pub const Shape = enum {
    /// Square corners.
    box,
    /// Round corners.
    rounded,
    /// Slanted corners, for a decision.
    diamond,
    /// Two lines, such as for the start of a program.
    double,
};

/// One node of a graph.
///
/// ```zig
/// const node: stdx.Io.Terminal.graph.Node = .{ .label = "parse\n12 ms", .style = .{ .bold = true } };
/// ```
pub const Node = struct {
    /// The text. A new line starts a new line of the box.
    label: []const u8,
    /// The outline.
    shape: Shape = .rounded,
    /// How the outline looks.
    style: Style = .{},
    /// How the text looks.
    label_style: Style = .{},
    /// A short text in the top line of the outline.
    title: []const u8 = "",
    /// The colour behind the node.
    fill: ?terminal_module.Colour = null,
    /// The fewest cells inside the outline, for content of your own: see `inner`.
    width_min: u16 = 0,
    /// The fewest lines inside the outline.
    height_min: u16 = 0,
    /// A `View` does not move, resize or remove a node that is pinned.
    is_pinned: bool = false,
};

/// How the line of an edge looks.
///
/// ```zig
/// const edge: stdx.Io.Terminal.graph.Edge = .{ .from = 0, .to = 1, .line = .dashed };
/// ```
pub const Line = enum {
    /// A full line.
    solid,
    /// A broken line, such as for an indirect call.
    dashed,
    /// A line of dots.
    dotted,
};

/// The way of the line of an edge.
///
/// ```zig
/// const edge: stdx.Io.Terminal.graph.Edge = .{ .from = 0, .to = 1, .path = .straight };
/// ```
pub const Path = enum {
    /// Across and down, with round corners.
    step,
    /// A straight line of Braille dots.
    straight,
};

/// One arrow from a node to a node. It can start and end at the same node.
///
/// ```zig
/// const edge: stdx.Io.Terminal.graph.Edge = .{ .from = 2, .to = 0, .label = "retry" };
/// ```
pub const Edge = struct {
    /// The index of the node where it starts.
    from: u16,
    /// The index of the node where it ends, with the arrow head.
    to: u16,
    /// A short text beside the arrow head.
    label: []const u8 = "",
    /// How the line, the head and the text look.
    style: Style = .{},
    /// A full or a broken line. A straight path has dots only.
    line: Line = .solid,
    /// Steps or a straight line.
    path: Path = .step,
    /// Shows dots that move to the head. Change `DrawOptions.tick` to move them.
    animated: bool = false,
};

/// The rectangle of a node, in cells of the graph. The cells of the graph have no
/// limit: `draw` shows the part that its `offset` selects.
///
/// ```zig
/// // Move a node that `layout` placed.
/// places[2].column += 10;
/// ```
pub const Place = struct {
    /// The left side. It can be negative.
    column: i32 = 0,
    /// The top line. It can be negative.
    row: i32 = 0,
    /// The number of cells, with the outline.
    width: u16 = 0,
    /// The number of lines, with the outline.
    height: u16 = 0,

    /// Tells if a cell of the graph is in the rectangle.
    ///
    /// ```zig
    /// if (place.contains(column, row)) selected = index;
    /// ```
    ///
    /// Returns `true` for a cell of the node, with its outline.
    pub fn contains(
        /// The rectangle.
        place: Place,
        /// A column of the graph.
        column: i32,
        /// A row of the graph.
        row: i32,
    ) bool {
        const across = column >= place.column and column < place.column +| place.width;

        return across and row >= place.row and row < place.row +| place.height;
    }
};

/// A rectangle around all of a drawing, in cells of the graph.
///
/// ```zig
/// const all = stdx.Io.Terminal.graph.bounds(calls, places, .{});
/// var screen: stdx.Io.Terminal.Screen = try .init(gpa, all.size());
/// ```
pub const Extent = struct {
    /// The left side.
    column: i32 = 0,
    /// The top line.
    row: i32 = 0,
    /// The number of cells.
    width: u32 = 0,
    /// The number of lines.
    height: u32 = 0,

    /// Gives the size of a screen that holds the drawing, with at most
    /// `side_max` cells on each side.
    ///
    /// ```zig
    /// const size = all.size();
    /// ```
    ///
    /// Returns the size.
    pub fn size(
        /// The rectangle.
        extent: Extent,
    ) terminal_module.Size {
        return .{
            .rows = @intCast(@min(extent.height, side_max)),
            .columns = @intCast(@min(extent.width, side_max)),
        };
    }

    /// The most cells on each side of `size`.
    pub const side_max = 512;
};

/// The settings of `write`.
///
/// ```zig
/// const options: stdx.Io.Terminal.graph.WriteOptions = .{ .layout = .{ .direction = .left_right } };
/// ```
pub const WriteOptions = struct {
    /// How the nodes get their places.
    layout: LayoutOptions = .{},
    /// How the graph looks. Its `offset` has no effect.
    draw: DrawOptions = .{},
};

/// The errors of `write`.
pub const WriteError = LayoutError || Screen.ResizeError || terminal_module.StyleError;

/// Lays out a graph and writes all of it as lines, with no codes that move the
/// cursor. Use it for a report. A drawing larger than `Extent.side_max` cells on
/// a side is cut.
///
/// ```zig
/// try stdx.Io.Terminal.graph.write(gpa, terminal, calls, .{});
/// ```
///
/// Errors:
/// - `error.TooManyNodes`, `error.TooManyEdges`, `error.UnknownNode`: those of `layout`.
/// - `error.OutOfMemory`, `error.TooLarge`: those of `Screen.init`.
/// - The errors of `Screen.writeLines`.
pub fn write(
    /// Holds the screen during the call.
    gpa: Allocator,
    /// Gets the lines. Its `mode` decides if they have colour.
    terminal: std.Io.Terminal,
    /// The nodes and edges.
    graph: Graph,
    /// How it looks.
    options: WriteOptions,
) WriteError!void {
    var buffer: [nodes_max]Place = undefined;
    if (graph.nodes.len > nodes_max) return error.TooManyNodes;
    const places = buffer[0..graph.nodes.len];
    try layout(graph, places, options.layout);

    var draw_options = options.draw;
    draw_options.direction = options.layout.direction;
    const extent = bounds(graph, places, draw_options);
    draw_options.offset = .{ .column = extent.column, .row = extent.row };
    var screen: Screen = try .init(gpa, extent.size());
    defer screen.deinit(gpa);

    draw(screen.area(), graph, places, draw_options);
    try screen.writeLines(terminal);
}
