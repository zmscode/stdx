//! A bar from a centre line to the left or the right: a change from a baseline.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;

/// The characters of a diverging bar. Each one takes one cell, and a half is
/// empty for a set with no half cells.
///
/// ```zig
/// const options: draw.DivergingOptions = .{ .width = 29, .max = 0.25, .glyphs = .ascii };
/// ```
pub const DivergingGlyphs = struct {
    /// A cell of the bar.
    bar: []const u8,
    /// The end of a bar to the left: the right half of a cell.
    half_left: []const u8 = "",
    /// The end of a bar to the right: the left half of a cell.
    half_right: []const u8 = "",
    /// The line of no change.
    centre: []const u8,
    /// The last cell of a bar to the left that is too long.
    beyond_left: []const u8,
    /// The last cell of a bar to the right that is too long.
    beyond_right: []const u8,

    /// Blocks, half blocks and triangles.
    pub const unicode: DivergingGlyphs = .{
        .bar = "█",
        .half_left = "▐",
        .half_right = "▌",
        .centre = "│",
        .beyond_left = "◀",
        .beyond_right = "▶",
    };

    /// ASCII only.
    pub const ascii: DivergingGlyphs = .{ .bar = "=", .centre = "|", .beyond_left = "<", .beyond_right = ">" };
};

/// How `writeDivergingBar` draws.
///
/// ```zig
/// const options: draw.DivergingOptions = .{ .width = 29, .max = 0.25 };
/// ```
pub const DivergingOptions = struct {
    /// The cells of the whole bar. Each side gets half of what the centre leaves.
    width: u16,
    /// The value that fills one side. Rows with one `max` share a scale.
    max: f64,
    /// The characters.
    glyphs: DivergingGlyphs = .unicode,
    /// How a bar of a value below 0 looks.
    left_style: Style = .{},
    /// How a bar of a value above 0 looks.
    right_style: Style = .{},
    /// How the centre line looks.
    centre_style: Style = .{ .dim = true },
};

/// Writes exactly `width` cells, with no new line. A value below 0 goes to the
/// left. The nearest number of half cells shows, or of cells with no halves, so a
/// very small change shows no bar.
/// Write the sign and the words yourself.
///
/// ```zig
/// //        ███████│
/// try stdx.Io.Terminal.draw.writeDivergingBar(terminal, -0.124, .{ .width = 29, .max = 0.25 });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeDivergingBar(
    /// A `std.Io.Terminal`, or a `Region` of one line.
    target: anytype,
    /// The change. NaN shows no bar.
    value: f64,
    /// How it looks.
    options: DivergingOptions,
) Error!void {
    if (options.width == 0) return;
    var canvas: Canvas = .of(target);
    const half: usize = (options.width - 1) / 2;
    const size = @abs(value);
    const has_halves = options.glyphs.half_left.len > 0 and options.glyphs.half_right.len > 0;
    // The length of the bar, in halves of a cell.
    var halves: usize = 0;
    if (size > 0 and options.max > 0) {
        const part = @min(size / options.max, 1);
        const steps: usize = if (has_halves) 2 else 1;
        const count: usize = @intFromFloat(@round(part * @as(f64, @floatFromInt(half * steps))));
        halves = count * (2 / steps);
    }
    const is_beyond = options.max > 0 and size > options.max and half > 0;
    if (is_beyond) halves = half * 2;
    const cells = (halves + 1) / 2;
    const left = if (value < 0) cells else 0;
    const right = if (value > 0) cells else 0;
    const has_half = halves % 2 == 1;

    try canvas.repeat(" ", half - left, .{});
    if (left > 0) {
        if (is_beyond) try canvas.text(options.glyphs.beyond_left, options.left_style);
        if (has_half) try canvas.text(options.glyphs.half_left, options.left_style);
        const taken = @intFromBool(is_beyond) + @as(usize, @intFromBool(has_half));
        try canvas.repeat(options.glyphs.bar, left - taken, options.left_style);
    }
    try canvas.text(options.glyphs.centre, options.centre_style);
    if (right > 0) {
        const taken = @intFromBool(is_beyond) + @as(usize, @intFromBool(has_half));
        try canvas.repeat(options.glyphs.bar, right - taken, options.right_style);
        if (has_half) try canvas.text(options.glyphs.half_right, options.right_style);
        if (is_beyond) try canvas.text(options.glyphs.beyond_right, options.right_style);
    }
    // An even width leaves one cell more at the right.
    try canvas.repeat(" ", options.width - 1 - half - right, .{});
}
