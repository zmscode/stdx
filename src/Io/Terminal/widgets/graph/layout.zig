//! Gives each node of a graph a place, in layers: an edge goes from a layer to a
//! later one. The order in each layer makes few edges cross.

const std = @import("std");
const graph_module = @import("graph.zig");
const text_module = @import("text.zig");
const order_module = @import("order.zig");

// docs:context const graph = @import("graph.zig");
// docs:context var calls: graph.Graph = undefined;

const Graph = graph_module.Graph;
const Place = graph_module.Place;
const nodes_max = graph_module.nodes_max;
const edges_max = graph_module.edges_max;

/// Which way the edges point.
///
/// ```zig
/// const options: stdx.Io.Terminal.graph.LayoutOptions = .{ .direction = .left_right };
/// ```
pub const Direction = enum {
    /// From the top to the bottom.
    top_down,
    /// From the left to the right.
    left_right,
};

/// The settings of `layout`.
///
/// ```zig
/// const options: stdx.Io.Terminal.graph.LayoutOptions = .{ .node_gap = 5 };
/// ```
pub const LayoutOptions = struct {
    /// Which way the edges point.
    direction: Direction = .top_down,
    /// The space between two nodes of a layer, in cells across or in lines. `null`
    /// is 3 cells for `top_down`, and 1 line for `left_right`.
    node_gap: ?u8 = null,
    /// The space between two layers. `null` is 3 lines for `top_down`, and 6 cells
    /// for `left_right`. Labels of edges make it larger, and it is at least 3.
    rank_gap: ?u8 = null,
};

/// The errors of `layout`.
pub const LayoutError = error{
    /// The graph has more than `nodes_max` nodes.
    TooManyNodes,
    /// The graph has more than `edges_max` edges.
    TooManyEdges,
    /// An edge names a node index that the graph does not have.
    UnknownNode,
};

/// Sets the width and the height of each place from the label of its node, and
/// does not move it. Use it before you give the nodes your own positions.
///
/// ```zig
/// var places: [2]graph.Place = .{ .{ .column = 0 }, .{ .column = 20, .row = 6 } };
/// graph.measure(calls, &places);
/// ```
pub fn measure(
    /// The nodes.
    graph: Graph,
    /// One place for each node. Extra places do not change.
    places: []Place,
) void {
    const count = @min(graph.nodes.len, places.len);
    for (graph.nodes[0..count], places[0..count]) |node, *place| {
        const size = text_module.sizeOf(node.label);
        const title = @min(text_module.sizeOf(node.title).width, graph_module.label_width_max);
        const across = @max(size.width, title +| 2, node.width_min);
        // An odd width has a centre cell, so that a line down is straight.
        place.width = (@min(across, std.math.maxInt(u16) - 5) + 4) | 1;
        place.height = @min(@max(size.lines, node.height_min), std.math.maxInt(u16) - 2) + 2;
    }
}

/// Gives each node a size and a place, from `column` 0 and `row` 0. It handles
/// cycles: an edge that closes a cycle goes back to an earlier layer. It does not
/// allocate.
///
/// ```zig
/// var places: [16]stdx.Io.Terminal.graph.Place = undefined;
/// try stdx.Io.Terminal.graph.layout(calls, places[0..calls.nodes.len], .{});
/// ```
///
/// Asserts that `places` has one item for each node.
///
/// Errors:
/// - `error.TooManyNodes`: more than `nodes_max` nodes.
/// - `error.TooManyEdges`: more than `edges_max` edges.
/// - `error.UnknownNode`: an edge names a node that is not there.
pub fn layout(
    /// The nodes and edges.
    graph: Graph,
    /// Gets one place for each node.
    places: []Place,
    /// The direction and the spaces.
    options: LayoutOptions,
) LayoutError!void {
    try check(graph);
    std.debug.assert(places.len == graph.nodes.len);
    if (graph.nodes.len == 0) return;

    measure(graph, places);
    var ranks: [nodes_max]u16 = undefined;
    rankNodes(graph, ranks[0..places.len]);
    order_module.arrange(graph, ranks[0..places.len], places, options);
}

/// Tests the limits and the indices of a graph.
///
/// Errors: those of `layout`.
fn check(
    /// The nodes and edges.
    graph: Graph,
) LayoutError!void {
    if (graph.nodes.len > nodes_max) return error.TooManyNodes;
    if (graph.edges.len > edges_max) return error.TooManyEdges;
    for (graph.edges) |edge| {
        if (edge.from >= graph.nodes.len or edge.to >= graph.nodes.len) return error.UnknownNode;
    }
}

/// The search for the edges that close a cycle.
const Search = struct {
    /// The nodes and edges.
    graph: Graph,
    /// `true` for each edge that goes to a node of the current path.
    back: [edges_max]bool = @splat(false),
    /// 0 for a new node, 1 for a node of the path, 2 for a finished node.
    state: [nodes_max]u8 = @splat(0),
    /// The nodes of the path.
    path: [nodes_max]u16 = undefined,
    /// The next edge to look at, for each node.
    next: [nodes_max]u16 = @splat(0),

    /// Visits each node that `root` reaches, deepest first.
    fn visit(
        /// The search.
        search: *Search,
        /// A new node.
        root: u16,
    ) void {
        var depth: usize = 1;
        search.path[0] = root;
        search.state[root] = 1;
        // Each turn moves past an edge or leaves a node.
        while (depth > 0) {
            const node = search.path[depth - 1];
            const index = search.next[node];
            if (index == search.graph.edges.len) {
                search.state[node] = 2;
                depth -= 1;
                continue;
            }
            search.next[node] += 1;
            const edge = search.graph.edges[index];
            if (edge.from != node) continue;
            if (search.state[edge.to] == 1) search.back[index] = true;
            if (search.state[edge.to] != 0) continue;
            search.state[edge.to] = 1;
            search.path[depth] = edge.to;
            depth += 1;
        }
    }
};

/// Gives each node its layer: one below the lowest node that points to it.
fn rankNodes(
    /// The nodes and edges.
    graph: Graph,
    /// Gets one layer for each node.
    ranks: []u16,
) void {
    var search: Search = .{ .graph = graph };
    // A node that nothing points to starts first, so that it stays at the top.
    var entered: [nodes_max]bool = @splat(false);
    for (graph.edges) |edge| {
        if (edge.from != edge.to) entered[edge.to] = true;
    }
    for ([_]bool{ false, true }) |want_entered| {
        for (0..ranks.len) |node| {
            if (entered[node] != want_entered or search.state[node] != 0) continue;
            search.visit(@intCast(node));
        }
    }

    @memset(ranks, 0);
    var changed = true;
    var pass: usize = 0;
    while (changed and pass < ranks.len) : (pass += 1) {
        changed = false;
        for (graph.edges, 0..) |edge, index| {
            if (edge.from == edge.to) continue;
            const from = if (search.back[index]) edge.to else edge.from;
            const to = if (search.back[index]) edge.from else edge.to;
            if (ranks[to] > ranks[from]) continue;
            ranks[to] = ranks[from] + 1;
            changed = true;
        }
    }
    lowerRoots(graph, search.back[0..graph.edges.len], ranks);
}

/// Moves each node that nothing points to down, to just above its first child.
fn lowerRoots(
    /// The nodes and edges.
    graph: Graph,
    /// `true` for each edge that points up.
    back: []const bool,
    /// The layers.
    ranks: []u16,
) void {
    for (ranks, 0..) |*rank, node| {
        var lowest: u16 = std.math.maxInt(u16);
        var is_root = true;
        for (graph.edges, back) |edge, is_back| {
            if (edge.from == edge.to) continue;
            const from = if (is_back) edge.to else edge.from;
            const to = if (is_back) edge.from else edge.to;
            if (to == node) is_root = false;
            if (from == node) lowest = @min(lowest, ranks[to]);
        }
        if (is_root and lowest != std.math.maxInt(u16)) rank.* = lowest -| 1;
    }
}
