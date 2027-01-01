//! Writes the cells of a `Screen` that changed. The rules follow the diff and the
//! cell writer of ratatui.

const std = @import("std");
const Io = std.Io;
const terminal_module = @import("../terminal.zig");
const Screen = @import("Screen.zig");
const cell_module = @import("cell.zig");

const Cell = cell_module.Cell;
const Attributes = cell_module.Attributes;
const Position = terminal_module.Position;
const ColourDepth = terminal_module.ColourDepth;

/// Starts a frame: synchronized output, a hidden cursor and no style.
const frame_start = "\x1b[?2026h\x1b[?25l\x1b[0m";
/// Ends synchronized output.
const frame_end = "\x1b[?2026l";

/// What the terminal has now, as far as this frame knows.
const Pen = struct {
    out: *Io.Writer,
    colours: bool,
    depth: ColourDepth,
    /// The cell of the cursor, or `null` when it is not certain.
    cursor: ?Position = null,
    attributes: Attributes = .{},
    foreground: u32 = 0,
    background: u32 = 0,
    /// `true` after the start of the frame is written.
    started: bool = false,

    fn start(pen: *Pen) Io.Writer.Error!void {
        if (pen.started) return;
        pen.started = true;
        try pen.out.writeAll(frame_start);
    }
};

/// Writes the changes of `screen`, and flushes. See `Screen.render`.
///
/// ```zig
/// try render(&screen, terminal);
/// ```
///
/// Errors: those of `Screen.render`.
pub fn render(
    /// The screen.
    screen: *Screen,
    /// Gets the codes.
    terminal: Io.Terminal,
) Screen.RenderError!void {
    if (terminal.mode == .windows_api) return error.NotSupported;
    const all = screen.stale;
    // A write that fails leaves the screen stale.
    screen.stale = true;
    var pen: Pen = .{
        .out = terminal.writer,
        .colours = terminal.mode == .escape_codes,
        .depth = screen.colour_depth,
    };

    try writeCells(screen, &pen, all);
    try finish(screen, &pen, all);
    screen.stale = false;
}

/// Writes each changed cell, and records it as shown.
fn writeCells(screen: *Screen, pen: *Pen, all: bool) Io.Writer.Error!void {
    const columns = screen.size.columns;
    for (0..screen.size.rows) |row| {
        const next = screen.cells[row * columns ..][0..columns];
        const shown = screen.shown[row * columns ..][0..columns];
        for (next, shown, 0..) |*cell, *old, column| {
            if (!all and cell.eql(old)) continue;
            old.* = cell.*;
            // The first cell of a wide character also draws this one.
            if (cell.shape.width == 0) continue;
            try writeCell(pen, cell, .{ .row = @intCast(row), .column = @intCast(column) }, columns);
        }
    }
}

/// Writes one cell at its place.
fn writeCell(pen: *Pen, cell: *const Cell, position: Position, columns: u16) Io.Writer.Error!void {
    try pen.start();
    if (pen.cursor == null or !std.meta.eql(pen.cursor.?, position)) try writeMove(pen.out, position);
    try writeStyle(pen, cell);
    try pen.out.writeAll(cell.bytes());

    const end = @as(u32, position.column) + cell.shape.width;
    // The terminal can measure other text in a different way, and at the last
    // column its cursor waits. Then the next cell needs a move.
    pen.cursor = if (end < columns and hasCertainWidth(cell.bytes()))
        .{ .row = position.row, .column = @intCast(end) }
    else
        null;
}

/// Tells if each terminal gives `bytes` the same width: ASCII, boxes and blocks.
fn hasCertainWidth(bytes: []const u8) bool {
    if (bytes.len == 1) return true;

    // U+2500 to U+259F in UTF-8.
    return bytes.len == 3 and bytes[0] == 0xe2 and
        (bytes[1] == 0x94 or bytes[1] == 0x95 or (bytes[1] == 0x96 and bytes[2] <= 0x9f));
}

/// Hides or shows the cursor, and ends the frame.
fn finish(screen: *Screen, pen: *Pen, all: bool) Io.Writer.Error!void {
    const cursor = screen.cursor;
    const moved = all or !std.meta.eql(cursor, screen.shown_cursor);
    // After another program wrote, only a special shape needs to come again.
    const reshaped = screen.pointer != screen.shown_pointer or (all and screen.pointer != .default);
    if (!pen.started and !moved and !reshaped) return;
    try pen.start();
    if (reshaped) try pen.out.writeAll(screen.pointer.code());

    try pen.out.writeAll("\x1b[0m");
    if (cursor) |position| {
        try writeMove(pen.out, position);
        try pen.out.writeAll("\x1b[?25h");
    }
    try pen.out.writeAll(frame_end);
    try pen.out.flush();
    screen.shown_cursor = cursor;
    screen.shown_pointer = screen.pointer;
}

/// A short escape code that is made in memory and written at once. It is much
/// faster than `std.fmt`.
const Code = struct {
    bytes: [64]u8 = undefined,
    len: usize = 0,

    fn add(code: *Code, text: []const u8) void {
        @memcpy(code.bytes[code.len..][0..text.len], text);
        code.len += text.len;
    }

    fn addNumber(code: *Code, number: u32) void {
        var digits: [10]u8 = undefined;
        var start: usize = digits.len;
        var rest = number;
        // A u32 has at most 10 digits.
        for (0..digits.len) |_| {
            start -= 1;
            digits[start] = @intCast('0' + rest % 10);
            rest /= 10;
            if (rest == 0) break;
        }
        code.add(digits[start..]);
    }
};

/// Writes the code that puts the cursor at a cell. The code counts from 1.
fn writeMove(out: *Io.Writer, position: Position) Io.Writer.Error!void {
    var code: Code = .{};
    code.add("\x1b[");
    code.addNumber(@as(u32, position.row) + 1);
    code.add(";");
    code.addNumber(@as(u32, position.column) + 1);
    code.add("H");
    try out.writeAll(code.bytes[0..code.len]);
}

/// Writes the parts of the style of `cell` that the terminal does not have.
fn writeStyle(pen: *Pen, cell: *const Cell) Io.Writer.Error!void {
    const foreground = if (pen.colours) shownColour(pen.depth, cell.foreground) else 0;
    const background = if (pen.colours) shownColour(pen.depth, cell.background) else 0;
    const old: u8 = @bitCast(pen.attributes);
    const new: u8 = @bitCast(cell.attributes);
    if (old == new and foreground == pen.foreground and background == pen.background) return;

    var code: Code = .{};
    code.add("\x1b[");
    // One code removes bold and dim together, so a removal starts from nothing.
    const reset = old & ~new != 0;
    if (reset) {
        code.add("0;");
        pen.foreground = 0;
        pen.background = 0;
    }
    addAttributes(&code, if (reset) new else new & ~old);
    if (foreground != pen.foreground) addColour(&code, foreground, 30);
    if (background != pen.background) addColour(&code, background, 40);
    // Each part ends in `;`. The last one becomes the end of the code.
    code.bytes[code.len - 1] = 'm';

    pen.attributes = cell.attributes;
    pen.foreground = foreground;
    pen.background = background;
    try pen.out.writeAll(code.bytes[0..code.len]);
}

/// Gives the colour of a cell as the terminal can show it. Both are from
/// `packColour`.
fn shownColour(depth: ColourDepth, bits: u32) u32 {
    const kind = bits >> 24;
    // The default and the basic colours are on each terminal.
    if (depth == .full or kind < 2) return bits;
    const colour: terminal_module.Colour = if (kind == 2)
        .{ .indexed = @truncate(bits) }
    else
        .{ .rgb = .{ .r = @truncate(bits >> 16), .g = @truncate(bits >> 8), .b = @truncate(bits) } };

    return cell_module.packColour(depth.reduce(colour));
}

/// Adds the numbers of the attributes in `bits`.
fn addAttributes(code: *Code, bits: u8) void {
    for ([_][]const u8{ "1;", "2;", "3;", "4;", "9;" }, 0..) |number, bit| {
        if (bits & @as(u8, 1) << @intCast(bit) != 0) code.add(number);
    }
}

/// Adds the numbers of one colour, from `packColour`. `base` is 30 for the
/// foreground and 40 for the background.
fn addColour(code: *Code, colour: u32, base: u8) void {
    const value = colour & 0xff_ffff;
    switch (colour >> 24) {
        0 => code.addNumber(base + 9),
        1 => code.addNumber(if (value < 8) base + value else base + 60 + value - 8),
        2 => {
            code.addNumber(base + 8);
            code.add(";5;");
            code.addNumber(value);
        },
        // lint:allow switch_else: `packColour` makes only the kinds 0 to 3.
        else => {
            code.addNumber(base + 8);
            code.add(";2;");
            code.addNumber(value >> 16);
            code.add(";");
            code.addNumber(value >> 8 & 0xff);
            code.add(";");
            code.addNumber(value & 0xff);
        },
    }
    code.add(";");
}
