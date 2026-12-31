//! Lines, boxes, progress bars, gradients, sparklines and spinners made of text.
//!
//! Each function writes to a `std.Io.Terminal` from the position of the cursor. A
//! terminal without colour, a pipe or a file gets the same characters without the
//! colour. Each set of characters has an `ascii` form, for an output that cannot
//! show Unicode.
//!
//! Widths are in cells, the columns of the terminal.
//!
//! ```zig
//! const draw = stdx.Io.Terminal.draw;
//!
//! try draw.writeRule(terminal, 40, .{ .title = "Build" });
//! try draw.writeProgressBar(terminal, 0.42, .{ .width = 30, .percent = true });
//! try terminal.writer.writeByte('\n');
//! try draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
//! ```

const std = @import("std");
const Io = std.Io;
const terminal_module = @import("terminal.zig");

const Style = terminal_module.Style;
const Rgb = terminal_module.Rgb;
const Position = terminal_module.Position;

/// The errors of the functions that draw: those of `writeStyled`.
pub const Error = terminal_module.StyleError;

/// The characters of one kind of line, for rules and boxes. Each one must be one
/// cell wide. Use a constant such as `.rounded`, or give your own characters.
pub const Line = struct {
    /// A part of a line from left to right.
    horizontal: []const u8,
    /// A part of a line from top to bottom.
    vertical: []const u8,
    /// The corner at the top left.
    top_left: []const u8,
    /// The corner at the top right.
    top_right: []const u8,
    /// The corner at the bottom left.
    bottom_left: []const u8,
    /// The corner at the bottom right.
    bottom_right: []const u8,
    /// A line from top to bottom, with a branch to the right.
    tee_right: []const u8,
    /// A line from top to bottom, with a branch to the left.
    tee_left: []const u8,
    /// A line from left to right, with a branch down.
    tee_down: []const u8,
    /// A line from left to right, with a branch up.
    tee_up: []const u8,
    /// Two lines that cross.
    cross: []const u8,

    /// Thin lines: `┌─┐`.
    pub const light: Line = .{
        .horizontal = "─",
        .vertical = "│",
        .top_left = "┌",
        .top_right = "┐",
        .bottom_left = "└",
        .bottom_right = "┘",
        .tee_right = "├",
        .tee_left = "┤",
        .tee_down = "┬",
        .tee_up = "┴",
        .cross = "┼",
    };

    /// Thin lines with round corners: `╭─╮`.
    pub const rounded: Line = blk: {
        var line = light;
        line.top_left = "╭";
        line.top_right = "╮";
        line.bottom_left = "╰";
        line.bottom_right = "╯";
        break :blk line;
    };

    /// Thick lines: `┏━┓`.
    pub const heavy: Line = .{
        .horizontal = "━",
        .vertical = "┃",
        .top_left = "┏",
        .top_right = "┓",
        .bottom_left = "┗",
        .bottom_right = "┛",
        .tee_right = "┣",
        .tee_left = "┫",
        .tee_down = "┳",
        .tee_up = "┻",
        .cross = "╋",
    };

    /// Two thin lines: `╔═╗`.
    pub const double: Line = .{
        .horizontal = "═",
        .vertical = "║",
        .top_left = "╔",
        .top_right = "╗",
        .bottom_left = "╚",
        .bottom_right = "╝",
        .tee_right = "╠",
        .tee_left = "╣",
        .tee_down = "╦",
        .tee_up = "╩",
        .cross = "╬",
    };

    /// Thin lines with gaps: `┌╌┐`.
    pub const dashed: Line = blk: {
        var line = light;
        line.horizontal = "╌";
        line.vertical = "╎";
        break :blk line;
    };

    /// Thin lines made of dots: `┌┈┐`.
    pub const dotted: Line = blk: {
        var line = light;
        line.horizontal = "┈";
        line.vertical = "┊";
        break :blk line;
    };

    /// ASCII only: `+-+`.
    pub const ascii: Line = .{
        .horizontal = "-",
        .vertical = "|",
        .top_left = "+",
        .top_right = "+",
        .bottom_left = "+",
        .bottom_right = "+",
        .tee_right = "+",
        .tee_left = "+",
        .tee_down = "+",
        .tee_up = "+",
        .cross = "+",
    };
};

/// Where a title or a line of text goes in its space.
pub const Alignment = enum {
    /// At the start.
    left,
    /// In the middle. An odd spare cell goes to the right.
    centre,
    /// At the end.
    right,
};

/// Colours that change in equal steps from one to the next.
pub const Gradient = struct {
    /// The colours, from the first cell to the last. The caller keeps the slice.
    stops: []const Rgb,

    /// Gives the colour of one cell of a row of cells.
    ///
    /// ```zig
    /// const fire: draw.Gradient = .{ .stops = &.{ .{ .r = 255, .g = 0, .b = 0 }, .{ .r = 255, .g = 220, .b = 0 } } };
    /// const colour = fire.at(5, 11); // half of the way
    /// ```
    ///
    /// Returns the first stop for cell 0 and the last stop for the last cell.
    /// Asserts that `stops` is not empty.
    pub fn at(
        /// The colours.
        gradient: Gradient,
        /// The cell. A value past the end gives the last stop.
        index: usize,
        /// The number of cells in the row.
        count: usize,
    ) Rgb {
        std.debug.assert(gradient.stops.len > 0);
        const last = gradient.stops.len - 1;
        if (last == 0 or count < 2) return gradient.stops[0];
        if (index >= count - 1) return gradient.stops[last];

        // The position in steps between stops, as a part of `count - 1`.
        const scaled = @as(u64, index) * last;
        const span: u64 = count - 1;
        const stop: usize = @intCast(scaled / span);
        const rest = scaled % span;
        const from = gradient.stops[stop];
        const to = gradient.stops[stop + 1];

        return .{
            .r = mix(from.r, to.r, rest, span),
            .g = mix(from.g, to.g, rest, span),
            .b = mix(from.b, to.b, rest, span),
        };
    }

    /// Gives the value that is `part / whole` of the way from `from` to `to`.
    fn mix(from: u8, to: u8, part: u64, whole: u64) u8 {
        return @intCast((from * (whole - part) + to * part + whole / 2) / whole);
    }
};

/// The characters of a progress bar. Each one must be one cell wide.
pub const Fill = struct {
    /// A full cell.
    full: []const u8,
    /// An empty cell.
    empty: []const u8,
    /// Cells that are partly full, from the least to the most. It can be empty,
    /// and the bar then moves in steps of one cell.
    partial: []const []const u8 = &.{},

    /// Solid blocks, in steps of an eighth of a cell: `██▌  `.
    pub const blocks: Fill = .{
        .full = "█",
        .empty = " ",
        .partial = &.{ "▏", "▎", "▍", "▌", "▋", "▊", "▉" },
    };

    /// Solid blocks on a light background: `██░░░`.
    pub const shades: Fill = .{ .full = "█", .empty = "░" };

    /// A thick line on a thin line: `━━───`.
    pub const line: Fill = .{ .full = "━", .empty = "─" };

    /// ASCII only: `##---`.
    pub const ascii: Fill = .{ .full = "#", .empty = "-" };
};

/// The frames of an animation that shows that work continues. Each frame is one
/// cell wide.
pub const Spinner = struct {
    /// The frames, in order. It is not empty.
    frames: []const []const u8,

    /// Dots of a Braille cell that turn.
    pub const dots: Spinner = .{ .frames = &.{ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" } };

    /// A quarter of a circle that turns.
    pub const arc: Spinner = .{ .frames = &.{ "◜", "◠", "◝", "◞", "◡", "◟" } };

    /// ASCII only: a bar that turns.
    pub const ascii: Spinner = .{ .frames = &.{ "|", "/", "-", "\\" } };

    /// Gives the frame for a count of steps. The animation starts again after the
    /// last frame.
    ///
    /// ```zig
    /// try terminal.writer.print("\r{s} loading", .{draw.Spinner.dots.frame(step)});
    /// ```
    ///
    /// Returns the characters of the frame.
    pub fn frame(
        /// The animation.
        spinner: Spinner,
        /// The number of steps since the start.
        step: usize,
    ) []const u8 {
        return spinner.frames[step % spinner.frames.len];
    }
};

/// Gives the number of cells that `text` takes on a terminal.
///
/// ```zig
/// const width = stdx.Io.Terminal.draw.textWidth("héllo 世界"); // 10
/// ```
///
/// East Asian wide characters and most emoji take 2 cells. Combining marks take
/// none. A control character or a byte that is not UTF-8 counts as 1 cell,
/// because the functions here write one character in its place. The tables are
/// short, so a rare character or a joined emoji can get a wrong width.
pub fn textWidth(
    /// UTF-8 text without escape codes.
    text: []const u8,
) usize {
    var width: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const glyph = nextGlyph(text[index..]);
        width += glyph.width;
        index += glyph.len;
    }

    return width;
}

/// One character of a text, as it goes on the screen.
const Glyph = struct {
    /// What to write.
    bytes: []const u8,
    /// The number of bytes of the text that it replaces.
    len: usize,
    /// The number of cells: 0, 1 or 2.
    width: u2,
};

/// Reads the first character of `text`, which is not empty.
fn nextGlyph(text: []const u8) Glyph {
    const invalid: Glyph = .{ .bytes = "\u{FFFD}", .len = 1, .width = 1 };
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return invalid;
    if (len > text.len) return invalid;
    const code = std.unicode.utf8Decode(text[0..len]) catch return invalid;
    // A control character could move the cursor or start an escape code.
    if (code < 0x20 or (code >= 0x7f and code < 0xa0)) return .{ .bytes = " ", .len = len, .width = 1 };

    return .{ .bytes = text[0..len], .len = len, .width = codeWidth(code) };
}

/// Gives the number of cells of a code point that is not a control character.
fn codeWidth(code: u21) u2 {
    return switch (code) {
        // Combining marks, joiners and variation selectors.
        0x0300...0x036f, 0x1ab0...0x1aff, 0x1dc0...0x1dff, 0x200b...0x200f => 0,
        0x20d0...0x20ff, 0xfe00...0xfe0f, 0xfe20...0xfe2f, 0xe0100...0xe01ef => 0,
        // East Asian wide and full width characters, and emoji.
        0x1100...0x115f, 0x2e80...0x303e, 0x3041...0x33ff, 0x3400...0x4dbf => 2,
        0x4e00...0x9fff, 0xa000...0xa4cf, 0xac00...0xd7a3, 0xf900...0xfaff => 2,
        0xfe30...0xfe4f, 0xff00...0xff60, 0xffe0...0xffe6, 0x1f300...0x1f64f => 2,
        0x1f900...0x1f9ff, 0x20000...0x3fffd => 2,
        // lint:allow switch_else: each other code point takes one cell.
        else => 1,
    };
}

/// Writes as much of `text` as fits in `width_max` cells, and returns that number
/// of cells.
fn writeClipped(terminal: Io.Terminal, text: []const u8, width_max: usize, style: Style) Error!usize {
    var width: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const glyph = nextGlyph(text[index..]);
        if (width + glyph.width > width_max) break;
        try terminal_module.writeStyled(terminal, style, glyph.bytes);
        width += glyph.width;
        index += glyph.len;
    }

    return width;
}

/// Writes `glyph` `count` times, with one style for all of them.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeRepeated(terminal, "═", 20, .{ .dim = true });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeRepeated(
    /// Gets the text.
    terminal: Io.Terminal,
    /// Usually one character.
    glyph: []const u8,
    /// The number of copies. 0 writes nothing.
    count: usize,
    /// How they look.
    style: Style,
) Error!void {
    var buffer: [128]u8 = undefined;
    // A buffer of copies needs one style code for many copies, not one for each.
    const per_write = if (glyph.len == 0 or glyph.len > buffer.len) 0 else buffer.len / glyph.len;
    if (per_write == 0) {
        for (0..count) |_| try terminal_module.writeStyled(terminal, style, glyph);
        return;
    }
    for (0..@min(per_write, count)) |copy| @memcpy(buffer[copy * glyph.len ..][0..glyph.len], glyph);

    var rest = count;
    while (rest > 0) {
        const copies = @min(per_write, rest);
        try terminal_module.writeStyled(terminal, style, buffer[0 .. copies * glyph.len]);
        rest -= copies;
    }
}

/// The parts of a line with a title in it.
const Edge = struct {
    left: []const u8 = "",
    fill: []const u8,
    right: []const u8 = "",
    title: []const u8,
    alignment: Alignment,
    style: Style,
    title_style: Style,
};

/// Writes `edge`, `width` cells wide. The title has a space on each side, and one
/// cell of the line before and after it.
fn writeEdge(terminal: Io.Terminal, width: usize, edge: Edge) Error!void {
    const ends = textWidth(edge.left) + textWidth(edge.right);
    if (width < ends) return;
    const inner = width - ends;
    try writeRepeated(terminal, edge.left, 1, edge.style);

    // 4 cells: the line and the space, on each side of the title.
    const room = inner -| 4;
    const title_width = @min(textWidth(edge.title), room);
    if (title_width == 0) {
        try writeRepeated(terminal, edge.fill, inner, edge.style);
    } else {
        const spare = room - title_width;
        const before: usize = switch (edge.alignment) {
            .left => 0,
            .centre => spare / 2,
            .right => spare,
        };
        try writeRepeated(terminal, edge.fill, before + 1, edge.style);
        try terminal.writer.writeByte(' ');
        const written = try writeClipped(terminal, edge.title, title_width, edge.title_style);
        try terminal.writer.writeByte(' ');
        // A wide character that does not fit leaves a cell for the line.
        try writeRepeated(terminal, edge.fill, inner - before - written - 3, edge.style);
    }
    try writeRepeated(terminal, edge.right, 1, edge.style);
}

/// How `writeRule` draws.
pub const RuleOptions = struct {
    /// The kind of line.
    line: Line = .light,
    /// Text in the line. It is cut when it is too long.
    title: []const u8 = "",
    /// Where the title goes.
    alignment: Alignment = .left,
    /// How the line looks.
    style: Style = .{},
    /// How the title looks.
    title_style: Style = .{},
};

/// Writes a line from left to right, to separate parts of the output, and then a
/// new line.
///
/// ```zig
/// // ── Tests ─────────
/// try stdx.Io.Terminal.draw.writeRule(terminal, 18, .{ .title = "Tests" });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeRule(
    /// Gets the line.
    terminal: Io.Terminal,
    /// The number of cells.
    width: u16,
    /// How it looks.
    options: RuleOptions,
) Error!void {
    try writeEdge(terminal, width, .{
        .fill = options.line.horizontal,
        .title = options.title,
        .alignment = options.alignment,
        .style = options.style,
        .title_style = options.title_style,
    });
    try terminal.writer.writeByte('\n');
}

/// A box that you write one line at a time: `top`, then `row` and `divider`, and
/// then `bottom`. Use it when you do not have all the rows at the start. Use
/// `writeBox` when you do.
///
/// ```zig
/// const box: stdx.Io.Terminal.draw.Box = .{ .width = 30, .line = .double };
/// try box.top(terminal, "Jobs");
/// try box.row(terminal, "compile");
/// try box.divider(terminal);
/// try box.row(terminal, "test");
/// try box.bottom(terminal);
/// ```
pub const Box = struct {
    /// The number of cells, with the two sides. Less than 2 writes nothing.
    width: u16,
    /// The kind of line.
    line: Line = .rounded,
    /// The empty cells between each side and the text.
    padding: u16 = 1,
    /// Where the text of a row goes.
    alignment: Alignment = .left,
    /// Where the title goes.
    title_alignment: Alignment = .left,
    /// How the lines look.
    style: Style = .{},
    /// How the title looks.
    title_style: Style = .{},
    /// How the text of a row looks.
    text_style: Style = .{},
    /// Writes a new line after each part. Set it to `false` when you move the
    /// cursor yourself.
    newline: bool = true,

    /// Writes the top line.
    ///
    /// ```zig
    /// try box.top(terminal, "Jobs");
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn top(
        /// The box.
        box: Box,
        /// Gets the line.
        terminal: Io.Terminal,
        /// Text in the line, or `""`.
        title: []const u8,
    ) Error!void {
        try box.edge(terminal, box.line.top_left, box.line.top_right, title);
    }

    /// Writes one line of text between the sides. A text that is too long is cut.
    ///
    /// ```zig
    /// try box.row(terminal, "compile");
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn row(
        /// The box.
        box: Box,
        /// Gets the line.
        terminal: Io.Terminal,
        /// One line of UTF-8. A control character, such as `\n`, shows as a space.
        text: []const u8,
    ) Error!void {
        if (box.width < 2) return;
        const inner: usize = box.width - 2;
        const padding = @min(box.padding, inner / 2);
        const room = inner - padding * 2;
        const spare = room - @min(textWidth(text), room);
        const before: usize = switch (box.alignment) {
            .left => 0,
            .centre => spare / 2,
            .right => spare,
        };

        try writeRepeated(terminal, box.line.vertical, 1, box.style);
        try writeRepeated(terminal, " ", padding + before, .{});
        const written = try writeClipped(terminal, text, room - before, box.text_style);
        try writeRepeated(terminal, " ", room - before - written + padding, .{});
        try writeRepeated(terminal, box.line.vertical, 1, box.style);
        if (box.newline) try terminal.writer.writeByte('\n');
    }

    /// Writes a line across the box, between two rows.
    ///
    /// ```zig
    /// try box.divider(terminal);
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn divider(
        /// The box.
        box: Box,
        /// Gets the line.
        terminal: Io.Terminal,
    ) Error!void {
        try box.edge(terminal, box.line.tee_right, box.line.tee_left, "");
    }

    /// Writes the bottom line.
    ///
    /// ```zig
    /// try box.bottom(terminal);
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn bottom(
        /// The box.
        box: Box,
        /// Gets the line.
        terminal: Io.Terminal,
    ) Error!void {
        try box.edge(terminal, box.line.bottom_left, box.line.bottom_right, "");
    }

    /// Writes a horizontal line of the box.
    fn edge(box: Box, terminal: Io.Terminal, left: []const u8, right: []const u8, title: []const u8) Error!void {
        if (box.width < 2) return;
        try writeEdge(terminal, box.width, .{
            .left = left,
            .fill = box.line.horizontal,
            .right = right,
            .title = title,
            .alignment = box.title_alignment,
            .style = box.style,
            .title_style = box.title_style,
        });
        if (box.newline) try terminal.writer.writeByte('\n');
    }
};

/// How `writeBox` draws. The fields with the names of `Box` mean the same.
pub const BoxOptions = struct {
    /// Text in the top line.
    title: []const u8 = "",
    /// The number of cells, with the sides. `null` fits the box to its text.
    width: ?u16 = null,
    /// The kind of line.
    line: Line = .rounded,
    /// The empty cells between each side and the text.
    padding: u16 = 1,
    /// Where each row goes.
    alignment: Alignment = .left,
    /// Where the title goes.
    title_alignment: Alignment = .left,
    /// How the lines look.
    style: Style = .{},
    /// How the title looks.
    title_style: Style = .{},
    /// How the rows look.
    text_style: Style = .{},
    /// The cell of the top left corner. `null` starts at the cursor. A terminal
    /// without escape codes cannot move, so it gets the box at the cursor.
    at: ?Position = null,
};

/// Writes a box around some rows of text.
///
/// ```zig
/// // ╭─ Result ───────╮
/// // │ 3 tests passed │
/// // │ 0 failed       │
/// // ╰────────────────╯
/// try stdx.Io.Terminal.draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeBox(
    /// Gets the box.
    terminal: Io.Terminal,
    /// One entry for each row. It can be empty.
    rows: []const []const u8,
    /// How it looks.
    options: BoxOptions,
) Error!void {
    const at: ?Position = if (terminal.mode == .escape_codes) options.at else null;
    const box: Box = .{
        .width = options.width orelse fitWidth(rows, options),
        .line = options.line,
        .padding = options.padding,
        .alignment = options.alignment,
        .title_alignment = options.title_alignment,
        .style = options.style,
        .title_style = options.title_style,
        .text_style = options.text_style,
        .newline = at == null,
    };

    var position = at orelse Position{};
    if (at != null) try terminal_module.moveCursor(terminal, position);
    try box.top(terminal, options.title);
    for (rows) |text| {
        position.row +|= 1;
        if (at != null) try terminal_module.moveCursor(terminal, position);
        try box.row(terminal, text);
    }
    position.row +|= 1;
    if (at != null) try terminal_module.moveCursor(terminal, position);
    try box.bottom(terminal);
}

/// Gives the width of a box that cuts no row and no title.
fn fitWidth(rows: []const []const u8, options: BoxOptions) u16 {
    var content: usize = 0;
    for (rows) |text| content = @max(content, textWidth(text));
    var width = content + @as(usize, options.padding) * 2 + 2;
    // The sides, and the line and the space on each side of the title.
    if (options.title.len > 0) width = @max(width, textWidth(options.title) + 6);

    return std.math.cast(u16, width) orelse std.math.maxInt(u16);
}

/// How `writeProgressBar` draws.
pub const ProgressOptions = struct {
    /// The number of cells of the bar, without the percentage.
    width: u16 = 40,
    /// The characters.
    fill: Fill = .blocks,
    /// How the done part looks. A gradient replaces its foreground.
    style: Style = .{},
    /// How the part that is not done looks.
    empty_style: Style = .{},
    /// Colours along the full width of the bar.
    gradient: ?Gradient = null,
    /// Writes the percentage after the bar, such as ` 42%`.
    percent: bool = false,
};

/// Writes a progress bar, with no new line. To move the bar, write `\r` and then
/// write it again.
///
/// ```zig
/// try terminal.writer.writeByte('\r');
/// try stdx.Io.Terminal.draw.writeProgressBar(terminal, done / total, .{ .percent = true });
/// try terminal.writer.flush();
/// ```
///
/// A cell shows as full only when its work is done, and the percentage rounds
/// down. Thus 100% shows only at the end.
///
/// Errors: those of `writeStyled`.
pub fn writeProgressBar(
    /// Gets the bar.
    terminal: Io.Terminal,
    /// The part that is done, from 0 to 1. A value outside goes to the nearest
    /// limit, and NaN counts as 0.
    fraction: f64,
    /// How it looks.
    options: ProgressOptions,
) Error!void {
    const done: f64 = if (std.math.isNan(fraction)) 0 else std.math.clamp(fraction, 0, 1);
    const steps: usize = options.fill.partial.len + 1;
    const total: usize = @intFromFloat(done * @as(f64, @floatFromInt(options.width * steps)));
    const full = total / steps;
    const part = total % steps;

    try writeCells(terminal, options.fill.full, 0, full, options);
    var used = full;
    if (part > 0) {
        try writeCells(terminal, options.fill.partial[part - 1], full, 1, options);
        used += 1;
    }
    try writeRepeated(terminal, options.fill.empty, options.width - used, options.empty_style);
    if (options.percent) {
        const percent: u8 = @intFromFloat(done * 100);
        try terminal.writer.print(" {d:>3}%", .{percent});
    }
}

/// Writes `count` done cells of a progress bar, from the cell `start`.
fn writeCells(
    terminal: Io.Terminal,
    glyph: []const u8,
    start: usize,
    count: usize,
    options: ProgressOptions,
) Error!void {
    const gradient = options.gradient orelse return writeRepeated(terminal, glyph, count, options.style);
    for (start..start + count) |cell| {
        var style = options.style;
        style.foreground = .{ .rgb = gradient.at(cell, options.width) };
        try terminal_module.writeStyled(terminal, style, glyph);
    }
}

/// Writes `text` with a colour for each cell, from a gradient. It writes no new
/// line. A terminal without 24-bit colour can show other colours.
///
/// ```zig
/// const sunset: stdx.Io.Terminal.draw.Gradient = .{ .stops = &.{
///     .{ .r = 255, .g = 94, .b = 98 },
///     .{ .r = 255, .g = 195, .b = 113 },
/// } };
/// try stdx.Io.Terminal.draw.writeGradient(terminal, "stdx", sunset, .{ .bold = true });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeGradient(
    /// Gets the text.
    terminal: Io.Terminal,
    /// One line of UTF-8. A control character shows as a space.
    text: []const u8,
    /// The colours. Its stops are not empty.
    gradient: Gradient,
    /// The other parts of the style. The gradient replaces the foreground.
    style: Style,
) Error!void {
    const width = textWidth(text);
    var cell: usize = 0;
    var index: usize = 0;
    var coloured = style;
    while (index < text.len) {
        const glyph = nextGlyph(text[index..]);
        // A combining mark has the colour of the character before it.
        if (glyph.width > 0) coloured.foreground = .{ .rgb = gradient.at(cell, width) };
        try terminal_module.writeStyled(terminal, coloured, glyph.bytes);
        cell += glyph.width;
        index += glyph.len;
    }
}

/// The characters of a sparkline, from the lowest to the highest.
pub const Levels = enum {
    /// Blocks of 1 to 8 eighths of a cell: `▁▂▃▄▅▆▇█`.
    blocks,
    /// ASCII only: `_.-=+*#@`.
    ascii,
};

/// How `writeSparkline` draws.
pub const SparklineOptions = struct {
    /// The characters.
    levels: Levels = .blocks,
    /// The value that fills a cell. `null` takes the largest value.
    max: ?u64 = null,
    /// How it looks.
    style: Style = .{},
};

/// Writes a small chart with one cell for each value, and no new line.
///
/// ```zig
/// // ▁▂▄█▄
/// try stdx.Io.Terminal.draw.writeSparkline(terminal, &.{ 0, 1, 3, 7, 3 }, .{});
/// ```
///
/// A value of 0 gets the lowest character. A value above `max` gets the highest.
///
/// Errors: those of `writeStyled`.
pub fn writeSparkline(
    /// Gets the chart.
    terminal: Io.Terminal,
    /// One value for each cell, from left to right. Give only the last values when
    /// there are more than the width of your space.
    values: []const u64,
    /// How it looks.
    options: SparklineOptions,
) Error!void {
    const levels: [8][]const u8 = switch (options.levels) {
        .blocks => .{ "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" },
        .ascii => .{ "_", ".", "-", "=", "+", "*", "#", "@" },
    };
    var max: u64 = options.max orelse 0;
    if (options.max == null) {
        for (values) |value| max = @max(max, value);
    }

    for (values) |value| {
        const level: usize = if (max == 0) 0 else @intCast(@as(u128, @min(value, max)) * 7 / max);
        try terminal_module.writeStyled(terminal, options.style, levels[level]);
    }
}
