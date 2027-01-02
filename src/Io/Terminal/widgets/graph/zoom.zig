//! The zoom levels of a graph. A terminal cannot make a character smaller. A level
//! thus moves the nodes nearer, makes the boxes smaller and shows less in them.

const std = @import("std");
const graph_module = @import("graph.zig");

// docs:context var view: @import("View.zig") = undefined;
// docs:context var places: [2]@import("graph.zig").Place = undefined;

const Place = graph_module.Place;

/// How far the view of a graph is from it.
///
/// ```zig
/// var view: stdx.Io.Terminal.graph.View = .{ .zoom = .half };
/// ```
pub const Zoom = enum {
    /// Each cell of the graph is one cell of the screen. Nodes show all their text.
    full,
    /// Nodes are nearer to each other and a little smaller, with their outline.
    near,
    /// Nodes are solid bars with their first line.
    half,
    /// About a third. Nodes are solid bars with no text, for an overview.
    far,

    /// Gives the scale of the columns, such as for a status line.
    ///
    /// ```zig
    /// const label = view.zoom.percent(); // 100
    /// ```
    ///
    /// Returns the percentage.
    pub fn percent(
        /// The level.
        zoom: Zoom,
    ) u8 {
        return switch (zoom) {
            .full => 100,
            .near => 80,
            .half => 60,
            .far => 30,
        };
    }

    /// Gives the scale of the rows. It is larger than that of the columns at a
    /// small level, so that lines keep room between two layers.
    fn rowPercent(
        /// The level.
        zoom: Zoom,
    ) u8 {
        return switch (zoom) {
            .full => 100,
            .near => 75,
            .half => 55,
            .far => 45,
        };
    }

    /// Gives the next level nearer to the graph.
    ///
    /// ```zig
    /// view.zoom = view.zoom.in();
    /// ```
    ///
    /// Returns the level, which is `full` at `full`.
    pub fn in(
        /// The level.
        zoom: Zoom,
    ) Zoom {
        return switch (zoom) {
            .full, .near => .full,
            .half => .near,
            .far => .half,
        };
    }

    /// Gives the next level farther from the graph.
    ///
    /// ```zig
    /// view.zoom = view.zoom.out();
    /// ```
    ///
    /// Returns the level, which is `far` at `far`.
    pub fn out(
        /// The level.
        zoom: Zoom,
    ) Zoom {
        return switch (zoom) {
            .full => .near,
            .near => .half,
            .half, .far => .far,
        };
    }

    /// Gives the width of a node at this level. A small node keeps most of its
    /// width, so that its text stays whole.
    fn widthOf(
        /// The level, not `full`.
        zoom: Zoom,
        /// The cells of the node.
        width: u16,
    ) u16 {
        const scaled: u16 = @intCast(@as(u32, width) * zoom.percent() / 100);
        const wide = switch (zoom) {
            .full => width,
            .near => @max(scaled, @min(width -| 2, 17)),
            .half => @max(scaled, @min(width -| 2, 11)),
            .far => @max(scaled, 3),
        };

        // An odd width has a centre cell.
        return wide | 1;
    }

    /// Gives the rectangle of a node at this level. The middle of the top stays in
    /// its relation to other nodes, so that straight lines stay straight.
    ///
    /// ```zig
    /// const small = stdx.Io.Terminal.graph.Zoom.half.apply(places[0]);
    /// ```
    ///
    /// Returns the place in cells of the zoomed graph. `full` returns `place`.
    pub fn apply(
        /// The level.
        zoom: Zoom,
        /// The place of a node, in cells of the graph.
        place: Place,
    ) Place {
        if (zoom == .full or place.width == 0) return place;
        const across: u32 = zoom.percent();
        const down: u32 = zoom.rowPercent();
        const high: u32 = @as(u32, place.height) * down / 100;
        const height: u16 = switch (zoom) {
            .full, .near => @intCast(@min(@max(high, 3), place.height)),
            // Always a bar, so that all nodes of a level look the same.
            .half => if (place.height <= 4) 1 else 2,
            .far => 1,
        };
        const width = zoom.widthOf(place.width);
        const middle = @as(i64, place.column) + place.width / 2;

        return .{
            .column = std.math.lossyCast(i32, @divFloor(middle * across + 50, 100) - width / 2),
            .row = std.math.lossyCast(i32, @divFloor(@as(i64, place.row) * down + 50, 100)),
            .width = width,
            .height = height,
        };
    }

    /// Gives the cells of the graph for a move on the screen.
    ///
    /// ```zig
    /// const moved = view.zoom.unscale(3, 1);
    /// ```
    ///
    /// Returns the columns and the rows.
    pub fn unscale(
        /// The level.
        zoom: Zoom,
        /// Columns of the screen.
        columns: i32,
        /// Rows of the screen.
        rows: i32,
    ) [2]i32 {
        const across: i64 = zoom.percent();
        const down: i64 = zoom.rowPercent();

        return .{
            std.math.lossyCast(i32, @divFloor(@as(i64, columns) * 100 + @divTrunc(across, 2), across)),
            std.math.lossyCast(i32, @divFloor(@as(i64, rows) * 100 + @divTrunc(down, 2), down)),
        };
    }

    /// Gives the zoomed cell that shows a cell of the graph, such as to keep the
    /// cell below the pointer in place during a change of level.
    ///
    /// ```zig
    /// const at = stdx.Io.Terminal.graph.Zoom.half.point(40, 10);
    /// ```
    ///
    /// Returns the column and the row.
    pub fn point(
        /// The level.
        zoom: Zoom,
        /// A column of the graph.
        column: i32,
        /// A row of the graph.
        row: i32,
    ) [2]i32 {
        const across: i64 = zoom.percent();
        const down: i64 = zoom.rowPercent();

        return .{
            std.math.lossyCast(i32, @divFloor(@as(i64, column) * across + 50, 100)),
            std.math.lossyCast(i32, @divFloor(@as(i64, row) * down + 50, 100)),
        };
    }

    /// Writes the zoomed place of each node into `buffer`.
    ///
    /// ```zig
    /// var buffer: [stdx.Io.Terminal.graph.nodes_max]stdx.Io.Terminal.graph.Place = undefined;
    /// const small = view.zoom.applyAll(&places, &buffer);
    /// ```
    ///
    /// Returns the part of `buffer` that it filled, at most `nodes_max` places.
    pub fn applyAll(
        /// The level.
        zoom: Zoom,
        /// The places in cells of the graph.
        places: []const Place,
        /// Gets the zoomed places.
        buffer: *[graph_module.nodes_max]Place,
    ) []const Place {
        const count = @min(places.len, buffer.len);
        for (places[0..count], buffer[0..count]) |place, *shown| shown.* = zoom.apply(place);

        return buffer[0..count];
    }
};
