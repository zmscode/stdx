//! The cells of one screen of an `Emulator`, and the moves of lines and
//! characters in it. A wide character takes two cells, and no operation leaves one
//! half of it.
//!
//! ```zig
//! var grid: Grid = try .init(gpa, .{ .rows = 24, .columns = 80 });
//! defer grid.deinit(gpa);
//! grid.scrollUp(0, 23, 1, .empty);
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const Size = @import("../../terminal.zig").Size;
const Cell = @import("../../screen/cell.zig").Cell;

// docs:context var size: @import("../../terminal.zig").Size = undefined;
// docs:context var line: []@import("../../screen/cell.zig").Cell = undefined;
// docs:context var grid: @import("Grid.zig") = undefined;

/// This file is the type itself.
const Grid = @This();

/// The rows and columns.
size: Size,
/// The cells, one row after the other.
cells: []Cell,

/// Makes a grid of empty cells.
///
/// ```zig
/// var grid: Grid = try .init(gpa, size);
/// ```
///
/// Returns the grid. Call `deinit` to free it.
///
/// Errors:
/// - `error.OutOfMemory`: no memory for the cells.
pub fn init(
    /// Owns the cells.
    gpa: Allocator,
    /// The rows and columns, at least 1 each.
    size: Size,
) Allocator.Error!Grid {
    const cells = try gpa.alloc(Cell, @as(usize, size.rows) * size.columns);
    @memset(cells, .empty);

    return .{ .size = size, .cells = cells };
}

/// Frees the cells.
///
/// ```zig
/// grid.deinit(gpa);
/// ```
pub fn deinit(
    /// The grid. Do not use it after this call.
    grid: *Grid,
    /// The allocator of `init`.
    gpa: Allocator,
) void {
    gpa.free(grid.cells);
}

/// Gives the cells of one row.
///
/// ```zig
/// for (grid.row(0)) |*cell| _ = cell.bytes();
/// ```
///
/// Returns the row, which is part of the grid.
pub fn row(
    /// The grid.
    grid: *const Grid,
    /// The row, from 0. It must be in the grid.
    index: usize,
) []Cell {
    return grid.cells[index * grid.size.columns ..][0..grid.size.columns];
}

/// Makes the cells `from` to `to` of a row into `blank`. A wide character that
/// crosses an end goes as a whole.
///
/// ```zig
/// grid.erase(0, 4, grid.size.columns, .empty);
/// ```
pub fn erase(
    /// The grid.
    grid: *Grid,
    /// The row.
    index: usize,
    /// The first column.
    from: usize,
    /// The column after the last one. It is cut to the row.
    to: usize,
    /// The new cell, of width 1.
    blank: Cell,
) void {
    const line = grid.row(index);
    const end = @min(to, line.len);
    if (from >= end) return;
    splitWide(line, from);
    splitWide(line, end);
    @memset(line[from..end], blank);
}

/// Removes the wide character that starts before `column` and ends at it.
///
/// ```zig
/// Grid.splitWide(line, 5);
/// ```
pub fn splitWide(
    /// The cells of one row.
    line: []Cell,
    /// The column that a change starts or ends at. All values are permitted.
    column: usize,
) void {
    if (column == 0 or column >= line.len or line[column].shape.width != 0) return;
    for (line[column - 1 ..][0..2]) |*cell| {
        cell.text = @splat(0);
        cell.text[0] = ' ';
        cell.shape = .{ .len = 1, .width = 1 };
    }
}

/// Moves the rows `top` to `bottom` up. The rows that come in at the bottom are
/// `blank`.
///
/// ```zig
/// grid.scrollUp(0, grid.size.rows - 1, 1, .empty);
/// ```
pub fn scrollUp(
    /// The grid.
    grid: *Grid,
    /// The first row.
    top: usize,
    /// The last row, at or after `top`.
    bottom: usize,
    /// The number of rows. It is cut to the region.
    count: usize,
    /// The new cells.
    blank: Cell,
) void {
    const width: usize = grid.size.columns;
    const rows = bottom - top + 1;
    const moved = @min(count, rows);
    const region = grid.cells[top * width ..][0 .. rows * width];
    @memmove(region[0 .. (rows - moved) * width], region[moved * width ..]);
    @memset(region[(rows - moved) * width ..], blank);
}

/// Moves the rows `top` to `bottom` down. The rows that come in at the top are
/// `blank`.
///
/// ```zig
/// grid.scrollDown(2, 10, 1, .empty);
/// ```
pub fn scrollDown(
    /// The grid.
    grid: *Grid,
    /// The first row.
    top: usize,
    /// The last row, at or after `top`.
    bottom: usize,
    /// The number of rows. It is cut to the region.
    count: usize,
    /// The new cells.
    blank: Cell,
) void {
    const width: usize = grid.size.columns;
    const rows = bottom - top + 1;
    const moved = @min(count, rows);
    const region = grid.cells[top * width ..][0 .. rows * width];
    @memmove(region[moved * width ..], region[0 .. (rows - moved) * width]);
    @memset(region[0 .. moved * width], blank);
}

/// Puts `count` blank cells at a column, and moves the cells after it to the right.
/// The cells that leave the row are lost.
///
/// ```zig
/// grid.insertCells(0, 3, 2, .empty);
/// ```
pub fn insertCells(
    /// The grid.
    grid: *Grid,
    /// The row.
    index: usize,
    /// The column, in the row.
    column: usize,
    /// The number of cells.
    count: usize,
    /// The new cells.
    blank: Cell,
) void {
    const line = grid.row(index);
    const moved = @min(count, line.len - column);
    splitWide(line, column);
    splitWide(line, line.len - moved);
    @memmove(line[column + moved ..], line[column .. line.len - moved]);
    @memset(line[column..][0..moved], blank);
}

/// Removes `count` cells at a column, and moves the cells after them to the left.
/// Blank cells come in at the right end.
///
/// ```zig
/// grid.deleteCells(0, 3, 2, .empty);
/// ```
pub fn deleteCells(
    /// The grid.
    grid: *Grid,
    /// The row.
    index: usize,
    /// The column, in the row.
    column: usize,
    /// The number of cells.
    count: usize,
    /// The new cells.
    blank: Cell,
) void {
    const line = grid.row(index);
    const moved = @min(count, line.len - column);
    splitWide(line, column);
    splitWide(line, column + moved);
    @memmove(line[column .. line.len - moved], line[column + moved ..]);
    @memset(line[line.len - moved ..], blank);
}
