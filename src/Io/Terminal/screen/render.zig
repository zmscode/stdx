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

// docs:context var screen: stdx.Io.Terminal.Screen = undefined;

/// Starts a frame: synchronized output, a hidden cursor and no style.
const frame_start = "\x1b[?2026h\x1b[?25l\x1b[0m";
/// Ends synchronized output.
const frame_end = "\x1b[?2026l";
/// Closes a link, with OSC 8 and no URI.
const link_end = "\x1b]8;;\x1b\\";
/// The attributes that are on or off. The others are the shape of the underline.
const flag_bits: u8 = 0x1f;

/// What the terminal has now, as far as this frame knows.
const Pen = struct {
    /// Gets the codes.
    out: *Io.Writer,
    /// `false` writes no colours.
    colours: bool,
    /// The colours that the terminal can show.
    depth: ColourDepth,
    /// The cell of the cursor, or `null` when it is not certain.
    cursor: ?Position = null,
    /// The attributes that are on.
    attributes: Attributes = .{},
    /// The colour of the text, from `packColour`.
    foreground: u32 = 0,
    /// The colour behind the text, from `packColour`.
    background: u32 = 0,
    /// The colour of the underline, from `packColour`.
    underline_colour: u32 = 0,
    /// The link that is open.
    link: u16 = 0,
    /// `true` while the terminal swaps the two colours.
    reverse: bool = false,
    /// `false` writes plain underlines only.
    styled_underlines: bool,
    /// `true` after the start of the frame is written.
    started: bool = false,

    /// Writes the start of the frame, once.
    fn start(
        /// The state of the terminal.
        pen: *Pen,
    ) Io.Writer.Error!void {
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
        .styled_underlines = screen.styled_underlines,
    };

    // A large character moves a write into its lower rows to the side. So it goes
    // before a cell of its place changes. One can be shown even when
    // `text_scaling` is `false` now.
    if (!all) try eraseScaled(screen, &pen);
    if (all and screen.text_scaling) try eraseAll(&pen);
    try writeCells(screen, &pen, all);
    try finish(screen, &pen, all);
    screen.stale = false;
}

/// Erases the whole screen, which can hold large characters anywhere.
fn eraseAll(
    /// The state of the terminal.
    pen: *Pen,
) Io.Writer.Error!void {
    try pen.start();
    try pen.out.writeAll("\x1b[2J");
}

/// Erases each large character of which a cell changed, and marks its cells so
/// that `writeCells` writes them again.
fn eraseScaled(
    /// The screen.
    screen: *Screen,
    /// The state of the terminal.
    pen: *Pen,
) Io.Writer.Error!void {
    const columns: usize = screen.size.columns;
    for (screen.shown, 0..) |*old, index| {
        const part = old.scale;
        if (part.factor == 0 or part.row != 0 or part.column != 0) continue;
        const width = @as(usize, old.shape.width) * part.factor;
        const is_same = for (0..part.factor) |row| {
            const start = index + row * columns;
            const same = for (screen.cells[start..][0..width], screen.shown[start..][0..width]) |*cell, *was| {
                if (!cell.eql(was)) break false;
            } else true;
            if (!same) break false;
        } else true;
        if (is_same) continue;

        const position: Position = .{ .row = @intCast(index / columns), .column = @intCast(index % columns) };
        try pen.start();
        // A write to the first cell removes the whole character.
        try writeMove(pen.out, position);
        try pen.out.writeByte(' ');
        pen.cursor = null;
        for (0..part.factor) |row| {
            for (screen.shown[index + row * columns ..][0..width]) |*was| was.scale = .{ .erased = 1 };
        }
    }
}

/// Writes each changed cell, and records it as shown.
fn writeCells(
    /// The screen.
    screen: *Screen,
    /// The state of the terminal.
    pen: *Pen,
    /// `true` writes each cell, changed or not.
    all: bool,
) Io.Writer.Error!void {
    const columns = screen.size.columns;
    for (0..screen.size.rows) |row| {
        const next = screen.cells[row * columns ..][0..columns];
        const shown = screen.shown[row * columns ..][0..columns];
        for (next, shown, 0..) |*cell, *old, column| {
            if (!all and cell.eql(old)) continue;
            old.* = cell.*;
            // The first cell of a wide character also draws this one.
            if (cell.shape.width == 0) continue;
            const position: Position = .{ .row = @intCast(row), .column = @intCast(column) };
            try writeLink(screen, pen, cell.link);
            try writeCell(pen, cell, position, columns);
        }
    }
}

/// Opens the link of the next cell, or closes the one before.
fn writeLink(
    /// The screen, which holds the links.
    screen: *const Screen,
    /// The state of the terminal.
    pen: *Pen,
    /// The number of the link, or 0 for none.
    link: u16,
) Io.Writer.Error!void {
    if (link == pen.link) return;
    pen.link = link;
    try pen.start();
    if (link == 0) return pen.out.writeAll(link_end);
    // The number joins the cells of one link that are on more than one line.
    var code: Code = .{};
    code.add("\x1b]8;id=");
    code.addNumber(link);
    code.add(";");
    try pen.out.writeAll(code.bytes[0..code.len]);
    try pen.out.writeAll(screen.links.get(link));
    try pen.out.writeAll("\x1b\\");
}

/// Writes one cell at its place.
fn writeCell(
    /// The state of the terminal.
    pen: *Pen,
    /// The cell.
    cell: *const Cell,
    /// Its place on the screen.
    position: Position,
    /// The width of the screen.
    columns: u16,
) Io.Writer.Error!void {
    try pen.start();
    if (pen.cursor == null or !std.meta.eql(pen.cursor.?, position)) try writeMove(pen.out, position);
    try writeStyle(pen, cell);
    if (cell.scale.factor != 0) {
        // The text size code, with the scale and the width.
        var code: Code = .{};
        code.add("\x1b]66;s=");
        code.addNumber(cell.scale.factor);
        code.add(":w=");
        code.addNumber(cell.shape.width);
        code.add(";");
        code.add(cell.bytes());
        code.add("\x07");
        try pen.out.writeAll(code.bytes[0..code.len]);
        pen.cursor = null;
        return;
    }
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
fn hasCertainWidth(
    /// The UTF-8 of one cell.
    bytes: []const u8,
) bool {
    if (bytes.len == 1) return true;

    // U+2500 to U+259F in UTF-8.
    return bytes.len == 3 and bytes[0] == 0xe2 and
        (bytes[1] == 0x94 or bytes[1] == 0x95 or (bytes[1] == 0x96 and bytes[2] <= 0x9f));
}

/// Hides or shows the cursor, and ends the frame.
fn finish(
    /// The screen.
    screen: *Screen,
    /// The state of the terminal.
    pen: *Pen,
    /// `true` when the frame writes all cells.
    all: bool,
) Io.Writer.Error!void {
    const cursor = screen.cursor;
    const moved = all or !std.meta.eql(cursor, screen.shown_cursor);
    // After another program wrote, only a special shape needs to come again.
    const reshaped = screen.pointer != screen.shown_pointer or (all and screen.pointer != .default);
    if (!pen.started and !moved and !reshaped) return;
    try pen.start();
    if (reshaped) try pen.out.writeAll(screen.pointer.code());
    if (pen.link != 0) try pen.out.writeAll(link_end);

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
    /// The code. It has room for the longest style.
    bytes: [96]u8 = undefined,
    /// The number of bytes of the code.
    len: usize = 0,

    /// Adds `text` to the code. Text with no room stops the program in a safe build.
    fn add(
        /// The code.
        code: *Code,
        /// The bytes to add.
        text: []const u8,
    ) void {
        @memcpy(code.bytes[code.len..][0..text.len], text);
        code.len += text.len;
    }

    /// Adds `number` in decimal.
    fn addNumber(
        /// The code.
        code: *Code,
        /// The number.
        number: u32,
    ) void {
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
fn writeMove(
    /// Gets the code.
    out: *Io.Writer,
    /// The cell. The first row and column are 0.
    position: Position,
) Io.Writer.Error!void {
    var code: Code = .{};
    code.add("\x1b[");
    code.addNumber(@as(u32, position.row) + 1);
    code.add(";");
    code.addNumber(@as(u32, position.column) + 1);
    code.add("H");
    try out.writeAll(code.bytes[0..code.len]);
}

/// Writes the parts of the style of `cell` that the terminal does not have.
fn writeStyle(
    /// The state of the terminal.
    pen: *Pen,
    /// The cell whose style comes next.
    cell: *const Cell,
) Io.Writer.Error!void {
    const foreground = if (pen.colours) shownColour(pen.depth, cell.foreground) else 0;
    const background = if (pen.colours) shownColour(pen.depth, cell.background) else 0;
    var attributes = cell.attributes;
    if (!pen.styled_underlines) attributes.underline_style = 0;
    const underline_colour = if (pen.colours and pen.styled_underlines)
        shownColour(pen.depth, cell.underline_colour)
    else
        0;
    const old: u8 = @bitCast(pen.attributes);
    const new: u8 = @bitCast(attributes);
    const reverse = cell.scale.reverse;
    const is_same = old == new and underline_colour == pen.underline_colour and reverse == pen.reverse;
    if (is_same and foreground == pen.foreground and background == pen.background) return;

    var code: Code = .{};
    code.add("\x1b[");
    // One code removes bold and dim together, so a removal starts from nothing.
    const reset = old & ~new & flag_bits != 0;
    if (reset) {
        code.add("0;");
        pen.attributes = .{};
        pen.foreground = 0;
        pen.background = 0;
        pen.underline_colour = 0;
        pen.reverse = false;
    }
    if (reverse != pen.reverse) code.add(if (reverse) "7;" else "27;");
    addUnderline(&code, pen.attributes, attributes);
    if (underline_colour != pen.underline_colour) addUnderlineColour(&code, underline_colour);
    if (foreground != pen.foreground) addColour(&code, foreground, 30);
    if (background != pen.background) addColour(&code, background, 40);
    // Each part ends in `;`. The last one becomes the end of the code.
    code.bytes[code.len - 1] = 'm';

    pen.reverse = reverse;
    pen.underline_colour = underline_colour;
    pen.attributes = attributes;
    pen.foreground = foreground;
    pen.background = background;
    try pen.out.writeAll(code.bytes[0..code.len]);
}

/// Gives the colour of a cell as the terminal can show it. The result is also in
/// the form of `packColour`.
fn shownColour(
    /// The colours that the terminal can show.
    depth: ColourDepth,
    /// The colour, from `packColour`.
    bits: u32,
) u32 {
    const kind = bits >> 24;
    // The default and the basic colours are on each terminal.
    if (depth == .full or kind < 2) return bits;
    const colour: terminal_module.Colour = if (kind == 2)
        .{ .indexed = @truncate(bits) }
    else
        .{ .rgb = .{ .r = @truncate(bits >> 16), .g = @truncate(bits >> 8), .b = @truncate(bits) } };

    return cell_module.packColour(depth.reduce(colour));
}

/// Adds the numbers of the attributes in `bits`: bold, dim, italic, underline and
/// strikethrough.
fn addAttributes(
    /// The code.
    code: *Code,
    /// The flags of an `Attributes`.
    bits: u8,
) void {
    for ([_][]const u8{ "1;", "2;", "3;", "4;", "9;" }, 0..) |number, bit| {
        if (bits & @as(u8, 1) << @intCast(bit) != 0) code.add(number);
    }
}

/// Adds the attributes that `new` has and `was` does not, and the shape of the
/// underline.
fn addUnderline(
    /// The code.
    code: *Code,
    /// The attributes that the terminal has.
    was: Attributes,
    /// The attributes that it must have.
    new: Attributes,
) void {
    const old_bits: u8 = @bitCast(was);
    const new_bits: u8 = @bitCast(new);
    addAttributes(code, new_bits & flag_bits & ~old_bits);
    if (!new.underline or new.underline_style == was.underline_style) return;
    // A new line has the plain shape already.
    if (!was.underline and new.underline_style == 0) return;
    code.add("4:");
    code.addNumber(@as(u32, new.underline_style) + 1);
    code.add(";");
}

/// Adds the colour of the underline, from `packColour`.
fn addUnderlineColour(
    /// The code.
    code: *Code,
    /// The colour, from `packColour`.
    colour: u32,
) void {
    const value = colour & 0xff_ffff;
    switch (colour >> 24) {
        0 => code.add("59"),
        1, 2 => {
            code.add("58:5:");
            code.addNumber(value);
        },
        // lint:allow switch_else: `packColour` makes only the kinds 0 to 3.
        else => {
            code.add("58:2::");
            code.addNumber(value >> 16);
            code.add(":");
            code.addNumber(value >> 8 & 0xff);
            code.add(":");
            code.addNumber(value & 0xff);
        },
    }
    code.add(";");
}

/// Adds the numbers of one colour, from `packColour`. `base` is 30 for the
/// foreground and 40 for the background.
fn addColour(
    /// The code.
    code: *Code,
    /// The colour, from `packColour`.
    colour: u32,
    /// 30 for the foreground, and 40 for the background.
    base: u8,
) void {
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
