//! A range plot: where the values of a set of runs are, on a shared scale.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

/// The most cells of a range plot or an axis.
pub const plot_width_max = 512;

/// The five values of one row.
///
/// ```zig
/// const range: draw.Range = .{ .min = 11.2, .low = 11.9, .middle = 12.3, .high = 12.8, .max = 14 };
/// ```
pub const Range = struct {
    /// The smallest value.
    min: f64,
    /// The start of the box, such as the first quarter.
    low: f64,
    /// The middle mark, such as the median.
    middle: f64,
    /// The end of the box.
    high: f64,
    /// The largest value.
    max: f64,
};

/// The characters of a range plot. Each one takes one cell.
///
/// ```zig
/// const options: draw.RangeOptions = .{ .width = 44, .from = 10, .to = 20, .glyphs = .ascii };
/// ```
pub const RangeGlyphs = struct {
    /// The end at the smallest value.
    start: []const u8,
    /// The end at the largest value.
    end: []const u8,
    /// The line outside the box.
    whisker: []const u8,
    /// A cell of the box.
    box: []const u8,
    /// The middle mark.
    middle: []const u8,
    /// A mark of the axis.
    tick: []const u8,
    /// The line of the axis.
    axis: []const u8,

    /// Lines and a shaded box.
    pub const unicode: RangeGlyphs = .{
        .start = "├",
        .end = "┤",
        .whisker = "─",
        .box = "▒",
        .middle = "┃",
        .tick = "┴",
        .axis = "─",
    };

    /// ASCII only.
    pub const ascii: RangeGlyphs = .{
        .start = "|",
        .end = "|",
        .whisker = "-",
        .box = "#",
        .middle = "O",
        .tick = "+",
        .axis = "-",
    };
};

/// How `writeRange` and `writeAxis` draw.
///
/// ```zig
/// const options: draw.RangeOptions = .{ .width = 44, .from = 10, .to = 20 };
/// ```
pub const RangeOptions = struct {
    /// The cells of the plot, at most `plot_width_max`.
    width: u16,
    /// The value at the first cell.
    from: f64,
    /// The value at the last cell.
    to: f64,
    /// The characters.
    glyphs: RangeGlyphs = .unicode,
    /// How the line and its ends look.
    style: Style = .{},
    /// How the box looks.
    box_style: Style = .{},
    /// How the middle mark looks.
    middle_style: Style = .{ .bold = true },
    /// Text after the last label of an axis, such as ` ms`.
    unit: []const u8 = "",
    /// The empty cells before each line of an axis.
    indent: u16 = 0,
};

/// Gives the cell of a value, from 0. A value outside the scale goes to an end.
fn cellOf(
    /// The value.
    value: f64,
    /// The scale and the width, which is not 0.
    options: RangeOptions,
) usize {
    const span = options.to - options.from;
    if (!(span > 0) or !(value > options.from)) return 0;
    const part = @min((value - options.from) / span, 1);
    const last: usize = @min(options.width, plot_width_max) - 1;

    return @intFromFloat(@round(part * @as(f64, @floatFromInt(last))));
}

/// Writes one row of exactly `width` cells, with no new line. The middle mark
/// shows over the other parts, so it does not go away in a small box.
///
/// ```zig
/// // ├──▒▒┃▒▒────┤
/// try stdx.Io.Terminal.draw.writeRange(terminal, range, .{ .width = 44, .from = 10, .to = 20 });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeRange(
    /// A `std.Io.Terminal`, or a `Region` of one line.
    target: anytype,
    /// The five values.
    range: Range,
    /// The scale and the look.
    options: RangeOptions,
) Error!void {
    if (options.width == 0) return;
    var canvas: Canvas = .of(target);
    const first = cellOf(range.min, options);
    const last = cellOf(range.max, options);
    const low = cellOf(range.low, options);
    const high = cellOf(range.high, options);
    const middle = cellOf(range.middle, options);

    for (0..@min(options.width, plot_width_max)) |cell| {
        const part = partAt(cell, .{ .first = first, .low = low, .middle = middle, .high = high, .last = last });
        switch (part) {
            .middle => try canvas.text(options.glyphs.middle, options.middle_style),
            .box => try canvas.text(options.glyphs.box, options.box_style),
            .none => try canvas.text(" ", .{}),
            .start => try canvas.text(options.glyphs.start, options.style),
            .end => try canvas.text(options.glyphs.end, options.style),
            .whisker => try canvas.text(options.glyphs.whisker, options.style),
        }
    }
}

/// The cells of the five values of a row.
const Cells = struct { first: usize, low: usize, middle: usize, high: usize, last: usize };

/// What one cell of a row shows.
fn partAt(
    /// The cell.
    cell: usize,
    /// Where the values are.
    at: Cells,
) enum { middle, box, none, start, end, whisker } {
    if (cell == at.middle) return .middle;
    if (cell >= at.low and cell <= at.high) return .box;
    if (cell < at.first or cell > at.last) return .none;
    if (cell == at.first) return .start;
    if (cell == at.last) return .end;

    return .whisker;
}

/// Gives a step of 1, 2 or 5 times a power of ten that is at least `least`.
fn roundStep(
    /// Above 0 and finite.
    least: f64,
) f64 {
    const power = std.math.pow(f64, 10, @floor(std.math.log10(least)));
    for ([_]f64{ 1, 2, 5 }) |factor| {
        if (factor * power >= least) return factor * power;
    }

    return 10 * power;
}

/// The marks of an axis and the line of their labels.
const Axis = struct {
    /// `true` for each cell with a mark.
    ticks: [plot_width_max]bool = @splat(false),
    /// The labels, as ASCII at their cells.
    labels: [plot_width_max + 32]u8 = @splat(' '),
    /// The cells of the labels in use.
    len: usize = 0,

    /// Puts a label under the mark of `cell`, when it touches no other one.
    fn add(
        /// The axis.
        axis: *Axis,
        /// The cell of the mark.
        cell: usize,
        /// ASCII.
        label: []const u8,
    ) void {
        const start = cell -| label.len / 2;
        if (axis.len > 0 and start < axis.len + 1) return;
        if (start + label.len > axis.labels.len) return;
        axis.ticks[cell] = true;
        @memcpy(axis.labels[start..][0..label.len], label);
        axis.len = start + label.len;
    }
};

/// Writes an axis for `writeRange`: a line with marks, and then a line with their
/// values. The values are round ones, and no two labels touch.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeAxis(terminal, .{ .width = 44, .from = 10, .to = 20, .unit = " ms" });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeAxis(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The scale and the look.
    options: RangeOptions,
) Error!void {
    if (options.width == 0) return;
    var canvas: Canvas = .of(target);
    const width: usize = @min(options.width, plot_width_max);
    var axis: Axis = .{};
    const span = options.to - options.from;
    if (span > 0 and std.math.isFinite(span)) {
        // About one label for each 8 cells.
        const step = roundStep(span / @as(f64, @floatFromInt(@max(1, width / 8))));
        const start = @ceil(options.from / step) * step;
        // The step keeps the marks fewer than the cells.
        for (0..width) |index| {
            const value = start + step * @as(f64, @floatFromInt(index));
            if (value > options.to + step * 1e-9) break;
            var buffer: [24]u8 = undefined;
            const label = std.fmt.bufPrint(&buffer, "{d}", .{roundTo(value, step)}) catch continue;
            axis.add(cellOf(value, options), label);
        }
    }

    try canvas.repeat(" ", options.indent, .{});
    for (axis.ticks[0..width]) |is_tick| {
        try canvas.text(if (is_tick) options.glyphs.tick else options.glyphs.axis, options.style);
    }
    try canvas.newline();
    try canvas.repeat(" ", options.indent, .{});
    try canvas.text(axis.labels[0..axis.len], options.style);
    try canvas.text(options.unit, options.style);
    try canvas.newline();
}

/// Removes the small error of a sum of steps.
fn roundTo(
    /// The value.
    value: f64,
    /// The step between values.
    step: f64,
) f64 {
    const scale = std.math.pow(f64, 10, @max(0, -@floor(std.math.log10(step))));
    const rounded = @round(value * scale) / scale;

    // Not `-0`.
    return if (rounded == 0) 0 else rounded;
}
