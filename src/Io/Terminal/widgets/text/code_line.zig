//! One line of code on a canvas: token styles, marked parts, tabs and a cut at the
//! sides. Control characters never go to the output.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const glyph_module = @import("../../screen/glyph.zig");
const highlight = @import("highlight.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const Canvas = @import("../canvas.zig").Canvas;
// docs:context var canvas: Canvas = undefined;

/// A part of a line, in bytes.
///
/// ```zig
/// const range: Range = .{ .start = 4, .end = 6 };
/// ```
pub const Range = struct {
    /// The first byte.
    start: usize,
    /// The byte after the last one.
    end: usize,
};

/// How `writeCodeLine` writes.
///
/// ```zig
/// const options: LineOptions = .{ .width = 40 };
/// ```
pub const LineOptions = struct {
    /// The most cells.
    width: usize,
    /// The style of all of the line.
    style: Style = .{},
    /// The tokens of the line, in order.
    tokens: []const highlight.Token = &.{},
    /// The styles of the tokens.
    theme: highlight.Theme = .{},
    /// Parts that stand out, in order.
    marks: []const Range = &.{},
    /// Goes over the style of a marked part.
    mark_style: Style = .{},
    /// The cells between two tab stops. 0 shows a tab as one space.
    tab_width: u8 = 4,
    /// The cells at the left that are out of sight.
    skip: usize = 0,
    /// Shows at the right side when the line is cut. `""` shows nothing.
    cut_mark: []const u8 = "…",
    /// Writes spaces in `style` up to `width`.
    is_padded: bool = false,
};

/// Bytes with one style, which wait for one write.
const Run = struct {
    /// Gets the bytes.
    canvas: *Canvas,
    /// The bytes.
    buffer: [256]u8 = undefined,
    /// The bytes in use.
    len: usize = 0,
    /// The style of the bytes.
    style: Style = .{},

    /// Adds one character. Errors: those of `writeStyled`.
    fn add(
        /// The run.
        run: *Run,
        /// A whole character, at most as long as the buffer.
        bytes: []const u8,
        /// How it looks.
        style: Style,
    ) Error!void {
        if (run.len + bytes.len > run.buffer.len or !std.meta.eql(run.style, style)) try run.flush();
        if (bytes.len > run.buffer.len) return;
        run.style = style;
        @memcpy(run.buffer[run.len..][0..bytes.len], bytes);
        run.len += bytes.len;
    }

    /// Writes the bytes that wait. Errors: those of `writeStyled`.
    fn flush(
        /// The run.
        run: *Run,
    ) Error!void {
        if (run.len > 0) try run.canvas.text(run.buffer[0..run.len], run.style);
        run.len = 0;
    }
};

/// Puts `top` over `base`. The result has the colours of `top` where it has
/// them, and the attributes of both.
///
/// Returns the style.
///
/// ```zig
/// const style = over(.{ .bold = true }, .{ .foreground = .{ .basic = .cyan } }); // bold and cyan
/// ```
pub fn over(
    /// The style below.
    base: Style,
    /// The style above.
    top: Style,
) Style {
    var style = base;
    if (top.foreground != .default) style.foreground = top.foreground;
    if (top.background != .default) style.background = top.background;
    style.bold = base.bold or top.bold;
    style.dim = base.dim or top.dim;
    style.italic = base.italic or top.italic;
    style.underline = base.underline or top.underline;
    style.strikethrough = base.strikethrough or top.strikethrough;
    style.reverse = base.reverse or top.reverse;

    return style;
}

/// Gives the cells of one character at a cell of the line.
fn cellsOf(
    /// The character.
    glyph: glyph_module.Glyph,
    /// `true` for a tab.
    is_tab: bool,
    /// The cell where it starts.
    column: usize,
    /// The cells between two tab stops.
    tab_width: u8,
) usize {
    if (!is_tab) return glyph.width;

    return if (tab_width == 0) 1 else tab_width - column % tab_width;
}

/// Gives the cells of a line as `writeCodeLine` shows it.
///
/// Returns the number of cells.
///
/// ```zig
/// const cells = lineWidth("\tconst a = 1;", 4); // 4 for the tab, and 12 for the rest
/// ```
pub fn lineWidth(
    /// One line. Any bytes are permitted.
    text: []const u8,
    /// The cells between two tab stops.
    tab_width: u8,
) usize {
    var index: usize = 0;
    var column: usize = 0;
    while (index < text.len) {
        const glyph = glyph_module.next(text[index..]);
        column += cellsOf(glyph, text[index] == '\t', column, tab_width);
        index += glyph.len;
    }

    return column;
}

/// Gives the style of the byte `at`. It moves the two cursors past the ranges
/// that end before it.
fn styleAt(
    /// The tokens, the marks and the styles.
    options: LineOptions,
    /// The byte.
    at: usize,
    /// The first token that can hold the byte.
    token: *usize,
    /// The first mark that can hold the byte.
    mark: *usize,
) Style {
    var style = options.style;
    while (token.* < options.tokens.len and options.tokens[token.*].end <= at) token.* += 1;
    if (token.* < options.tokens.len and options.tokens[token.*].start <= at) {
        style = over(style, options.theme.of(options.tokens[token.*].kind));
    }
    while (mark.* < options.marks.len and options.marks[mark.*].end <= at) mark.* += 1;
    if (mark.* < options.marks.len and options.marks[mark.*].start <= at) style = over(style, options.mark_style);

    return style;
}

/// Writes one line of code from the cursor of the canvas.
///
/// Returns the cells that it used.
///
/// Errors: those of `writeStyled`.
///
/// ```zig
/// // Write a line of source, cut to 40 cells.
/// const used = try writeCodeLine(&canvas, "const a = 1;", .{ .width = 40 });
/// ```
pub fn writeCodeLine(
    /// Gets the line.
    canvas: *Canvas,
    /// One line, with no line end. Any bytes are permitted.
    text: []const u8,
    /// The styles and the width.
    options: LineOptions,
) Error!usize {
    const is_cut = lineWidth(text, options.tab_width) -| options.skip > options.width;
    const mark_width = if (is_cut) glyph_module.textWidth(options.cut_mark) else 0;
    const has_mark = is_cut and mark_width <= options.width;
    const limit = options.width - if (has_mark) mark_width else 0;
    var run: Run = .{ .canvas = canvas };
    var index: usize = 0;
    var column: usize = 0;
    var used: usize = 0;
    var token: usize = 0;
    var mark: usize = 0;
    // Each turn reads at least one byte.
    while (index < text.len and used < limit) {
        const glyph = glyph_module.next(text[index..]);
        const is_tab = text[index] == '\t';
        const cells = cellsOf(glyph, is_tab, column, options.tab_width);
        const style = styleAt(options, index, &token, &mark);
        const hidden = @min(cells, options.skip -| column);
        index += glyph.len;
        column += cells;
        if (hidden == cells and cells > 0) continue;
        if (used + cells - hidden > limit) break;
        // A tab, and a wide character that is half in sight, show as spaces.
        if (is_tab or hidden > 0) {
            for (hidden..cells) |_| try run.add(" ", style);
        } else try run.add(glyph.bytes, style);
        used += cells - hidden;
    }
    if (has_mark) {
        try run.add(options.cut_mark, options.style);
        used += mark_width;
    }
    try run.flush();
    if (options.is_padded) {
        try canvas.repeat(" ", options.width - used, options.style);
        used = options.width;
    }

    return used;
}
