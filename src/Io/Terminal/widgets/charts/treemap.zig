//! A treemap: a region in coloured tiles, where the area of each tile shows the
//! value of its item. An item can hold smaller items, such as the files of a
//! folder.
//!
//! ```zig
//! stdx.Io.Terminal.draw.writeTreemap(area, &.{
//!     .{ .label = "src", .value = 70, .colour = .{ .r = 90, .g = 140, .b = 230 } },
//!     .{ .label = "docs", .value = 30, .colour = .{ .r = 220, .g = 130, .b = 90 } },
//! }, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const safe = @import("../text/safe.zig");
const Canvas = @import("../canvas.zig").Canvas;

const Style = terminal_module.Style;
const Rgb = terminal_module.Rgb;
const Size = terminal_module.Size;
const Position = terminal_module.Position;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var items: []const stdx.Io.Terminal.draw.TreemapItem = undefined;
// docs:context var size: stdx.Io.Terminal.Size = undefined;
// docs:context var cell: stdx.Io.Terminal.Position = undefined;
// docs:context var selected: usize = undefined;

/// The most items of one level. More fail an assertion.
pub const treemap_items_max = 64;

/// The most levels that show.
const depth_max = 4;

/// One tile of a treemap.
///
/// ```zig
/// const item: stdx.Io.Terminal.draw.TreemapItem = .{ .label = "heap", .value = 512, .colour = .white };
/// ```
pub const TreemapItem = struct {
    /// The name of the tile.
    label: []const u8,
    /// Decides the area. A value of 0 or less, or NaN, gets no tile.
    value: f64,
    /// Behind the tile. The text is black or white, as the colour needs.
    colour: Rgb,
    /// A second line, such as the size as text.
    detail: []const u8 = "",
    /// The items inside this one. They show when the tile has room.
    children: []const TreemapItem = &.{},
};

/// The place of one tile, from the corner of the map.
///
/// ```zig
/// var tiles: [2]stdx.Io.Terminal.draw.TreemapTile = undefined;
/// ```
pub const TreemapTile = struct {
    /// The top left cell.
    position: Position = .{},
    /// The rows and columns. Both are 0 for an item with no tile.
    size: Size = .{ .rows = 0, .columns = 0 },
};

/// How a treemap looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.draw.TreemapOptions = .{ .depth = 1, .selected = 0 };
/// ```
pub const TreemapOptions = struct {
    /// The levels that show, from 1 to 4.
    depth: u8 = 2,
    /// The tile of the first level that stands out.
    selected: ?usize = null,
};

/// Gives the value of an item, or 0 when it gets no tile.
fn weight(
    /// The item.
    item: TreemapItem,
) f64 {
    return if (item.value > 0 and std.math.isFinite(item.value)) item.value else 0;
}

/// Finds the end of the first half of the items by value.
fn halfway(
    /// At least 2 items with a sum above 0.
    items: []const TreemapItem,
) struct { usize, f64, f64 } {
    var total: f64 = 0;
    for (items) |item| total += weight(item);
    var before: f64 = weight(items[0]);
    var count: usize = 1;
    // The next item goes to the first half while that brings it nearer to half.
    while (count < items.len - 1) : (count += 1) {
        const with = before + weight(items[count]);
        if (@abs(with - total / 2) > @abs(before - total / 2)) break;
        before = with;
    }

    return .{ count, before, total };
}

/// Cuts a tile in two across its longer side, and places each half. A cell is
/// about two times as high as it is wide.
fn place(
    /// The items of this part.
    items: []const TreemapItem,
    /// Their part of the map.
    tile: TreemapTile,
    /// Gets one tile for each item.
    tiles: []TreemapTile,
) void {
    if (items.len == 1) {
        tiles[0] = if (weight(items[0]) > 0) tile else .{};
        return;
    }
    const count, const before, const total = halfway(items);
    const across = tile.size.columns >= @as(u32, tile.size.rows) * 2;
    const length = if (across) tile.size.columns else tile.size.rows;
    const part = if (total > 0) before / total else 0;
    var first: u16 = @intFromFloat(@round(part * @as(f64, @floatFromInt(length))));
    // Each half with a value keeps at least one line, when there is room.
    if (length >= 2) first = std.math.clamp(first, @intFromBool(before > 0), length - @intFromBool(total > before));
    var one = tile;
    var two = tile;
    if (across) {
        one.size.columns = first;
        two.size.columns = length - first;
        two.position.column += first;
    } else {
        one.size.rows = first;
        two.size.rows = length - first;
        two.position.row += first;
    }
    place(items[0..count], one, tiles[0..count]);
    place(items[count..], two, tiles[count..]);
}

/// Places the tiles of one level, without drawing. Items come in their order, so
/// sort them by value first for tiles that are nearer to squares.
///
/// ```zig
/// var tiles: [2]stdx.Io.Terminal.draw.TreemapTile = undefined;
/// stdx.Io.Terminal.draw.layoutTreemap(items, .{ .rows = 10, .columns = 40 }, &tiles);
/// ```
///
/// Asserts that there are at most `treemap_items_max` items, and that `tiles` has
/// one place for each.
pub fn layoutTreemap(
    /// The items of the level.
    items: []const TreemapItem,
    /// The size of the map.
    size: Size,
    /// Gets the place of each item.
    tiles: []TreemapTile,
) void {
    std.debug.assert(items.len <= treemap_items_max and tiles.len >= items.len);
    if (items.len == 0) return;
    place(items, .{ .size = size }, tiles[0..items.len]);
}

/// Finds the item of the first level at a cell, such as the cell of a click.
///
/// ```zig
/// if (stdx.Io.Terminal.draw.treemapAt(items, size, cell)) |index| selected = index;
/// ```
///
/// Returns the index, or `null` when no tile has the cell.
pub fn treemapAt(
    /// The items, as for `writeTreemap`.
    items: []const TreemapItem,
    /// The size of the map.
    size: Size,
    /// A cell from the corner of the map.
    position: Position,
) ?usize {
    var tiles: [treemap_items_max]TreemapTile = undefined;
    layoutTreemap(items, size, &tiles);
    for (tiles[0..items.len], 0..) |tile, index| {
        if (position.row >= tile.position.row and position.row - tile.position.row < tile.size.rows and
            position.column >= tile.position.column and
            position.column - tile.position.column < tile.size.columns) return index;
    }

    return null;
}

/// Draws a treemap that fills a region. A label shows when its tile has room.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeTreemap(area, items, .{ .depth = 2 });
/// ```
///
/// Asserts that each level has at most `treemap_items_max` items.
pub fn writeTreemap(
    /// Where it goes.
    area: Region,
    /// The items of the first level.
    items: []const TreemapItem,
    /// The levels and the selected tile.
    options: TreemapOptions,
) void {
    writeLevel(area, items, options.selected, std.math.clamp(options.depth, 1, depth_max) - 1);
}

/// Draws the tiles of one level.
fn writeLevel(
    /// The space of the level.
    area: Region,
    /// Its items.
    items: []const TreemapItem,
    /// The tile that stands out.
    selected: ?usize,
    /// The levels below this one that show.
    below: u8,
) void {
    var tiles: [treemap_items_max]TreemapTile = undefined;
    layoutTreemap(items, .{ .rows = area.rows, .columns = area.columns }, &tiles);
    for (items, tiles[0..items.len], 0..) |item, tile, index| {
        if (tile.size.rows == 0 or tile.size.columns == 0) continue;
        const part = area.sub(tile.position, tile.size);
        const is_selected = selected == index;
        const colour = if (is_selected) Rgb.mix(item.colour, .white, 0.35) else item.colour;
        writeTile(part, item, colour, is_selected, below);
    }
}

/// Draws one tile: its colour, its left edge, its text and its items.
fn writeTile(
    /// The tile.
    area: Region,
    /// Its item.
    item: TreemapItem,
    /// Its colour.
    colour: Rgb,
    /// Makes the label heavy.
    is_selected: bool,
    /// The levels below this one that show.
    below: u8,
) void {
    const text: Rgb = if (Rgb.black.contrast(colour) >= Rgb.white.contrast(colour)) .black else .white;
    const style: Style = .{ .foreground = .{ .rgb = text }, .background = .{ .rgb = colour }, .bold = is_selected };
    area.fill(" ", style);
    // A dark line parts a tile from the one at its left.
    var edge = style;
    edge.foreground = .{ .rgb = .mix(colour, .black, 0.45) };
    if (area.columns > 2) area.sub(.{}, .{ .rows = area.rows, .columns = 1 }).fill("▏", edge);
    const inside = area.sub(.{ .column = 1 }, .{ .rows = area.rows, .columns = area.columns -| 2 });
    var bold = style;
    bold.bold = true;
    writeText(inside.row(0), item.label, bold);
    const has_children = below > 0 and item.children.len > 0 and area.rows >= 4 and area.columns >= 12;
    if (has_children) {
        const rest = area.sub(.{ .row = 1, .column = 1 }, .{ .rows = area.rows - 2, .columns = area.columns - 2 });
        writeLevel(rest, item.children, null, below - 1);
    } else if (area.rows > 1) {
        writeText(inside.row(1), item.detail, style);
    }
}

/// Writes one line of text of a tile. Text that does not fit ends with `…`, and a
/// tile of less than 2 cells stays empty.
fn writeText(
    /// The line.
    line: Region,
    /// Any bytes.
    text: []const u8,
    /// How it looks.
    style: Style,
) void {
    if (line.columns < 2) return;
    var canvas: Canvas = .of(line);
    // A region has no errors.
    _ = safe.writeCut(&canvas, text, line.columns, style, .{}) catch unreachable;
}
