//! A column chart: vertical bars from zero, in eighths of a cell, with a y axis.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const Marks = @import("dots.zig").Marks;
const Dots = @import("dots.zig").Dots;
const plot = @import("plot.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Series = plot.Series;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var area: stdx.Io.Terminal.Region = undefined;

/// How `writeColumnChart` draws.
///
/// ```zig
/// const options: draw.ColumnChartOptions = .{ .labels = &.{ "mon", "tue" }, .unit = " ms" };
/// ```
pub const ColumnChartOptions = struct {
    /// The name below each group of columns. They show only when all of them fit.
    labels: []const []const u8 = &.{},
    /// The value at the top. `null` takes a round value above the values.
    max: ?f64 = null,
    /// The text after each number of the y axis.
    unit: []const u8 = "",
    /// `true` writes each value above its column, when all of them fit.
    show_values: bool = true,
    /// The cells of one column. `null` fills the width, up to 6 cells.
    bar_width: ?u16 = null,
    /// The empty cells between two groups. It is 0 when there is no room.
    gap: u16 = 1,
    /// `.ascii` uses `#`, `=` and `+` for the series.
    marks: Marks = .braille,
    /// `false` leaves out both axes. The labels stay.
    axes: bool = true,
    /// A group that gets `highlight_style`, such as the selected one.
    highlight: ?usize = null,
    /// How the columns of the highlighted group look.
    highlight_style: Style = .{ .bold = true },
    /// How the axes look.
    axis_style: Style = .{ .dim = true },
    /// How the labels, the values and the legend look.
    label_style: Style = .{},
};

/// The places of the parts of a column chart.
const Layout = struct {
    /// The y axis.
    gutter: plot.Gutter,
    /// The value at the top.
    top: f64,
    /// The first line of the columns.
    first_row: u16,
    /// The lines of the columns.
    rows: u16,
    /// 1 with a legend.
    legend: u16,
    /// 1 with an x axis.
    axis: u16,
    /// 1 with labels below.
    labels: u16,
    /// The series.
    series: usize,
    /// The values of the longest series.
    len: usize,
    /// The groups that show. Fewer than `len` takes the largest of some values.
    groups: usize,
    /// The cells of one column.
    bar: u16,
    /// The empty cells between two groups.
    gap: u16,
    /// `true` writes the values.
    has_values: bool,

    /// Gives the cell of the first column of a group.
    fn columnOf(layout: Layout, group: usize) u16 {
        const step = layout.bar * layout.series + layout.gap;

        return @intCast(layout.gutter.width + layout.gap + group * step);
    }

    /// Gives the largest value of a series in a group, or `null` for none.
    fn valueOf(layout: Layout, series: Series, group: usize) ?f64 {
        const from: usize = @intCast(@as(u128, group) * layout.len / layout.groups);
        const to: usize = @intCast((@as(u128, group) + 1) * layout.len / layout.groups);
        var largest: ?f64 = null;
        for (series.values[@min(from, series.values.len)..@min(to, series.values.len)]) |value| {
            if (std.math.isFinite(value)) largest = @max(largest orelse value, value);
        }

        return largest;
    }

    /// Gives the height of a value in eighths of a cell. A value above 0 has at
    /// least 1.
    fn eighthsOf(layout: Layout, value: f64) usize {
        if (!(value > 0) or !(layout.top > 0)) return 0;
        const whole: f64 = @floatFromInt(@as(usize, layout.rows) * 8);

        return @max(1, @as(usize, @intFromFloat(@round(@min(value / layout.top, 1) * whole))));
    }
};

/// Shares the width between the groups.
fn shareWidth(
    /// The layout with its gutter, series and length.
    layout: *Layout,
    /// The cells right of the y axis.
    room: usize,
    /// The settings.
    options: ColumnChartOptions,
) void {
    const count = @max(1, layout.series);
    layout.groups = @min(layout.len, room / count);
    if (layout.groups == 0) return;
    // One gap before the first group, and one between each two.
    const with_gap = layout.groups * (count + options.gap) <= room;
    layout.gap = if (with_gap) options.gap else 0;
    const free = room -| (layout.gap * layout.groups);
    const widest = @max(1, options.bar_width orelse 6);
    var bar = @min(widest, free / (layout.groups * count));
    bar = @max(1, bar);
    layout.bar = @intCast(bar);
}

/// Tells if each value fits above its column.
fn valuesFit(
    /// The layout with its columns.
    layout: Layout,
    /// The series.
    series: []const Series,
) bool {
    // A value can take the gap only when no other column of the group is beside it.
    const room: usize = layout.bar + (if (layout.series == 1) layout.gap -| 1 else 0);
    for (series) |one| {
        for (0..layout.groups) |group| {
            const value = layout.valueOf(one, group) orelse continue;
            var buffer: [32]u8 = undefined;
            if (valueText(&buffer, value).len > room) return false;
        }
    }

    return true;
}

/// Gives a value as it shows above a column: with at most 1 decimal.
fn valueText(
    /// Holds the text.
    buffer: *[32]u8,
    /// A finite value.
    value: f64,
) []const u8 {
    return plot.formatNumber(buffer, value, if (value == @round(value)) 1 else 0.1);
}

/// Tells if each label fits below its group.
fn labelsFit(
    /// The layout with its columns.
    layout: Layout,
    /// The labels.
    labels: []const []const u8,
) bool {
    const room: usize = layout.bar * layout.series + layout.gap -| 1;
    for (0..layout.groups) |group| {
        const index: usize = @intCast(@as(u128, group) * layout.len / layout.groups);
        if (index < labels.len and safe.safeWidth(labels[index]) > @max(1, room)) return false;
    }

    return labels.len > 0 and layout.groups > 0;
}

/// Gives each part of a chart its place.
fn layoutOf(
    /// The chart.
    area: Region,
    /// The series.
    series: []const Series,
    /// The settings.
    options: ColumnChartOptions,
) Layout {
    var len: usize = 0;
    var high: f64 = 0;
    for (series) |one| {
        len = @max(len, one.values.len);
        for (one.values) |value| {
            if (std.math.isFinite(value)) high = @max(high, value);
        }
    }
    const legend: u16 = @intFromBool(plot.hasNames(series) and area.rows > 2);
    const axis: u16 = @intFromBool(options.axes and area.rows > 1);
    // About one mark for each 2 lines.
    const intervals = std.math.clamp((area.rows -| (legend + axis + 2)) / 2, 2, 8);
    var top: f64 = if (high > 0) high else 1;
    if (options.max) |max| {
        if (std.math.isFinite(max) and max > 0) top = max;
    } else top = plot.roundBounds(.{ .min = 0, .max = top }, intervals, true, false).max;
    var gutter: plot.Gutter = .init(plot.ticksOf(.{ .min = 0, .max = top }, intervals), options.unit, area.columns);
    if (!options.axes) gutter.width = 0;

    var layout: Layout = .{
        .gutter = gutter,
        .top = top,
        .first_row = legend,
        .rows = 0,
        .legend = legend,
        .axis = axis,
        .labels = 0,
        .series = series.len,
        .len = len,
        .groups = 0,
        .bar = 0,
        .gap = 0,
        .has_values = false,
    };
    shareWidth(&layout, @min(area.columns - gutter.width, Dots.side_max), options);
    const room = area.rows -| (legend + axis);
    layout.labels = @intFromBool(room > 1 and labelsFit(layout, options.labels));
    layout.rows = room - layout.labels;
    layout.has_values = options.show_values and layout.rows > 1 and valuesFit(layout, series);
    if (layout.has_values) {
        layout.rows -= 1;
        layout.first_row += 1;
    }

    return layout;
}

/// Draws a column chart that fills `area`: a legend when a series has a name, the
/// y axis from zero, the columns, and the labels below. Several series make a
/// group of columns for each place. With more values than fit, each column shows
/// the largest of its values. A value below 0, NaN and infinity show no column.
/// At most `draw.series_max` series show.
///
/// Without colour, the series after the first have shades, in whole cells.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeColumnChart(area, &.{
///     .{ .values = &.{ 3, 7, 12, 5 } },
/// }, .{ .labels = &.{ "mon", "tue", "wed", "thu" } });
/// ```
pub fn writeColumnChart(
    /// The cells of the whole chart. The cells that the chart does not use stay.
    area: Region,
    /// The values.
    series: []const Series,
    /// The settings.
    options: ColumnChartOptions,
) void {
    const shown = series[0..@min(series.len, plot.series_max)];
    const layout = layoutOf(area, shown, options);
    if (layout.legend > 0) writeNames(area, layout.gutter.width, shown, options);
    if (options.axes) writeAxes(area, layout, options);
    for (0..layout.groups) |group| {
        const column = layout.columnOf(group);
        for (shown, 0..) |one, index| {
            const value = layout.valueOf(one, group) orelse continue;
            const at: u16 = @intCast(column + index * layout.bar);
            var style = plot.styleOf(one, index);
            if (options.highlight) |highlight| {
                const first = @as(u128, group) * layout.len / layout.groups;
                const end = (@as(u128, group) + 1) * layout.len / layout.groups;
                if (highlight >= first and highlight < end) style = options.highlight_style;
            }
            writeColumn(area, layout, at, value, plot.patternOf(one, index), index, style, options);
        }
        if (layout.labels > 0) writeLabel(area, layout, group, options);
    }
}

/// Writes the legend, with a sample of the fill of each series.
fn writeNames(
    /// The chart.
    area: Region,
    /// The first cell.
    column: u16,
    /// The series.
    series: []const Series,
    /// The settings.
    options: ColumnChartOptions,
) void {
    var samples: [plot.series_max][]const u8 = undefined;
    for (series, 0..) |one, index| {
        samples[index] = fillOf(options.marks, plot.patternOf(one, index), index);
    }
    plot.writeLegend(area, column, series, samples[0..series.len], options.label_style);
}

/// Gives the character of a full cell of a series.
fn fillOf(
    /// The characters.
    marks: Marks,
    /// The pattern of the series.
    pattern: Dots.Pattern,
    /// Its place.
    index: usize,
) []const u8 {
    const ascii = [plot.series_max][]const u8{ "#", "=", "+", "*", "o", "@" };

    return switch (marks) {
        .ascii => ascii[index % ascii.len],
        .braille => switch (pattern) {
            .solid => "█",
            .dotted => "▒",
            .dashed => "▓",
        },
    };
}

/// Writes one column and its value.
fn writeColumn(
    /// The chart.
    area: Region,
    /// The places.
    layout: Layout,
    /// The first cell of the column.
    column: u16,
    /// A finite value.
    value: f64,
    /// The pattern of the series.
    pattern: Dots.Pattern,
    /// The place of the series.
    index: usize,
    /// How the column looks.
    style: Style,
    /// The settings.
    options: ColumnChartOptions,
) void {
    const parts = [_][]const u8{ "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" };
    var eighths = layout.eighthsOf(value);
    const has_parts = options.marks == .braille and pattern == .solid;
    // Only a solid block has parts. The other fills round to whole cells.
    if (!has_parts and eighths > 0) eighths = @max(1, (eighths + 4) / 8) * 8;
    const bottom = layout.first_row + layout.rows;
    const cells: u16 = @intCast(@min(layout.rows, (eighths + 7) / 8));
    for (0..cells) |up| {
        const fill = @min(8, eighths - up * 8);
        const glyph = if (has_parts) parts[fill - 1] else fillOf(options.marks, pattern, index);
        const row: u16 = @intCast(bottom - 1 - up);
        area.sub(.{ .row = row, .column = column }, .{ .rows = 1, .columns = layout.bar }).fill(glyph, style);
    }
    if (!layout.has_values) return;
    var buffer: [32]u8 = undefined;
    const text = valueText(&buffer, value);
    const spare = layout.bar -| text.len;
    const start = column + spare / 2;
    plot.put(area, bottom - cells - 1, @intCast(start), text, text.len, options.label_style);
}

/// Writes the label below one group.
fn writeLabel(
    /// The chart.
    area: Region,
    /// The places.
    layout: Layout,
    /// The group.
    group: usize,
    /// The settings.
    options: ColumnChartOptions,
) void {
    const index: usize = @intCast(@as(u128, group) * layout.len / layout.groups);
    if (index >= options.labels.len) return;
    const width = safe.safeWidth(options.labels[index]);
    const spare = (layout.bar * layout.series) -| width;
    const column: u16 = @intCast(layout.columnOf(group) + spare / 2);
    const row = layout.first_row + layout.rows + layout.axis;
    plot.put(area, row, column, options.labels[index], width, options.label_style);
}

/// Writes the y axis and the x axis.
fn writeAxes(
    /// The chart.
    area: Region,
    /// The places.
    layout: Layout,
    /// The settings.
    options: ColumnChartOptions,
) void {
    const glyphs: plot.AxisGlyphs = .of(options.marks);
    const gutter = layout.gutter;
    const bottom = layout.first_row + layout.rows;
    for (layout.first_row..bottom) |row| {
        if (gutter.width > 0) plot.put(area, @intCast(row), gutter.width - 1, glyphs.vertical, 1, options.axis_style);
    }
    if (layout.axis > 0) plot.writeBaseline(area, bottom, gutter.width, glyphs, options.axis_style);
    const high: f64 = @floatFromInt(layout.rows);
    const bounds: plot.Bounds = .{ .min = 0, .max = layout.top };
    for (gutter.ticks.values[0..gutter.ticks.len]) |value| {
        const up: u16 = @intFromFloat(@round(bounds.fraction(value) * high));
        const glyph = if (up == 0 and layout.axis > 0) glyphs.corner else glyphs.tick;
        if (up == 0 and layout.axis == 0) continue;
        gutter.mark(area, bottom - up, value, glyph, options.axis_style);
    }
}
