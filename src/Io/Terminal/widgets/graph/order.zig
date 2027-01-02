//! The second half of the layout: the order of each layer, and then the cells of
//! each node. A long edge holds one cell of each layer that it passes, which keeps
//! room for its line.

const std = @import("std");
const graph_module = @import("graph.zig");
const text_module = @import("text.zig");
const LayoutOptions = @import("layout.zig").LayoutOptions;

// docs:context const layout_module = @import("layout.zig");
// docs:context const calls: @import("graph.zig").Graph = .{ .nodes = &.{ .{ .label = "main" }, .{ .label = "parse" } }, .edges = &.{.{ .from = 0, .to = 1 }} };
// docs:context var places: [2]@import("graph.zig").Place = undefined;

const Graph = graph_module.Graph;
const Place = graph_module.Place;
const nodes_max = graph_module.nodes_max;
const edges_max = graph_module.edges_max;

/// The most nodes and cells of long edges together.
const items_max = 1024;
/// The most parts of edges between two layers.
const links_max = items_max + edges_max;
/// The number of times that the order and the places improve.
const passes = 8;

/// A part of an edge, from an item to an item of the next layer.
const Link = struct {
    /// The item in the upper layer.
    upper: u16,
    /// The item in the lower layer.
    lower: u16,
};

/// The items of the layers. Item `i` is node `i`, and the later items are the
/// cells of long edges.
const Work = struct {
    /// The number of nodes.
    node_count: usize = 0,
    /// The number of items.
    len: usize = 0,
    /// The number of layers.
    rank_count: usize = 0,
    /// The layer of each item.
    rank: [items_max]u16 = undefined,
    /// The size of each item across its layer.
    size: [items_max]i32 = undefined,
    /// The centre of each item across its layer.
    centre: [items_max]i32 = undefined,
    /// The items, layer by layer.
    order: [items_max]u16 = undefined,
    /// The place of each item in its layer.
    position: [items_max]u16 = undefined,
    /// The index in `order` of the first item of each layer, and then `len`.
    start: [nodes_max + 1]u16 = undefined,
    /// The parts of the edges.
    links: [links_max]Link = undefined,
    /// The number of parts.
    link_count: usize = 0,

    /// Adds an item.
    fn add(
        /// The items.
        work: *Work,
        /// Its layer.
        rank: u16,
        /// Its size across the layer.
        size: i32,
    ) u16 {
        work.rank[work.len] = rank;
        work.size[work.len] = size;
        work.len += 1;

        return @intCast(work.len - 1);
    }

    /// Adds the parts of one edge, with an item in each layer that it passes.
    fn addEdge(
        /// The items.
        work: *Work,
        /// The node in the upper layer.
        upper: u16,
        /// The node in the lower layer.
        lower: u16,
    ) void {
        const span = work.rank[lower] - work.rank[upper];
        // With no room for more items, a long edge has no part in the order.
        if (span == 0 or work.len + span > items_max or work.link_count + span > links_max) return;
        var last = upper;
        for (1..span) |step| {
            const item = work.add(work.rank[upper] + @as(u16, @intCast(step)), 1);
            work.links[work.link_count] = .{ .upper = last, .lower = item };
            work.link_count += 1;
            last = item;
        }
        work.links[work.link_count] = .{ .upper = last, .lower = lower };
        work.link_count += 1;
    }

    /// Gives the items of one layer, in their order.
    fn layer(
        /// The items.
        work: *Work,
        /// The layer.
        rank: usize,
    ) []u16 {
        return work.order[work.start[rank]..work.start[rank + 1]];
    }

    /// Sets `position` from `order`.
    fn index(
        /// The items.
        work: *Work,
    ) void {
        for (0..work.rank_count) |rank| {
            for (work.layer(rank), 0..) |item, at| work.position[item] = @intCast(at);
        }
    }
};

/// Gives the nodes their places. The sizes of `places` are set already.
///
/// ```zig
/// // The two nodes have sizes from `measure`, and one layer each.
/// layout_module.measure(calls, &places);
/// arrange(calls, &.{ 0, 1 }, &places, .{});
/// ```
pub fn arrange(
    /// The nodes and edges, which are valid.
    graph: Graph,
    /// The layer of each node.
    ranks: []const u16,
    /// Gets the positions.
    places: []Place,
    /// The direction and the spaces.
    options: LayoutOptions,
) void {
    const is_down = options.direction == .top_down;
    var work: Work = .{ .node_count = places.len };
    for (ranks, places) |rank, place| {
        _ = work.add(rank, if (is_down) place.width else place.height);
        work.rank_count = @max(work.rank_count, @as(usize, rank) + 1);
    }
    for (graph.edges) |edge| {
        const down = ranks[edge.from] <= ranks[edge.to];
        work.addEdge(if (down) edge.from else edge.to, if (down) edge.to else edge.from);
    }
    fillLayers(&work);
    sortLayers(&work);
    const usual_gap: u8 = if (is_down) 3 else 1;
    placeAcross(&work, options.node_gap orelse usual_gap);
    placeNodes(&work, graph, places, options);
}

/// Puts the items in `order`, layer by layer.
fn fillLayers(
    /// The items.
    work: *Work,
) void {
    var count: usize = 0;
    for (0..work.rank_count) |rank| {
        work.start[rank] = @intCast(count);
        for (work.rank[0..work.len], 0..) |other, item| {
            if (other != rank) continue;
            work.order[count] = @intCast(item);
            count += 1;
        }
    }
    work.start[work.rank_count] = @intCast(count);
    work.index();
}

/// Orders each layer by the middle of the neighbours, down and up in turn, and
/// keeps the order with the fewest crossings.
fn sortLayers(
    /// The items.
    work: *Work,
) void {
    var best = work.order;
    var fewest = crossings(work);
    for (0..passes) |pass| {
        if (fewest == 0) break;
        const is_down = pass % 2 == 0;
        for (1..@max(work.rank_count, 1)) |step| {
            sortLayer(work, if (is_down) step else work.rank_count - 1 - step, is_down);
        }
        const count = crossings(work);
        if (count >= fewest) continue;
        fewest = count;
        best = work.order;
    }
    work.order = best;
    work.index();
}

/// Orders one layer by the mean position of the neighbours of each item.
fn sortLayer(
    /// The items.
    work: *Work,
    /// The layer.
    rank: usize,
    /// `true` to look at the layer above.
    is_down: bool,
) void {
    const items = work.layer(rank);
    var keys: [items_max]f32 = undefined;
    for (items) |item| {
        var sum: f32 = 0;
        var count: f32 = 0;
        for (work.links[0..work.link_count]) |link| {
            const own = if (is_down) link.lower else link.upper;
            if (own != item) continue;
            sum += @floatFromInt(work.position[if (is_down) link.upper else link.lower]);
            count += 1;
        }
        keys[item] = if (count == 0) @floatFromInt(work.position[item]) else sum / count;
    }
    std.mem.sort(u16, items, @as([]const f32, &keys), lessKey);
    for (items, 0..) |item, at| work.position[item] = @intCast(at);
}

/// Compares two items by their keys.
fn lessKey(
    /// The key of each item.
    keys: []const f32,
    /// The first item.
    a: u16,
    /// The second item.
    b: u16,
) bool {
    return keys[a] < keys[b];
}

/// Counts the pairs of parts that cross.
fn crossings(
    /// The items.
    work: *const Work,
) usize {
    var count: usize = 0;
    const links = work.links[0..work.link_count];
    for (links, 0..) |a, at| {
        for (links[at + 1 ..]) |b| {
            if (work.rank[a.upper] != work.rank[b.upper]) continue;
            const above = @as(i32, work.position[a.upper]) - work.position[b.upper];
            const below = @as(i32, work.position[a.lower]) - work.position[b.lower];
            count += @intFromBool(above * below < 0);
        }
    }

    return count;
}

/// Gives the least distance between the centres of two neighbours of a layer.
fn distance(
    /// The items.
    work: *const Work,
    /// The first item.
    first: u16,
    /// The item after it.
    second: u16,
    /// The space between two nodes.
    gap: i32,
) i32 {
    const both_are_edges = first >= work.node_count and second >= work.node_count;
    const space = if (both_are_edges) 1 else gap;
    const half = work.size[first] - @divFloor(work.size[first], 2);

    return half + space + @divFloor(work.size[second], 2);
}

/// Gives each item a centre: first side by side, and then near the middle of its
/// neighbours.
fn placeAcross(
    /// The items.
    work: *Work,
    /// The space between two nodes.
    gap: i32,
) void {
    for (0..work.rank_count) |rank| {
        var at: i32 = 0;
        const items = work.layer(rank);
        for (items, 0..) |item, index| {
            at += if (index == 0) @divFloor(work.size[item], 2) else distance(work, items[index - 1], item, gap);
            work.centre[item] = at;
        }
    }
    // The last pass goes up, so a node is in the middle above its children.
    for (0..passes) |pass| {
        const is_down = pass % 2 == 0;
        for (1..@max(work.rank_count, 1)) |step| {
            settle(work, if (is_down) step else work.rank_count - 1 - step, is_down, gap);
        }
    }
}

/// Items of a layer that touch each other and move together.
const Block = struct {
    /// The sum of the wanted starts, times their weights.
    sum: i64,
    /// The sum of the weights.
    weight: i64,
    /// The number of items.
    len: usize,

    /// Gives the best start for the block, to the nearest cell.
    fn start(
        /// The block.
        block: Block,
    ) i64 {
        return @divFloor(2 * block.sum + block.weight, 2 * block.weight);
    }
};

/// Moves the items of a layer near the middle of their neighbours, with the order
/// and the spaces kept. It finds the places with the least sum of squared moves.
fn settle(
    /// The items.
    work: *Work,
    /// The layer.
    rank: usize,
    /// `true` to look at the layer above.
    is_down: bool,
    /// The space between two nodes.
    gap: i32,
) void {
    const items = work.layer(rank);
    var blocks: [items_max]Block = undefined;
    var count: usize = 0;
    var offset: i64 = 0;
    for (items, 0..) |item, index| {
        if (index > 0) offset += distance(work, items[index - 1], item, gap);
        const wanted = middle(work, item, is_down);
        // A long edge pulls more, so that its line is straight.
        const weight: i64 = if (item >= work.node_count) 4 else 1;
        const pull: i64 = if (wanted == null) 1 else weight * 16;
        var block: Block = .{ .sum = ((wanted orelse work.centre[item]) - offset) * pull, .weight = pull, .len = 1 };
        while (count > 0 and blocks[count - 1].start() >= block.start()) : (count -= 1) {
            const last = blocks[count - 1];
            block = .{ .sum = block.sum + last.sum, .weight = block.weight + last.weight, .len = block.len + last.len };
        }
        blocks[count] = block;
        count += 1;
    }

    var index: usize = 0;
    offset = 0;
    for (blocks[0..count]) |block| {
        for (0..block.len) |_| {
            if (index > 0) offset += distance(work, items[index - 1], items[index], gap);
            work.centre[items[index]] = @intCast(block.start() + offset);
            index += 1;
        }
    }
}

/// Gives the middle of the neighbours of an item, or `null` with none.
fn middle(
    /// The items.
    work: *const Work,
    /// The item.
    item: u16,
    /// `true` to look at the layer above.
    is_down: bool,
) ?i32 {
    var centres: [64]i32 = undefined;
    var count: usize = 0;
    for (work.links[0..work.link_count]) |link| {
        const own = if (is_down) link.lower else link.upper;
        if (own != item or count == centres.len) continue;
        centres[count] = work.centre[if (is_down) link.upper else link.lower];
        count += 1;
    }
    if (count == 0) return null;
    std.mem.sort(i32, centres[0..count], {}, std.sort.asc(i32));

    return @divFloor(centres[(count - 1) / 2] + centres[count / 2], 2);
}

/// Gives each node its cells: the layers one after the other, and across them the
/// centres, from 0. The nodes of a layer get the same thickness.
fn placeNodes(
    /// The items.
    work: *Work,
    /// The nodes and edges.
    graph: Graph,
    /// Gets the positions.
    places: []Place,
    /// The direction and the spaces.
    options: LayoutOptions,
) void {
    const is_down = options.direction == .top_down;
    var least: i32 = std.math.maxInt(i32);
    for (work.centre[0..work.len], work.size[0..work.len]) |centre, size| {
        least = @min(least, centre - @divFloor(size, 2));
    }

    var main: i32 = 0;
    for (0..work.rank_count) |rank| {
        var thickness: u16 = 0;
        for (places, work.rank[0..places.len]) |place, other| {
            if (other == rank) thickness = @max(thickness, if (is_down) place.height else place.width);
        }
        for (places, 0..) |*place, node| {
            if (work.rank[node] != rank) continue;
            const across = work.centre[node] - @divFloor(work.size[node], 2) - least;
            place.column = if (is_down) across else main;
            place.row = if (is_down) main else across;
            if (is_down) place.height = thickness else place.width = thickness;
        }
        main += thickness + rankGap(work, graph, rank, options);
    }
}

/// Gives the space after a layer, which holds the labels of the edges that cross it.
fn rankGap(
    /// The items.
    work: *const Work,
    /// The nodes and edges.
    graph: Graph,
    /// The layer.
    rank: usize,
    /// The direction and the spaces.
    options: LayoutOptions,
) i32 {
    const is_down = options.direction == .top_down;
    var label: i32 = 0;
    for (graph.edges) |edge| {
        // The label is beside the arrow head, just before the layer of `to`.
        if (edge.label.len == 0 or work.rank[edge.to] != rank + 1) continue;
        label = @max(label, text_module.sizeOf(edge.label).width);
    }
    const usual: u8 = if (is_down) 3 else 6;
    const base: i32 = @max(options.rank_gap orelse usual, 3);
    if (label == 0) return base;

    return if (is_down) base + 1 else @max(base, label + 6);
}
