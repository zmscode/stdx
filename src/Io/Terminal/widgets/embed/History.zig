//! The rows that went off the top of an `Emulator`, in a ring. The oldest row goes
//! away when the ring is full.
//!
//! ```zig
//! var history: History = try .init(gpa, 1000);
//! defer history.deinit(gpa);
//! history.push(gpa, grid.row(0));
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const Cell = @import("../../screen/cell.zig").Cell;

// docs:context var grid: @import("Grid.zig") = undefined;

/// This file is the type itself.
const History = @This();

/// The places of the ring. Only `len` of them hold a row.
rows: [][]Cell,
/// The place of the oldest row.
start: usize = 0,
/// The number of rows.
len: usize = 0,

/// Makes an empty history.
///
/// ```zig
/// var history: History = try .init(gpa, 1000);
/// ```
///
/// Returns the history. Call `deinit` to free it.
///
/// Errors:
/// - `error.OutOfMemory`: no memory for the ring.
pub fn init(
    /// Owns the ring.
    gpa: Allocator,
    /// The most rows. 0 keeps no row.
    rows_max: usize,
) Allocator.Error!History {
    return .{ .rows = try gpa.alloc([]Cell, rows_max) };
}

/// Frees the rows and the ring.
///
/// ```zig
/// history.deinit(gpa);
/// ```
pub fn deinit(
    /// The history. Do not use it after this call.
    history: *History,
    /// The allocator of `init` and `push`.
    gpa: Allocator,
) void {
    history.clear(gpa);
    gpa.free(history.rows);
}

/// Removes all rows.
///
/// ```zig
/// history.clear(gpa);
/// ```
pub fn clear(
    /// The history.
    history: *History,
    /// The allocator of `push`.
    gpa: Allocator,
) void {
    for (0..history.len) |index| gpa.free(history.get(index));
    history.start = 0;
    history.len = 0;
}

/// Adds a copy of a row, without the empty cells at its end. With no memory, the
/// row is lost.
///
/// ```zig
/// history.push(gpa, grid.row(0));
/// ```
pub fn push(
    /// The history.
    history: *History,
    /// Owns the copy.
    gpa: Allocator,
    /// The cells of the row.
    line: []const Cell,
) void {
    if (history.rows.len == 0) return;
    var end = line.len;
    while (end > 0 and line[end - 1].eql(&Cell.empty)) end -= 1;
    // A lost row of the history is better than a stop of the program.
    const copy = gpa.dupe(Cell, line[0..end]) catch return;
    if (history.len == history.rows.len) {
        gpa.free(history.rows[history.start]);
        history.start = (history.start + 1) % history.rows.len;
        history.len -= 1;
    }
    history.rows[(history.start + history.len) % history.rows.len] = copy;
    history.len += 1;
}

/// Removes the newest row and gives it to the caller.
///
/// ```zig
/// if (history.pop()) |line| gpa.free(line);
/// ```
///
/// Returns the row, which the caller frees, or `null` when there is none.
pub fn pop(
    /// The history.
    history: *History,
) ?[]Cell {
    if (history.len == 0) return null;
    history.len -= 1;

    return history.rows[(history.start + history.len) % history.rows.len];
}

/// Gives one row.
///
/// ```zig
/// const oldest = history.get(0);
/// ```
///
/// Returns the row, which can be shorter than the screen.
pub fn get(
    /// The history.
    history: *const History,
    /// The row, from the oldest. It must be below `len`.
    index: usize,
) []Cell {
    std.debug.assert(index < history.len);

    return history.rows[(history.start + index) % history.rows.len];
}
