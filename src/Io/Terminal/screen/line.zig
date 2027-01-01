//! Writes one line of a long text: its styles, its tabs and the part that a
//! sideways scroll leaves in sight.

const std = @import("std");
const terminal_module = @import("../terminal.zig");
const Region = @import("Region.zig");
const glyph_module = @import("glyph.zig");
const Span = @import("StyledText.zig").Span;

const Style = terminal_module.Style;

/// How to write a line.
pub const LineOptions = struct {
    /// The style of text with no span.
    style: Style,
    /// The styled parts of the whole text, in order.
    spans: []const Span,
    /// Goes over all other styles.
    mark: ?Style,
    /// The cells between two tab stops. 0 shows a tab as one space.
    tab_width: u8,
    /// The cells at the left that are out of sight.
    skip: usize,
};

/// Writes `line`, a slice of `text`, into the first row of `row`.
///
/// ```zig
/// drawText(row, text, text[start..end], options);
/// ```
pub fn drawText(
    /// Where to write.
    row: Region,
    /// All of the text, which the spans count in.
    text: []const u8,
    /// The line.
    line: []const u8,
    /// The styles and the scroll.
    options: LineOptions,
) void {
    var at = @intFromPtr(line.ptr) - @intFromPtr(text.ptr);
    const end = at + line.len;
    var span = firstSpan(options.spans, at);
    var column: usize = 0;
    // Each turn writes up to the next change of style, or the next tab.
    while (at < end) {
        while (span < options.spans.len and options.spans[span].end <= at) span += 1;
        var until = end;
        var style = options.style;
        if (span < options.spans.len) {
            const next = options.spans[span];
            if (next.start <= at) {
                style = over(style, next.style);
                until = @min(end, next.end);
            } else until = @min(end, next.start);
        }
        if (options.mark) |mark| style = over(style, mark);
        if (std.mem.findScalar(u8, text[at..until], '\t')) |tab| until = at + tab;
        column = write(row, column, options.skip, text[at..until], style);
        at = until;
        if (at < end and text[at] == '\t') {
            column += if (options.tab_width == 0) 1 else options.tab_width - column % options.tab_width;
            at += 1;
        }
    }
}

/// The first span that ends after `at`.
fn firstSpan(spans: []const Span, at: usize) usize {
    var low: usize = 0;
    var high = spans.len;
    while (low < high) {
        const middle = low + (high - low) / 2;
        if (spans[middle].end <= at) low = middle + 1 else high = middle;
    }

    return low;
}

/// Puts `top` over `base`: its colours where it has them, and all attributes.
fn over(base: Style, top: Style) Style {
    var style = base;
    if (top.foreground != .default) style.foreground = top.foreground;
    if (top.background != .default) style.background = top.background;
    style.bold = base.bold or top.bold;
    style.dim = base.dim or top.dim;
    style.italic = base.italic or top.italic;
    style.underline = base.underline or top.underline;
    style.strikethrough = base.strikethrough or top.strikethrough;
    if (top.underline) style.underline_style = top.underline_style;
    if (top.underline_colour != .default) style.underline_colour = top.underline_colour;
    if (top.link.len > 0) style.link = top.link;

    return style;
}

/// Writes `part`, which starts `column` cells from the start of the line, without
/// the cells that `skip` hides. Returns the column after it.
fn write(row: Region, column: usize, skip: usize, part: []const u8, style: Style) usize {
    var rest = part;
    var at = column;
    // A wide character that is half out of sight leaves a blank cell.
    while (at < skip and rest.len > 0) {
        const glyph = glyph_module.next(rest);
        at += glyph.width;
        rest = rest[glyph.len..];
    }
    if (rest.len == 0 or at - skip >= row.columns) return at + glyph_module.textWidth(rest);
    _ = row.printAt(.{ .column = @intCast(at - skip) }, rest, style);

    return at + glyph_module.textWidth(rest);
}
