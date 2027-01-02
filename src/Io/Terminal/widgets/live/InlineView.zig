//! A few rows that change in place at the cursor, for a command with more than
//! one job at a time. Finished lines stay above them. It needs no full screen.
//!
//! ```zig
//! var screen: stdx.Io.Terminal.Screen = try .init(gpa, .{ .rows = 4, .columns = width - 1 });
//! defer screen.deinit(gpa);
//! var view: stdx.Io.Terminal.draw.InlineView = .{ .terminal = terminal, .screen = &screen };
//! defer view.finish(.remove) catch {};
//!
//! screen.clear();
//! screen.area().print("test  12 of 40", .{});
//! try view.show();
//! try view.printAbove("ok lint 0.4 s", .{});
//! ```

const std = @import("std");
const Io = std.Io;
const terminal_module = @import("../../terminal.zig");
const Screen = @import("../../screen/Screen.zig");
const plain = @import("../../screen/plain.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context var width: u16 = 80;
// docs:context var view: stdx.Io.Terminal.draw.InlineView = undefined;

/// The type of this file.
const InlineView = @This();

/// Gets the rows. It must handle escape codes, so do not use a view for a pipe.
terminal: Io.Terminal,
/// The rows of the view. The program draws into it. Make it one column narrower
/// than the window, so that no row wraps, and shorter than the window, because
/// the cursor cannot go back above the top.
screen: *Screen,
/// The rows that the terminal shows now. The cursor is at the start of the line
/// after them.
rows_shown: usize = 0,

/// What `finish` does with the rows.
///
/// ```zig
/// try view.finish(.keep);
/// ```
pub const Finish = enum {
    /// The rows stay in the scrollback.
    keep,
    /// The rows go away.
    remove,
};

/// Writes the rows of the screen over the rows of the last call, and flushes. A
/// row that did not change is not written again.
///
/// After you change the size of the screen, call this again: it writes all rows.
///
/// ```zig
/// try view.show();
/// ```
///
/// Errors: those of `writeStyled`.
pub fn show(
    /// The view.
    view: *InlineView,
) Error!void {
    const screen = view.screen;
    const out = view.terminal.writer;
    const rows: usize = screen.size.rows;
    const columns: usize = screen.size.columns;
    // A new size or `printAbove` leaves nothing to compare with.
    const is_all = screen.stale or rows != view.rows_shown;
    try view.moveUp(view.rows_shown);
    // Codes that hold also when a write fails: the next call writes all rows.
    screen.stale = true;
    for (0..rows) |row| {
        const next = screen.cells[row * columns ..][0..columns];
        const shown = screen.shown[row * columns ..][0..columns];
        if (!is_all and isSame(next, shown)) {
            try out.writeByte('\n');
            continue;
        }
        try out.writeAll("\x1b[2K");
        try plain.writeRow(screen, view.terminal, row);
        try out.writeByte('\n');
        @memcpy(shown, next);
    }
    // Rows of a view that became shorter.
    if (view.rows_shown > rows) try out.writeAll("\x1b[J");
    view.rows_shown = rows;
    try out.flush();
    screen.stale = false;
}

/// Writes a line that stays in the scrollback, above the view. The next `show`
/// draws the view below it.
///
/// ```zig
/// try view.printAbove("ok format 1.1 s", .{});
/// ```
///
/// Errors: those of `writeStyled`.
pub fn printAbove(
    /// The view.
    view: *InlineView,
    /// One line. A control character shows as `?`.
    text: []const u8,
    /// How it looks.
    style: Style,
) Error!void {
    var buffer: [safe.line_len_max]u8 = undefined;
    const line = safe.truncate(&buffer, text, safe.line_len_max, .{});
    const rows = view.rows_shown;
    try view.erase();
    try terminal_module.writeStyled(view.terminal, style, line);
    try view.terminal.writer.writeByte('\n');
    // The view goes back at once, so that it does not flicker away.
    if (rows > 0) try view.show() else try view.terminal.writer.flush();
}

/// Ends the view. The cursor is then after its rows, or where the view started.
///
/// ```zig
/// try view.finish(.remove);
/// ```
///
/// Errors: those of `writeStyled`.
pub fn finish(
    /// The view.
    view: *InlineView,
    /// What happens to the rows.
    how: Finish,
) Error!void {
    if (how == .remove) try view.erase();
    view.rows_shown = 0;
    view.screen.stale = true;
    try view.terminal.writer.flush();
}

/// Removes the rows from the terminal, and goes to where they started.
fn erase(
    /// The view.
    view: *InlineView,
) Io.Writer.Error!void {
    if (view.rows_shown == 0) return;
    try view.moveUp(view.rows_shown);
    try view.terminal.writer.writeAll("\x1b[J");
    view.rows_shown = 0;
    view.screen.stale = true;
}

/// Moves the cursor to the start of a line above it.
fn moveUp(
    /// The view.
    view: *InlineView,
    /// The number of lines.
    rows: usize,
) Io.Writer.Error!void {
    if (rows > 0) try view.terminal.writer.print("\x1b[{d}F", .{rows});
}

/// Tells if two rows of cells are equal.
fn isSame(
    /// One row.
    a: anytype,
    /// The other row.
    b: anytype,
) bool {
    for (a, b) |*one, *other| {
        if (!one.eql(other)) return false;
    }

    return true;
}
