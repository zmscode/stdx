//! The parts that the line chart and the column chart share: the series, the
//! scale, the labels, the y axis and the legend.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const Dots = @import("dots.zig").Dots;
const Marks = @import("dots.zig").Marks;
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;

/// The most series of one chart. More series do not show.
pub const series_max = 6;

/// The longest text of one label of an axis, in bytes.
pub const label_len_max = 96;

/// The most marks of one y axis.
const ticks_max = 16;

/// The values of one line, or of one set of columns.
///
/// ```zig
/// const series: draw.Series = .{ .name = "build", .values = times };
/// ```
pub const Series = struct {
    /// The values, from left to right. NaN and infinity are a gap.
    values: []const f64,
    /// The x value of each value, for a line chart. Empty spaces the values equally.
    x: []const f64 = &.{},
    /// The name in the legend. A chart with no names has no legend.
    name: []const u8 = "",
    /// How it looks. `null` takes a colour by the place of the series.
    style: ?Style = null,
    /// What tells it apart without colour. `null` takes `.solid` for the first
    /// series, then `.dotted`, then `.dashed`.
    pattern: ?Dots.Pattern = null,
};

/// Gives the style of a series.
pub fn styleOf(
    /// The series.
    series: Series,
    /// Its place, from 0.
    index: usize,
) Style {
    const colours = [series_max]terminal_module.BasicColour{ .cyan, .yellow, .magenta, .green, .red, .blue };

    return series.style orelse .{ .foreground = .{ .basic = colours[index % series_max] } };
}

/// Gives the pattern of a series.
pub fn patternOf(
    /// The series.
    series: Series,
    /// Its place, from 0.
    index: usize,
) Dots.Pattern {
    const patterns = [_]Dots.Pattern{ .solid, .dotted, .dashed };

    return series.pattern orelse patterns[index % patterns.len];
}

/// The lowest and the highest value of an axis.
pub const Bounds = struct {
    /// The value at the bottom or the left.
    min: f64,
    /// The value at the top or the right. It is above `min`.
    max: f64,

    /// Gives the place of a value, from 0 at `min` to 1 at `max`. A value outside
    /// goes to an end. It does not overflow with huge values.
    pub fn fraction(
        /// The bounds.
        bounds: Bounds,
        /// A finite value.
        value: f64,
    ) f64 {
        const span = bounds.max * 0.5 - bounds.min * 0.5;
        if (!(span > 0)) return 0;

        return std.math.clamp((value * 0.5 - bounds.min * 0.5) / span, 0, 1);
    }
};

/// Makes bounds with `max` above `min`, from values that can be equal, reversed or
/// not finite.
pub fn widen(
    /// The lowest value, or infinity when there is none.
    low: f64,
    /// The highest value, or minus infinity when there is none.
    high: f64,
) Bounds {
    const most = std.math.floatMax(f64);
    const min = if (std.math.isFinite(low)) low else if (std.math.isFinite(high)) high - 1 else 0;
    const max = if (std.math.isFinite(high)) high else min + 1;
    if (max > min) return .{ .min = min, .max = max };
    const pad = @max(@abs(min) * 0.5, 1);

    return .{ .min = @max(min - pad, -most), .max = @min(min + pad, most) };
}

/// The marks of an axis: their values and the step between them.
pub const Ticks = struct {
    /// The values, from the lowest.
    values: [ticks_max]f64 = undefined,
    /// The number of values.
    len: usize = 0,
    /// The step, or 0 when no round step exists.
    step: f64 = 0,
};

/// Gives a step of 1, 2 or 5 times a power of ten that is at least `least`.
/// Returns 0 when there is no such number.
fn roundStep(
    /// The smallest step.
    least: f64,
) f64 {
    if (!(least > 0) or !std.math.isFinite(least)) return 0;
    const power = std.math.pow(f64, 10, @floor(std.math.log10(least)));
    for ([_]f64{ 1, 2, 5, 10 }) |factor| {
        const step = factor * power;
        if (step >= least and std.math.isFinite(step)) return step;
    }

    return 0;
}

/// Moves the bounds out to round values. A bound that the caller fixed stays.
pub fn roundBounds(
    /// The bounds of the values.
    bounds: Bounds,
    /// The most steps of the axis, at least 1.
    intervals: usize,
    /// `true` keeps `min`.
    keep_min: bool,
    /// `true` keeps `max`.
    keep_max: bool,
) Bounds {
    const count: f64 = @floatFromInt(@max(1, intervals));
    const step = roundStep(bounds.max / count - bounds.min / count);
    if (step == 0) return bounds;
    var result = bounds;
    const low = @floor(bounds.min / step) * step;
    const high = @ceil(bounds.max / step) * step;
    if (!keep_min and std.math.isFinite(low)) result.min = low;
    if (!keep_max and std.math.isFinite(high)) result.max = high;

    return result;
}

/// Gives the marks at round values inside the bounds.
pub fn ticksOf(
    /// The bounds.
    bounds: Bounds,
    /// The most steps, at least 1.
    intervals: usize,
) Ticks {
    const count: f64 = @floatFromInt(std.math.clamp(intervals, 1, ticks_max - 1));
    var ticks: Ticks = .{ .step = roundStep(bounds.max / count - bounds.min / count) };
    if (ticks.step == 0) {
        ticks.values[0..2].* = .{ bounds.min, bounds.max };
        ticks.len = 2;
        return ticks;
    }
    const first = @ceil(bounds.min / ticks.step - 1e-6) * ticks.step;
    for (0..ticks_max) |index| {
        const value = first + ticks.step * @as(f64, @floatFromInt(index));
        if (!(value <= bounds.max + ticks.step * 1e-6)) break;
        ticks.values[ticks.len] = if (@abs(value) < ticks.step * 1e-6) 0 else value;
        ticks.len += 1;
    }

    return ticks;
}

/// Writes a number as a label, with the decimals that `step` needs. A very large or
/// very small number shows with an exponent.
pub fn formatNumber(
    /// Holds the text.
    buffer: *[32]u8,
    /// A finite value.
    value: f64,
    /// The step between the labels.
    step: f64,
) []const u8 {
    if (value == 0) return "0";
    const size = @abs(value);
    if (size >= 1e9 or size < 1e-6) return std.fmt.bufPrint(buffer, "{e:.1}", .{value}) catch "?";
    var decimals: usize = 0;
    if (step > 0 and step < 1) decimals = @intFromFloat(@min(9, @ceil(-std.math.log10(step) - 1e-9)));

    return std.fmt.bufPrint(buffer, "{d:.[1]}", .{ value, decimals }) catch "?";
}

/// Writes `text` at a cell of a region, safe and cut to `width` cells.
pub fn put(
    /// The region.
    area: Region,
    /// The line.
    row: u16,
    /// The first cell.
    column: u16,
    /// Any bytes.
    text: []const u8,
    /// The most cells.
    width: usize,
    /// How it looks.
    style: Style,
) void {
    var buffer: [safe.line_len_max]u8 = undefined;
    const short = safe.truncate(&buffer, text, width, .{ .mark = "" });
    _ = area.printAt(.{ .row = row, .column = column }, short, style);
}

/// The y axis at the left of a chart: its labels and its line.
pub const Gutter = struct {
    /// The marks.
    ticks: Ticks,
    /// The unit after each number.
    unit: []const u8,
    /// The cells of the widest label.
    label_width: u16 = 0,
    /// The cells of the labels, the space and the line. 0 has no y axis.
    width: u16 = 0,

    /// Measures the labels. The gutter has no width when it leaves no plot.
    pub fn init(
        /// The marks.
        ticks: Ticks,
        /// The unit after each number.
        unit: []const u8,
        /// The cells of the whole chart.
        columns: u16,
    ) Gutter {
        var gutter: Gutter = .{ .ticks = ticks, .unit = unit };
        var widest: usize = 0;
        for (ticks.values[0..ticks.len]) |value| {
            var buffer: [label_len_max]u8 = undefined;
            widest = @max(widest, safe.safeWidth(gutter.label(&buffer, value)));
        }
        if (widest + 2 >= columns) return gutter;
        gutter.label_width = @intCast(widest);
        gutter.width = gutter.label_width + 2;

        return gutter;
    }

    /// Gives the number and the unit of one mark.
    fn label(
        /// The gutter.
        gutter: Gutter,
        /// Holds the text.
        buffer: *[label_len_max]u8,
        /// The value of the mark.
        value: f64,
    ) []const u8 {
        var number: [32]u8 = undefined;
        const digits = formatNumber(&number, value, gutter.ticks.step);
        @memcpy(buffer[0..digits.len], digits);
        const unit = safe.truncate(buffer[digits.len..], gutter.unit, label_len_max, .{ .mark = "" });

        return buffer[0 .. digits.len + unit.len];
    }

    /// Writes the label of a mark and its character on one line.
    pub fn mark(
        /// The gutter.
        gutter: Gutter,
        /// The chart.
        area: Region,
        /// The line.
        row: u16,
        /// The value of the mark.
        value: f64,
        /// The character of the line at a mark.
        glyph: []const u8,
        /// How it looks.
        style: Style,
    ) void {
        if (gutter.width == 0) return;
        var buffer: [label_len_max]u8 = undefined;
        const text = gutter.label(&buffer, value);
        const room: u16 = gutter.label_width;
        put(area, row, room - @as(u16, @intCast(@min(room, safe.safeWidth(text)))), text, room, style);
        put(area, row, gutter.width - 1, glyph, 1, style);
    }
};

/// The characters of the axes of a chart.
pub const AxisGlyphs = struct {
    /// The y axis.
    vertical: []const u8,
    /// The y axis at a mark.
    tick: []const u8,
    /// The corner of the two axes.
    corner: []const u8,
    /// The x axis.
    horizontal: []const u8,

    /// Gives the characters of `marks`.
    pub fn of(
        /// The characters of the chart.
        marks: Marks,
    ) AxisGlyphs {
        return switch (marks) {
            .braille => .{ .vertical = "│", .tick = "┤", .corner = "└", .horizontal = "─" },
            .ascii => .{ .vertical = "|", .tick = "+", .corner = "+", .horizontal = "-" },
        };
    }
};

/// Writes the x axis on one line, from the corner to the right edge.
pub fn writeBaseline(
    /// The chart.
    area: Region,
    /// The line.
    row: u16,
    /// The cells of the y axis. 0 has no corner.
    gutter: u16,
    /// The characters.
    glyphs: AxisGlyphs,
    /// How it looks.
    style: Style,
) void {
    var column = gutter;
    if (gutter > 0) put(area, row, gutter - 1, glyphs.corner, 1, style);
    // Each turn fills one cell.
    for (gutter..@max(gutter, area.columns)) |_| {
        put(area, row, column, glyphs.horizontal, 1, style);
        column += 1;
    }
}

/// Tells if a chart has a legend: at least one series has a name.
pub fn hasNames(
    /// The series.
    series: []const Series,
) bool {
    for (series[0..@min(series.len, series_max)]) |one| {
        if (one.name.len > 0) return true;
    }

    return false;
}

/// Writes the names of the series on one line, each after a sample in its style.
pub fn writeLegend(
    /// The line.
    area: Region,
    /// The first cell.
    column: u16,
    /// The series.
    series: []const Series,
    /// The sample of each series.
    samples: []const []const u8,
    /// How the names look.
    style: Style,
) void {
    var at = column;
    for (series[0..@min(series.len, series_max, samples.len)], 0..) |one, index| {
        if (one.name.len == 0 or at >= area.columns) continue;
        at = area.printAt(.{ .column = at }, samples[index], styleOf(one, index));
        const width = @min(safe.safeWidth(one.name), area.columns -| (at +| 1));
        put(area, 0, at +| 1, one.name, width, style);
        at +|= @intCast(@min(width + 4, std.math.maxInt(u16)));
    }
}
