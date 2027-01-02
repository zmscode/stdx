//! Shows an `Emulator` in a region, with its cursor and its history, and turns
//! events into the bytes that the program of the emulator expects. It needs no
//! pseudo-terminal: it also shows the output of a command.
//!
//! ```zig
//! var view: stdx.Io.Terminal.TerminalView = .{};
//! view.draw(area, &emulator, .{});
//! // The wheel and Shift with Page Up move through the history.
//! _ = try view.handle(area, event, &emulator, &input);
//! ```

const std = @import("std");
const Io = std.Io;
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const cell_module = @import("../../screen/cell.zig");
const control = @import("../controls/control.zig");
const Emulator = @import("Emulator.zig");

const Cell = cell_module.Cell;
const Style = terminal_module.Style;
const Colour = terminal_module.Colour;

// docs:context var area: @import("../../screen/Region.zig") = undefined;
// docs:context var view: stdx.Io.Terminal.TerminalView = undefined;
// docs:context var emulator: stdx.Io.Terminal.Emulator = undefined;
// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var input: std.Io.Writer = undefined;
// docs:context var buffer: [64]u8 = undefined;
// docs:context var program: std.Io.Writer = undefined;

/// This file is the type itself.
const TerminalView = @This();

/// The rows of one step of the wheel.
const wheel_rows = 3;

/// The number of rows that the view is above the screen. 0 follows the program.
scroll: usize = 0,
/// The rows that the history got when the view last drew. It keeps the text in
/// place while new output comes.
seen: u64 = 0,

/// How `draw` shows the emulator.
///
/// ```zig
/// view.draw(area, &emulator, .{ .focused = false });
/// ```
pub const DrawOptions = struct {
    /// `true` puts the cursor of the screen at the cursor of the program. Only one
    /// part of a screen can have it. `false` underlines that cell.
    focused: bool = true,
    /// Shows the number of rows above, while the view is not at the bottom.
    indicator: Style = .{ .reverse = true },
};

/// Draws the screen of the program, or a part of its history, from the top left of
/// `area`. It draws the rows and columns that fit. Make the emulator the size of
/// the region to use all of it.
///
/// ```zig
/// view.draw(area, &emulator, .{});
/// ```
pub fn draw(
    /// The view.
    view: *TerminalView,
    /// Where to draw.
    area: Region,
    /// What to show.
    emulator: *const Emulator,
    /// How to show it.
    options: DrawOptions,
) void {
    view.keepPlace(emulator);
    const rows = @min(area.rows, emulator.size().rows);
    for (0..rows) |row| {
        drawRow(area.row(@intCast(row)), emulator.line(view.scroll, row));
    }
    if (view.scroll > 0) {
        var buffer: [32]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, " \u{2191} {d} ", .{view.scroll}) catch return;
        const width: u16 = @intCast(@min(terminal_module.draw.textWidth(text), area.columns));
        _ = area.printAt(.{ .column = area.columns - width }, text, options.indicator);
        return;
    }
    drawCursor(area, emulator, options.focused);
}

/// Moves a view that is in the history along with the new rows.
fn keepPlace(
    /// The view.
    view: *TerminalView,
    /// The emulator.
    emulator: *const Emulator,
) void {
    const new: usize = @intCast(@min(emulator.pushed -| view.seen, std.math.maxInt(usize)));
    view.seen = emulator.pushed;
    if (view.scroll > 0) view.scroll +|= new;
    view.scroll = @min(view.scroll, emulator.historyLen());
}

/// Draws the cells of one row.
fn drawRow(
    /// One line.
    line: Region,
    /// The cells.
    cells: []const Cell,
) void {
    for (cells[0..@min(cells.len, line.columns)], 0..) |*cell, column| {
        // The second cell of a wide character comes with its first.
        if (cell.shape.width == 0) continue;
        _ = line.printAt(.{ .column = @intCast(column) }, cell.bytes(), styleOf(cell));
    }
}

/// Shows where the program writes next.
fn drawCursor(
    /// The region of the view.
    area: Region,
    /// The emulator.
    emulator: *const Emulator,
    /// `true` uses the cursor of the terminal.
    focused: bool,
) void {
    const position = emulator.cursor() orelse return;
    if (position.row >= area.rows or position.column >= area.columns) return;
    if (focused) {
        area.screen.cursor = .{
            .row = area.position.row + position.row,
            .column = area.position.column + position.column,
        };
        return;
    }
    const cells = emulator.line(0, position.row);
    const cell = &cells[position.column];
    var style = styleOf(cell);
    style.underline = true;
    const text = if (cell.shape.width == 0) " " else cell.bytes();
    _ = area.printAt(position, text, style);
}

/// Gives the style of a cell of an emulator.
fn styleOf(
    /// The cell.
    cell: *const Cell,
) Style {
    return .{
        .foreground = colourOf(cell.foreground),
        .background = colourOf(cell.background),
        .underline_colour = colourOf(cell.underline_colour),
        .bold = cell.attributes.bold,
        .dim = cell.attributes.dim,
        .italic = cell.attributes.italic,
        .underline = cell.attributes.underline,
        .strikethrough = cell.attributes.strikethrough,
        .reverse = cell.scale.reverse,
        .underline_style = @fromBackingInt(@intCast(cell.attributes.underline_style)),
    };
}

/// Gives a colour from the bits of `packColour`.
fn colourOf(
    /// The colour of a cell.
    bits: u32,
) Colour {
    return switch (bits >> 24) {
        0 => .default,
        1 => .{ .basic = @fromBackingInt(@intCast(@as(u8, @truncate(bits)))) },
        2 => .{ .indexed = @truncate(bits) },
        // lint:allow switch_else: `packColour` makes no other kind.
        else => .{ .rgb = .{ .r = @truncate(bits >> 16), .g = @truncate(bits >> 8), .b = @truncate(bits) } },
    };
}

/// Takes an event. Keys, pasted text and the mouse become bytes in `out` for the
/// program. The wheel, and Shift with Page Up and Page Down, move through the
/// history. A key goes back to the bottom. The alternate screen has no history,
/// so there those two keys go to the program.
///
/// ```zig
/// var input: std.Io.Writer = .fixed(&buffer);
/// const result = try view.handle(area, event, &emulator, &input);
/// try program.writeAll(input.buffered());
/// ```
///
/// Returns `.used` when it wrote input, `.changed` when the view moved, and
/// `.ignored` for an event that is not for this view, such as a click outside.
///
/// Errors:
/// - `error.WriteFailed`: `out` failed or is full.
pub fn handle(
    /// The view.
    view: *TerminalView,
    /// The region of `draw`.
    area: Region,
    /// The event.
    event: input_parser.Event,
    /// The emulator.
    emulator: *const Emulator,
    /// Gets the input of the program.
    out: *Io.Writer,
) Io.Writer.Error!control.Result {
    switch (event) {
        .key => |key| {
            // The alternate screen, of full screen programs, has no history.
            if (emulator.active == 0) {
                if (key.is(.with(.page_up, .{ .shift = true }))) return view.move(emulator, area.rows / 2, .up);
                if (key.is(.with(.page_down, .{ .shift = true }))) return view.move(emulator, area.rows / 2, .down);
            }
            view.scroll = 0;
            try emulator.writeKey(out, key);
        },
        .text => |text| {
            view.scroll = 0;
            try emulator.writePaste(out, text);
        },
        .mouse => |mouse| return view.handleMouse(area, mouse, emulator, out),
        .focus => |has_focus| try emulator.writeFocus(out, has_focus),
        .resize, .colour_scheme, .unknown, .wake => return .ignored,
    }

    return .used;
}

/// Takes a mouse event. Shift keeps the event from the program.
fn handleMouse(
    /// The view.
    view: *TerminalView,
    /// The region of `draw`.
    area: Region,
    /// The event, with a position on the screen.
    mouse: input_parser.Mouse,
    /// The emulator.
    emulator: *const Emulator,
    /// Gets the input of the program.
    out: *Io.Writer,
) Io.Writer.Error!control.Result {
    var local = mouse;
    local.position = area.locate(mouse.position) orelse return .ignored;
    const wants = emulator.modes.mouse != .off and !mouse.mods.shift and view.scroll == 0;
    if (wants) return if (try emulator.writeMouse(out, local)) .used else .ignored;

    const up = switch (mouse.action) {
        .scroll_up => true,
        .scroll_down => false,
        .press, .release, .drag, .move => return .ignored,
    };
    // A full screen program has no history, so the wheel moves in it as arrows do.
    if (emulator.active == 1) {
        for (0..wheel_rows) |_| try emulator.writeKey(out, if (up) .up else .down);
        return .used;
    }

    return view.move(emulator, wheel_rows, if (up) .up else .down);
}

/// Moves the view through the history.
fn move(
    /// The view.
    view: *TerminalView,
    /// The emulator.
    emulator: *const Emulator,
    /// The number of rows.
    rows: usize,
    /// `.up` goes to older rows.
    direction: enum { up, down },
) control.Result {
    const before = view.scroll;
    view.scroll = switch (direction) {
        .up => @min(view.scroll +| rows, emulator.historyLen()),
        .down => view.scroll -| rows,
    };

    return if (view.scroll == before) .used else .changed;
}
