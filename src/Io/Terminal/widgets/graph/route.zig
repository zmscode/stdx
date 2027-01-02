//! The line of one edge: from the end of a node, with right angles, around other
//! nodes, to the start of a node. It works in "flow cells": `u` is across the
//! flow and `v` is along it, so the two directions share the code.

const std = @import("std");
const graph_module = @import("graph.zig");
const Direction = @import("layout.zig").Direction;

// docs:context var places: [2]@import("graph.zig").Place = undefined;

const Place = graph_module.Place;

/// The largest position that a line can reach. Places outside it are moved in.
pub const limit = 1 << 20;
/// How far to each side a line looks for a free path.
const lanes_max = 512;

/// A cell in flow cells.
///
/// ```zig
/// // 4 cells across the flow and 2 cells along it.
/// const corner: Point = .{ .u = 4, .v = 2 };
/// ```
pub const Point = struct {
    /// Across the flow.
    u: i32,
    /// Along the flow.
    v: i32,
};

/// A node in flow cells.
const Box = struct {
    /// The first cell across.
    u: i32,
    /// The first cell along.
    v: i32,
    /// The size across.
    w: i32,
    /// The size along.
    h: i32,

    /// Gives the cells of a place.
    fn of(
        /// The place of a node.
        place: Place,
        /// The direction of the flow.
        direction: Direction,
    ) Box {
        const column = std.math.clamp(place.column, -limit, limit);
        const row = std.math.clamp(place.row, -limit, limit);

        return switch (direction) {
            .top_down => .{ .u = column, .v = row, .w = place.width, .h = place.height },
            .left_right => .{ .u = row, .v = column, .w = place.height, .h = place.width },
        };
    }
};

/// The corners of one line, from its first cell to the cell of the arrow head.
///
/// ```zig
/// // The first corner is the start, and the last one is the arrow head.
/// const line = find(&places, 0, 1, .top_down);
/// const head = line.points[line.len - 1];
/// ```
pub const Route = struct {
    /// The corners, with equal `u` or equal `v` for each pair of neighbours.
    points: [6]Point = undefined,
    /// The number of corners.
    len: usize = 0,

    /// Makes a route from its corners.
    fn of(
        /// At most 6 corners.
        points: []const Point,
    ) Route {
        var route: Route = .{ .len = points.len };
        @memcpy(route.points[0..points.len], points);

        return route;
    }
};

/// Finds the line from one node to another.
///
/// ```zig
/// // The line from node 0 to node 1, as corners.
/// const line = find(&places, 0, 1, .top_down);
/// for (line.points[0..line.len]) |corner| try writer.print("{d},{d} ", .{ corner.u, corner.v });
/// ```
pub fn find(
    /// The places of all nodes, which the line avoids.
    places: []const Place,
    /// The index of the start node.
    from: usize,
    /// The index of the end node.
    to: usize,
    /// The direction of the flow.
    direction: Direction,
) Route {
    const source: Box = .of(places[from], direction);
    const target: Box = .of(places[to], direction);
    const exit: Point = .{ .u = source.u + @divFloor(source.w, 2), .v = source.v + source.h };
    const entry: Point = .{ .u = target.u + @divFloor(target.w, 2), .v = target.v - 1 };
    const search: Search = .{ .places = places, .direction = direction };
    if (entry.v < exit.v) {
        if (from != to) return search.beside(source, target);
        return search.around(source, target, exit, entry);
    }

    // Turn near the start, so that the lines from one node share a branch.
    const early = @min(exit.v + 1, entry.v);
    const late = @max(entry.v - 1, exit.v);
    for ([_]i32{ early, late }) |turn| {
        if (!search.isFree(exit.u, exit.v, turn) or !search.isFree(entry.u, turn, entry.v)) continue;
        return .of(&.{ exit, .{ .u = exit.u, .v = turn }, .{ .u = entry.u, .v = turn }, entry });
    }
    const lane = search.lane(entry.u, early, late);

    return .of(&.{
        exit,
        .{ .u = exit.u, .v = early },
        .{ .u = lane, .v = early },
        .{ .u = lane, .v = late },
        .{ .u = entry.u, .v = late },
        entry,
    });
}

/// The nodes that a line must not cross.
const Search = struct {
    /// The places of all nodes.
    places: []const Place,
    /// The direction of the flow.
    direction: Direction,

    /// Gives the line to a node that is not further along: out to a free lane
    /// beside the nodes, back, and in from the start.
    fn around(
        /// The nodes.
        search: Search,
        /// The start node.
        source: Box,
        /// The end node.
        target: Box,
        /// The first cell.
        exit: Point,
        /// The cell of the arrow head.
        entry: Point,
    ) Route {
        const before = entry.v - 1;
        const past = @max(source.u + source.w, target.u + target.w) + 1;
        const lane_u = search.lane(past, @min(before, exit.v), @max(before, exit.v));

        return .of(&.{
            exit,
            .{ .u = lane_u, .v = exit.v },
            .{ .u = lane_u, .v = before },
            .{ .u = entry.u, .v = before },
            entry,
        });
    }

    /// Gives the line to a node that is not further along: from the side of the
    /// start, along a free lane, into the side of the end.
    fn beside(
        /// The nodes.
        search: Search,
        /// The start node.
        source: Box,
        /// The end node.
        target: Box,
    ) Route {
        const exit: Point = .{ .u = source.u + source.w, .v = source.v + @divFloor(source.h, 2) };
        const entry: Point = .{ .u = target.u + target.w, .v = target.v + @divFloor(target.h, 2) };
        const wanted = @max(exit.u, entry.u) + 2;
        const lane_u = search.lane(wanted, @min(exit.v, entry.v), @max(exit.v, entry.v));

        return .of(&.{
            exit,
            .{ .u = lane_u, .v = exit.v },
            .{ .u = lane_u, .v = entry.v },
            entry,
        });
    }

    /// Finds the free column or row nearest to `wanted`, for the cells from
    /// `first` to `last`.
    fn lane(
        /// The nodes.
        search: Search,
        /// The best place across.
        wanted: i32,
        /// The first cell along.
        first: i32,
        /// The last cell along.
        last: i32,
    ) i32 {
        for (0..lanes_max) |step| {
            const offset: i32 = @intCast(step);
            if (search.isFree(wanted + offset, first, last)) return wanted + offset;
            if (search.isFree(wanted - offset, first, last)) return wanted - offset;
        }

        return wanted;
    }

    /// Tells if no node is at `u` between two cells along the flow.
    fn isFree(
        /// The nodes.
        search: Search,
        /// The place across.
        u: i32,
        /// The first cell along.
        first: i32,
        /// The last cell along.
        last: i32,
    ) bool {
        // Columns need a space beside a node. Lines can touch in rows.
        const space: i32 = if (search.direction == .top_down) 1 else 0;
        for (search.places) |place| {
            const box: Box = .of(place, search.direction);
            const is_across = u >= box.u - space and u < box.u + box.w + space;
            if (is_across and last >= box.v and first < box.v + box.h) return false;
        }

        return true;
    }
};
