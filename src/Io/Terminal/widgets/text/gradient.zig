//! Text whose colour changes from one end to the other.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Style = terminal_module.Style;
const Rgb = terminal_module.Rgb;
const Error = terminal_module.StyleError;
const glyph_module = @import("../../screen/glyph.zig");
const nextGlyph = glyph_module.next;
const textWidth = glyph_module.textWidth;

// docs:context const draw = stdx.Io.Terminal.draw;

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
