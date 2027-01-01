//! Lines, boxes, progress bars, gradients, sparklines and spinners made of text.
//! Also lists, tables and scrollbars.
//!
//! Most functions that write take a target: a `std.Io.Terminal`, from the position
//! of the cursor, or a `Region` of a `Screen`, from its top left cell.
//! `writeList`, `writeTable`, `listRows` and `writeScrollbar` take a `Region`
//! only. A terminal without colour, a pipe or a file gets the same characters
//! without the colours and styles. Each set of characters has an `ascii` form, for an output that cannot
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
const terminal_module = @import("../terminal.zig");
const Region = @import("../screen/Region.zig");
const list_module = @import("list.zig");
const scrollbar_module = @import("scrollbar.zig");
const Canvas = @import("canvas.zig").Canvas;

const Style = terminal_module.Style;
const Rgb = terminal_module.Rgb;
const Position = terminal_module.Position;

pub const writeScrollbar = scrollbar_module.writeScrollbar;
pub const ScrollbarOptions = scrollbar_module.ScrollbarOptions;
pub const Scroll = scrollbar_module.Scroll;
pub const writeList = list_module.writeList;
pub const listRows = list_module.listRows;
pub const Row = list_module.Row;
pub const Rows = list_module.Rows;
pub const writeTable = list_module.writeTable;
pub const ListOptions = list_module.ListOptions;
pub const TableOptions = list_module.TableOptions;

/// The errors of the functions that draw: those of `writeStyled`.
pub const Error = terminal_module.StyleError;

/// The characters of one kind of line, for rules and boxes. Each one must be one
/// cell wide. Use a constant such as `.rounded`, or give your own characters.
///
/// ```zig
/// const box: draw.Box = .{ .width = 20, .line = .heavy };
/// ```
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
///
/// ```zig
/// const alignment: draw.Alignment = .centre;
/// ```
pub const Alignment = enum {
    /// At the start.
    left,
    /// In the middle. An odd spare cell goes to the right.
    centre,
    /// At the end.
    right,
};

/// Colours that change in steps that look equal, from one to the next. It mixes
/// them with `stdx.colour.Rgb.mix`.
///
/// ```zig
/// const grey: draw.Gradient = .{ .stops = &.{ .{ .r = 80, .g = 80, .b = 80 }, .{ .r = 200, .g = 200, .b = 200 } } };
/// ```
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
    /// Returns the first stop for cell 0 and the last stop for the last cell. With a
    /// `count` below 2, or with one stop, it returns the first stop.
    /// Asserts that `stops` is not empty.
    pub fn at(
        /// The colours.
        gradient: Gradient,
        /// The cell. With a `count` of 2 or more, a value past the end gives the last
        /// stop.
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
        const rest: f32 = @floatFromInt(scaled % span);

        return .mix(gradient.stops[stop], gradient.stops[stop + 1], rest / @as(f32, @floatFromInt(span)));
    }
};

/// The characters of a progress bar. Each one must be one cell wide.
///
/// ```zig
/// const dots: draw.Fill = .{ .full = "•", .empty = "·" };
/// ```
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
///
/// ```zig
/// const clock: draw.Spinner = .{ .frames = &.{ "◐", "◓", "◑", "◒" } };
/// ```
pub const Spinner = struct {
    /// The frames, in order. It is not empty: `frame` stops the program in a safe
    /// build when it is.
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

const glyph_module = @import("../screen/glyph.zig");
const nextGlyph = glyph_module.next;
pub const textWidth = glyph_module.textWidth;

/// Writes as much of `text` as fits in `width_max` cells, in whole characters.
/// Returns the number of cells that it wrote.
///
/// Errors: those of `writeStyled`.
fn writeClipped(
    /// Gets the characters.
    canvas: *Canvas,
    /// UTF-8 text.
    text: []const u8,
    /// The most cells.
    width_max: usize,
    /// How the text looks.
    style: Style,
) Error!usize {
    var width: usize = 0;
    var end: usize = 0;
    while (end < text.len) {
        const glyph = nextGlyph(text[end..]);
        if (width + glyph.width > width_max) break;
        width += glyph.width;
        end += glyph.len;
    }
    var index: usize = 0;
    while (index < end) {
        const glyph = nextGlyph(text[index..]);
        try canvas.text(glyph.bytes, style);
        index += glyph.len;
    }

    return width;
}

/// Writes `glyph` `count` times, with one style for all of them. `target` is a
/// `std.Io.Terminal` or a `Region`.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeRepeated(terminal, "═", 20, .{ .dim = true });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeRepeated(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// Usually one character.
    glyph: []const u8,
    /// The number of copies. 0 writes nothing.
    count: usize,
    /// How they look.
    style: Style,
) Error!void {
    var canvas: Canvas = .of(target);
    try canvas.repeat(glyph, count, style);
}

/// The parts of a line with a title in it.
const Edge = struct {
    /// The character at the left end, or `""`.
    left: []const u8 = "",
    /// The character of the line.
    fill: []const u8,
    /// The character at the right end, or `""`.
    right: []const u8 = "",
    /// The text in the line, or `""`.
    title: []const u8,
    /// Where the title goes.
    alignment: Alignment,
    /// How the line looks.
    style: Style,
    /// How the title looks.
    title_style: Style,
};

/// Writes `edge`, `width` cells wide. The title has a space on each side, and one
/// cell of the line before and after it. It writes nothing when `width` has no
/// room for the two ends.
///
/// Errors: those of `writeStyled`.
fn writeEdge(
    /// Gets the line.
    canvas: *Canvas,
    /// The number of cells.
    width: usize,
    /// The characters, the title and the styles.
    edge: Edge,
) Error!void {
    const ends = textWidth(edge.left) + textWidth(edge.right);
    if (width < ends) return;
    const inner = width - ends;
    try canvas.repeat(edge.left, 1, edge.style);

    // 4 cells: the line and the space, on each side of the title.
    const room = inner -| 4;
    const title_width = @min(textWidth(edge.title), room);
    if (title_width == 0) {
        try canvas.repeat(edge.fill, inner, edge.style);
    } else {
        const spare = room - title_width;
        const before: usize = switch (edge.alignment) {
            .left => 0,
            .centre => spare / 2,
            .right => spare,
        };
        try canvas.repeat(edge.fill, before + 1, edge.style);
        try canvas.text(" ", .{});
        const written = try writeClipped(canvas, edge.title, title_width, edge.title_style);
        try canvas.text(" ", .{});
        // A wide character that does not fit leaves a cell for the line.
        try canvas.repeat(edge.fill, inner - before - written - 3, edge.style);
    }
    try canvas.repeat(edge.right, 1, edge.style);
}

/// How `writeRule` draws.
///
/// ```zig
/// const options: draw.RuleOptions = .{ .title = "Tests", .alignment = .centre };
/// ```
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
/// new line. `target` is a `std.Io.Terminal` or a `Region`.
///
/// ```zig
/// // ── Tests ─────────
/// try stdx.Io.Terminal.draw.writeRule(terminal, 18, .{ .title = "Tests" });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeRule(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The number of cells.
    width: u16,
    /// How it looks.
    options: RuleOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    try writeEdge(&canvas, width, .{
        .fill = options.line.horizontal,
        .title = options.title,
        .alignment = options.alignment,
        .style = options.style,
        .title_style = options.title_style,
    });
    try canvas.newline();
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
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// Text in the line, or `""`.
        title: []const u8,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try box.edge(&canvas, box.line.top_left, box.line.top_right, title);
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
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// One line of UTF-8. A control character, such as `\n`, shows as a space.
        text: []const u8,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try box.writeRow(&canvas, text);
    }

    /// Writes a row on a canvas.
    ///
    /// Errors: those of `writeStyled`.
    fn writeRow(
        /// The box.
        box: Box,
        /// Gets the row.
        canvas: *Canvas,
        /// One line of UTF-8.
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

        try canvas.repeat(box.line.vertical, 1, box.style);
        try canvas.repeat(" ", padding + before, .{});
        const written = try writeClipped(canvas, text, room - before, box.text_style);
        try canvas.repeat(" ", room - before - written + padding, .{});
        try canvas.repeat(box.line.vertical, 1, box.style);
        if (box.newline) try canvas.newline();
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
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try box.edge(&canvas, box.line.tee_right, box.line.tee_left, "");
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
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try box.edge(&canvas, box.line.bottom_left, box.line.bottom_right, "");
    }

    /// Writes a horizontal line of the box.
    ///
    /// Errors: those of `writeStyled`.
    fn edge(
        /// The box.
        box: Box,
        /// Gets the line.
        canvas: *Canvas,
        /// The character at the left end.
        left: []const u8,
        /// The character at the right end.
        right: []const u8,
        /// Text in the line, or `""`.
        title: []const u8,
    ) Error!void {
        if (box.width < 2) return;
        try writeEdge(canvas, box.width, .{
            .left = left,
            .fill = box.line.horizontal,
            .right = right,
            .title = title,
            .alignment = box.title_alignment,
            .style = box.style,
            .title_style = box.title_style,
        });
        if (box.newline) try canvas.newline();
    }
};

/// How `writeBox` draws. The fields with the names of `Box` mean the same.
///
/// ```zig
/// const options: draw.BoxOptions = .{ .title = "Result", .width = 30 };
/// ```
pub const BoxOptions = struct {
    /// Text in the top line.
    title: []const u8 = "",
    /// The number of cells, with the sides. `null` fits the box to its text.
    width: ?u16 = null,
    /// The number of lines, with the top and the bottom. Empty rows fill it, and
    /// rows that do not fit are lost. `null` fits the box to its rows.
    height: ?u16 = null,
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
    /// The cell of the top left corner: of the screen for a terminal, and of the
    /// region for a region. `null` starts at the cursor. A terminal without escape
    /// codes cannot move, so it gets the box at the cursor.
    at: ?Position = null,
};

/// Writes a box around some rows of text. `target` is a `std.Io.Terminal` or a
/// `Region`. A `height` below 2 or a width below 2 writes nothing.
///
/// ```zig
/// // ╭─ Result ───────╮
/// // │ 3 tests passed │
/// // │ 0 failed       │
/// // ╰────────────────╯
/// try stdx.Io.Terminal.draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
///
/// // A panel that fills a region of a screen.
/// try stdx.Io.Terminal.draw.writeBox(area, files, .{ .width = area.columns, .height = area.rows });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeBox(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// One entry for each row. It can be empty.
    rows: []const []const u8,
    /// How it looks.
    options: BoxOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    try writeBoxOn(&canvas, rows, options);
}

/// Writes a box on a canvas.
///
/// Errors: those of `writeStyled`.
fn writeBoxOn(
    /// Gets the box.
    canvas: *Canvas,
    /// One entry for each row.
    rows: []const []const u8,
    /// How it looks.
    options: BoxOptions,
) Error!void {
    const count: usize = if (options.height) |height| height -| 2 else rows.len;
    if (options.height) |height| {
        if (height < 2) return;
    }
    const at: ?Position = if (canvas.canMove()) options.at else null;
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
    if (at != null) try canvas.moveTo(position);
    try box.edge(canvas, box.line.top_left, box.line.top_right, options.title);
    for (0..count) |index| {
        position.row +|= 1;
        if (at != null) try canvas.moveTo(position);
        try box.writeRow(canvas, if (index < rows.len) rows[index] else "");
    }
    position.row +|= 1;
    if (at != null) try canvas.moveTo(position);
    try box.edge(canvas, box.line.bottom_left, box.line.bottom_right, "");
}

/// Gives the width of a box that cuts no row and no title, at most the largest
/// `u16`.
fn fitWidth(
    /// The rows of the box.
    rows: []const []const u8,
    /// The title and the padding.
    options: BoxOptions,
) u16 {
    var content: usize = 0;
    for (rows) |text| content = @max(content, textWidth(text));
    var width = content + @as(usize, options.padding) * 2 + 2;
    // The sides, and the line and the space on each side of the title.
    if (options.title.len > 0) width = @max(width, textWidth(options.title) + 6);

    return std.math.cast(u16, width) orelse std.math.maxInt(u16);
}

/// How `writeProgressBar` draws.
///
/// ```zig
/// const options: draw.ProgressOptions = .{ .width = 30, .fill = .shades, .percent = true };
/// ```
pub const ProgressOptions = struct {
    /// The number of cells of the bar, without the percentage. `null` fills a
    /// region, and gives 40 cells on a terminal.
    width: ?u16 = null,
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

/// Writes a progress bar, with no new line. To move the bar on a terminal, write
/// `\r` and then write it again. `target` is a `std.Io.Terminal` or a `Region`.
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
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The part that is done, from 0 to 1. A value outside goes to the nearest
    /// limit, and NaN counts as 0.
    fraction: f64,
    /// How it looks.
    options: ProgressOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    const done: f64 = if (std.math.isNan(fraction)) 0 else std.math.clamp(fraction, 0, 1);
    const width = options.width orelse barWidth(&canvas, options.percent);
    const steps: usize = options.fill.partial.len + 1;
    const total: usize = @intFromFloat(done * @as(f64, @floatFromInt(width * steps)));
    const full = total / steps;
    const part = total % steps;

    try writeCells(&canvas, options.fill.full, .{ .start = 0, .count = full, .width = width }, options);
    var used = full;
    if (part > 0) {
        const cells: Cells = .{ .start = full, .count = 1, .width = width };
        try writeCells(&canvas, options.fill.partial[part - 1], cells, options);
        used += 1;
    }
    try canvas.repeat(options.fill.empty, width - used, options.empty_style);
    if (options.percent) {
        var buffer: [8]u8 = undefined;
        const percent: u8 = @intFromFloat(done * 100);
        // The text is at most ` 100%`, so it fits.
        const label = std.fmt.bufPrint(&buffer, " {d:>3}%", .{percent}) catch unreachable;
        try canvas.text(label, .{});
    }
}

/// Gives the width of a bar that has no width of its own.
fn barWidth(
    /// The target of the bar.
    canvas: *const Canvas,
    /// `true` when the percentage needs room.
    percent: bool,
) u16 {
    return switch (canvas.*) {
        .terminal => 40,
        // 5 cells for the percentage.
        .region => |pane| pane.region.columns -| @as(u16, if (percent) 5 else 0),
    };
}

/// Some done cells of a progress bar.
const Cells = struct {
    /// The first cell.
    start: usize,
    /// The number of cells.
    count: usize,
    /// The width of the whole bar, for the gradient.
    width: usize,
};

/// Writes done cells of a progress bar.
///
/// Errors: those of `writeStyled`.
fn writeCells(
    /// Gets the cells.
    canvas: *Canvas,
    /// The character of a cell.
    glyph: []const u8,
    /// Which cells, and the width of the bar.
    cells: Cells,
    /// The styles and the gradient.
    options: ProgressOptions,
) Error!void {
    const gradient = options.gradient orelse return canvas.repeat(glyph, cells.count, options.style);
    for (cells.start..cells.start + cells.count) |cell| {
        var style = options.style;
        style.foreground = .{ .rgb = gradient.at(cell, cells.width) };
        try canvas.text(glyph, style);
    }
}

/// Writes `text` with a colour for each cell, from a gradient. It writes no new
/// line. `target` is a `std.Io.Terminal` or a `Region`. A terminal without 24-bit
/// colour can show other colours.
///
/// A `gradient` with no stops stops the program in a safe build, unless `text` has
/// no cells.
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
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// One line of UTF-8. A control character shows as a space.
    text: []const u8,
    /// The colours. Its stops are not empty.
    gradient: Gradient,
    /// The other parts of the style. The gradient replaces the foreground.
    style: Style,
) Error!void {
    var canvas: Canvas = .of(target);
    const width = textWidth(text);
    var cell: usize = 0;
    var index: usize = 0;
    var coloured = style;
    while (index < text.len) {
        const glyph = nextGlyph(text[index..]);
        // A combining mark has the colour of the character before it.
        if (glyph.width > 0) coloured.foreground = .{ .rgb = gradient.at(cell, width) };
        try canvas.text(glyph.bytes, coloured);
        cell += glyph.width;
        index += glyph.len;
    }
}

/// The characters of a sparkline, from the lowest to the highest. A sparkline is a
/// chart in one line of text.
///
/// ```zig
/// const levels: draw.Levels = .ascii;
/// ```
pub const Levels = enum {
    /// Blocks of 1 to 8 eighths of a cell: `▁▂▃▄▅▆▇█`.
    blocks,
    /// ASCII only: `_.-=+*#@`.
    ascii,
};

/// How `writeSparkline` draws.
///
/// ```zig
/// const options: draw.SparklineOptions = .{ .max = 100 };
/// ```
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
/// With a largest value or a `max` of 0, each value gets the lowest character.
/// `target` is a `std.Io.Terminal` or a `Region`.
///
/// Errors: those of `writeStyled`.
pub fn writeSparkline(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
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

    var canvas: Canvas = .of(target);
    for (values) |value| {
        const level: usize = if (max == 0) 0 else @intCast(@as(u128, @min(value, max)) * 7 / max);
        try canvas.text(levels[level], options.style);
    }
}
