//! A screen in memory. It writes only the cells that changed to the terminal. A
//! cell is one place of the grid of a terminal: one line high and one character
//! wide. The overview is in `docs/screen.md`.
//!
//! ```zig
//! var screen: stdx.Io.Terminal.Screen = try .init(gpa, size);
//! defer screen.deinit(gpa);
//!
//! // One frame.
//! screen.clear();
//! screen.area().row(0).print("ready", .{ .bold = true });
//! try screen.render(terminal);
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const terminal_module = @import("../terminal.zig");
const Region = @import("Region.zig");
const Cell = @import("cell.zig").Cell;
const LinkTable = @import("LinkTable.zig");
const render_module = @import("render.zig");
const plain_module = @import("plain.zig");
const Pointer = @import("../escape/pointer.zig").Pointer;

const Size = terminal_module.Size;
const Position = terminal_module.Position;
// docs:context var size: stdx.Io.Terminal.Size = undefined;
// docs:context var new_size: stdx.Io.Terminal.Size = undefined;
// docs:context var rows: []const []const []const u8 = undefined;
// docs:context var state: stdx.Io.Terminal.ListState = undefined;
// docs:context var out: std.Io.Writer.Allocating = undefined;

/// The type of this file: a screen in memory.
const Screen = @This();

/// The most cells of a screen.
pub const cells_max = 1 << 18;

/// The errors of `init` and `resize`.
pub const ResizeError = Allocator.Error || error{
    /// The size has more than `cells_max` cells.
    TooLarge,
};

/// The errors of `render`.
pub const RenderError = Io.Writer.Error || error{
    /// The old Windows console, which reads no escape codes.
    NotSupported,
};

/// The rows and columns. Use `resize` to change them.
size: Size,
/// The cells of the next frame, one line after the other.
cells: []Cell,
/// The cells that the terminal shows. `render` keeps them.
shown: []Cell,
/// Where `render` shows the cursor, for a text field. `null` hides it.
cursor: ?Position = null,
/// The cursor that the terminal shows.
shown_cursor: ?Position = null,
/// The shape of the mouse pointer of the next frame. Set `.default` and render once
/// before the program ends. `Session` does this.
pointer: Pointer = .default,
/// The shape that the terminal has.
shown_pointer: Pointer = .default,
/// The colours of the terminal. `render` writes the nearest colour that it shows.
/// Call `invalidate` if you change it after a `render`.
colour_depth: terminal_module.ColourDepth = .full,
/// `false` for a terminal that shows plain underlines only.
styled_underlines: bool = true,
/// `true` for a terminal with the text size code of kitty. Without it,
/// `Region.printScaled` writes the usual size.
text_scaling: bool = false,
/// The links of the cells.
links: *LinkTable,
/// `true` when the terminal can show something other than `shown`.
stale: bool = true,

/// Makes an empty screen. Call `deinit` to free it.
///
/// ```zig
/// var screen: stdx.Io.Terminal.Screen = try .init(gpa, .standard);
/// defer screen.deinit(gpa);
/// ```
///
/// Returns the screen.
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory.
/// - `error.TooLarge`: `size` has more than `cells_max` cells.
pub fn init(
    /// Owns the two grids of cells.
    gpa: Allocator,
    /// The rows and columns. 0 is permitted.
    size: Size,
) ResizeError!Screen {
    const count = @as(usize, size.rows) * size.columns;
    if (count > cells_max) return error.TooLarge;
    const cells = try gpa.alloc(Cell, count);
    errdefer gpa.free(cells);
    const shown = try gpa.alloc(Cell, count);
    errdefer gpa.free(shown);
    const links = try gpa.create(LinkTable);
    links.* = .{};
    @memset(cells, .empty);
    @memset(shown, .empty);

    return .{ .size = size, .cells = cells, .shown = shown, .links = links };
}

/// Frees the cells.
///
/// ```zig
/// defer screen.deinit(gpa);
/// ```
pub fn deinit(
    /// The screen. Do not use it after this call.
    screen: *Screen,
    /// The allocator of `init`.
    gpa: Allocator,
) void {
    gpa.free(screen.cells);
    gpa.free(screen.shown);
    gpa.destroy(screen.links);
    screen.* = undefined;
}

/// Changes the size. It empties the screen, and the next `render` writes all
/// cells. After an error, the screen has its old size and cells.
///
/// ```zig
/// try screen.resize(gpa, new_size);
/// ```
///
/// Errors: those of `init`.
pub fn resize(
    /// The screen.
    screen: *Screen,
    /// The allocator of `init`.
    gpa: Allocator,
    /// The new rows and columns.
    size: Size,
) ResizeError!void {
    var new = try init(gpa, size);
    new.cursor = screen.cursor;
    new.pointer = screen.pointer;
    new.shown_pointer = screen.shown_pointer;
    new.colour_depth = screen.colour_depth;
    new.styled_underlines = screen.styled_underlines;
    new.text_scaling = screen.text_scaling;
    screen.deinit(gpa);
    screen.* = new;
}

/// Gives the region of the whole screen.
///
/// ```zig
/// screen.area().print("title", .{});
/// ```
///
/// Returns the region. Make it again after `resize`.
pub fn area(
    /// The screen.
    screen: *Screen,
) Region {
    return .{ .screen = screen, .position = .{}, .rows = screen.size.rows, .columns = screen.size.columns };
}

/// Empties all cells of the next frame, hides the cursor and resets the pointer. Call it at the start
/// of a frame.
///
/// ```zig
/// screen.clear();
/// ```
pub fn clear(
    /// The screen.
    screen: *Screen,
) void {
    @memset(screen.cells, .empty);
    // The numbers start again, so a cell as before can have another link.
    if (screen.links.is_full) {
        screen.links.reset();
        screen.stale = true;
    }
    screen.cursor = null;
    screen.pointer = .default;
}

/// Makes the next `render` write all cells. Use it when another program wrote to
/// the terminal.
///
/// ```zig
/// screen.invalidate();
/// ```
pub fn invalidate(
    /// The screen.
    screen: *Screen,
) void {
    screen.stale = true;
}

/// Writes the cells that changed since the last call, and flushes the writer. It
/// writes and flushes nothing when nothing changed.
///
/// Give the writer a buffer of 64 KiB or more, so that a frame needs few system
/// calls. The terminal must be a real one: a `no_color` mode gets the codes for
/// the cursor and the styles, with no colours.
///
/// ```zig
/// try screen.render(terminal);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed. The next call writes all cells.
/// - `error.NotSupported`: the mode of `terminal` is `windows_api`.
pub fn render(
    /// The screen.
    screen: *Screen,
    /// Gets the codes.
    terminal: Io.Terminal,
) RenderError!void {
    try render_module.render(screen, terminal);
}

/// Writes the next frame as lines with their styles, and no codes that move the
/// cursor. A report can thus use the widgets that need a region, such as
/// `writeTable`. Spaces at the end of a line and empty lines at the end do not
/// show. The `mode` of `terminal` decides if it gets style codes.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeTable(screen.area(), rows, &state, .{ .widths = &.{ .fill, .{ .fixed = 6 } } });
/// try screen.writeLines(terminal);
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeLines(
    /// The screen.
    screen: *const Screen,
    /// Gets the lines. Each one ends in a new line.
    terminal: Io.Terminal,
) terminal_module.StyleError!void {
    try plain_module.writeLines(screen, terminal);
}

/// Tells if the cell is under a large character and shows as a space in text.
fn isCovered(
    /// One row of cells.
    line: []const Cell,
    /// The column of the cell.
    column: usize,
) bool {
    const part = line[column].scale;
    if (part.factor == 0 or line[column].shape.width != 0) return false;

    // The second column of a wide character has no text of its own.
    return !(part.row == 0 and part.column == 1 and line[column - 1].shape.width == 2);
}

/// Writes the next frame as plain lines, with no spaces at the end of a line. Use
/// it for tests and logs.
///
/// ```zig
/// try screen.writeText(&out.writer);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeText(
    /// The screen.
    screen: *const Screen,
    /// Gets the lines. Each one ends in a new line.
    out: *Io.Writer,
) Io.Writer.Error!void {
    for (0..screen.size.rows) |row| {
        const line = screen.cells[row * screen.size.columns ..][0..screen.size.columns];
        var end = line.len;
        while (end > 0 and (line[end - 1].isSpace() or isCovered(line, end - 1))) : (end -= 1) {}
        for (line[0..end], 0..) |*cell, column| {
            try out.writeAll(if (isCovered(line, column)) " " else cell.bytes());
        }
        try out.writeByte('\n');
    }
}
