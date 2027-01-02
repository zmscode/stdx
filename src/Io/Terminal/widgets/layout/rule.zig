//! Lines and rules: the characters of each style, and a line with a title.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Style = terminal_module.Style;
const Error = terminal_module.StyleError;
const glyph_module = @import("../../screen/glyph.zig");
const nextGlyph = glyph_module.next;
const textWidth = glyph_module.textWidth;

// docs:context const draw = stdx.Io.Terminal.draw;

// docs:context var canvas: @import("../canvas.zig").Canvas = undefined;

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

/// Writes as much of `text` as fits in `width_max` cells, in whole characters.
///
/// ```zig
/// // A name of any length takes at most 12 cells.
/// const cells = try writeClipped(&canvas, "a very long file name", 12, .{});
/// ```
///
/// Returns the number of cells that it wrote.
///
/// Errors: those of `writeStyled`.
pub fn writeClipped(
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
/// ```zig
/// // ── Tests ─────────
/// try writeEdge(&canvas, 18, .{
///     .fill = "─",
///     .title = "Tests",
///     .alignment = .left,
///     .style = .{},
///     .title_style = .{ .bold = true },
/// });
/// try canvas.newline();
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeEdge(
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
