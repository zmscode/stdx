//! A grid of equal tiles, and a panel with a border and a title, for a dashboard.
//!
//! ```zig
//! const draw = stdx.Io.Terminal.draw;
//! const tiles = draw.grid(2, 3, area);
//! draw.writeStat(draw.panel(tiles[0][0], .{ .title = "Traffic" }), .{ .label = "requests/s", .value = "12" });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const box_module = @import("../layout/box.zig");
const Length = @import("../../../../math/layout.zig").Length;

const Style = terminal_module.Style;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var tile: stdx.Io.Terminal.Region = undefined;

/// Divides a region into rows and columns of equal size. The first tiles get the
/// cells that do not divide.
///
/// ```zig
/// const top, const bottom = stdx.Io.Terminal.draw.grid(2, 3, area);
/// top[0].print("requests", .{});
/// bottom[2].print("errors", .{});
/// ```
///
/// Returns the tiles, as `tiles[row][column]`.
pub fn grid(
    /// The number of rows of tiles.
    comptime rows: usize,
    /// The number of columns of tiles.
    comptime columns: usize,
    /// The whole space.
    area: Region,
) [rows][columns]Region {
    const down: [rows]Length = @splat(.fill);
    const across: [columns]Length = @splat(.fill);
    var tiles: [rows][columns]Region = undefined;
    for (area.splitRows(down), &tiles) |line, *row| row.* = line.splitColumns(across);

    return tiles;
}

/// How `panel` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.draw.PanelOptions = .{ .title = "CPU", .style = .{ .foreground = .{ .basic = .cyan } } };
/// ```
pub const PanelOptions = struct {
    /// Text in the top line, or `""`.
    title: []const u8 = "",
    /// Uses ASCII characters only.
    ascii: bool = false,
    /// How the border looks.
    style: Style = .{ .dim = true },
    /// How the title looks.
    title_style: Style = .{ .bold = true },
};

/// Writes a border around a region, and gives the space inside it.
///
/// ```zig
/// const inner = stdx.Io.Terminal.draw.panel(tile, .{ .title = "Memory" });
/// ```
///
/// Returns the region inside the border, with one empty column at each side. An
/// area with less than 2 rows or 4 columns gets no border, and comes back whole.
pub fn panel(
    /// The whole panel.
    area: Region,
    /// The title and the styles.
    options: PanelOptions,
) Region {
    if (area.rows < 2 or area.columns < 4) return area;
    // A region has no errors.
    box_module.writeBox(area, &.{}, .{
        .title = options.title,
        .width = area.columns,
        .height = area.rows,
        .line = if (options.ascii) .ascii else .rounded,
        .style = options.style,
        .title_style = options.title_style,
    }) catch unreachable;

    return area.sub(.{ .row = 1, .column = 2 }, .{ .rows = area.rows - 2, .columns = area.columns - 4 });
}
