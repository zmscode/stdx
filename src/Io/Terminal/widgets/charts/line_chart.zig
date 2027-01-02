//! A line chart or a scatter chart, with a y axis, x labels and a legend.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const dots_module = @import("dots.zig");
const plot = @import("plot.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Dots = dots_module.Dots;
const Marks = dots_module.Marks;
const Series = plot.Series;
const Bounds = plot.Bounds;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var drawn: draw.ChartPlot = undefined;
// docs:context var series: []const stdx.Io.Terminal.draw.Series = undefined;
// docs:context var options: draw.LineChartOptions = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;
// docs:context var times: []const f64 = undefined;
// docs:context var column: u16 = undefined;
// docs:context var cell: stdx.Io.Terminal.Position = undefined;
// docs:context var status: stdx.Io.Terminal.Region = undefined;
// docs:context var format: *const fn (f64) []const u8 = undefined;

/// The most cells of a plot. A larger plot has fewer rows.
pub const plot_cells_max = 32 * 1024;

/// How a line chart shows its values.
///
/// ```zig
/// const kind: draw.ChartKind = .scatter;
/// ```
pub const ChartKind = enum {
    /// A line from each value to the next.
    line,
    /// One dot for each value.
    scatter,
};

/// How `writeLineChart` draws.
///
/// ```zig
/// const options: draw.LineChartOptions = .{ .unit = " ms", .x_labels = &.{ "95 commits ago", "now" } };
/// ```
pub const LineChartOptions = struct {
    /// A line or a scatter.
    kind: ChartKind = .line,
    /// The characters. Use `.ascii` for a scatter of many series without colour.
    marks: Marks = .braille,
    /// The value at the bottom. `null` takes a round value below the values.
    min: ?f64 = null,
    /// The value at the top. `null` takes a round value above the values.
    max: ?f64 = null,
    /// The x value at the left, for series with `x`. `null` takes the smallest.
    x_min: ?f64 = null,
    /// The x value at the right, for series with `x`. `null` takes the largest.
    x_max: ?f64 = null,
    /// The text after each number of the y axis, such as `" ms"`.
    unit: []const u8 = "",
    /// Labels below the x axis, spread from the left to the right.
    x_labels: []const []const u8 = &.{},
    /// `false` leaves out both axes and their labels.
    axes: bool = true,
    /// A cell of the plot that gets a vertical line, such as below the pointer.
    cursor: ?u16 = null,
    /// How the axes look.
    axis_style: Style = .{ .dim = true },
    /// How the labels and the legend look.
    label_style: Style = .{},
    /// How the line of the cursor looks.
    cursor_style: Style = .{ .dim = true },
};

/// The values of one series in one column of a plot.
///
/// ```zig
/// if (drawn.sample(series[0], column)) |sample| status.print(format(sample.high), .{});
/// ```
pub const ChartSample = struct {
    /// The first value of the column, as an index of `values`.
    index: usize,
    /// The number of values in the column. 0 gives the nearest value.
    count: usize,
    /// The smallest value.
    low: f64,
    /// The largest value.
    high: f64,
};

/// Where the parts of a line chart are, from `lineChartPlot`.
///
/// ```zig
/// const drawn = draw.lineChartPlot(area, series, options);
/// const cell = drawn.region.locate(mouse.position);
/// ```
pub const ChartPlot = struct {
    /// The cells of the lines, without the axes and the legend.
    region: Region,
    /// The values at the bottom and the top.
    y: Bounds,
    /// The x values at the left and the right, for series with `x`.
    x: Bounds,
    /// The number of values of the longest series.
    len: usize,
    /// The characters.
    marks: Marks,

    /// Gives the values of a series at a cell of the plot, for a details line.
    ///
    /// ```zig
    /// const sample = drawn.sample(.{ .values = times }, cell.column) orelse return;
    /// ```
    ///
    /// Returns the values of the column. With no value in the column, it gives the
    /// nearest value. Returns `null` outside the series.
    pub fn sample(
        /// The plot.
        drawn: ChartPlot,
        /// One series of the chart.
        series: Series,
        /// The cell, from the left of `region`.
        column: u16,
    ) ?ChartSample {
        if (column >= drawn.region.columns) return null;
        var found: ChartSample = .{ .index = 0, .count = 0, .low = 0, .high = 0 };
        var distance: u16 = std.math.maxInt(u16);
        var is_left = false;
        var is_right = false;
        for (series.values, 0..) |value, index| {
            const x = drawn.dotX(series, index) orelse continue;
            if (!std.math.isFinite(value)) continue;
            const at = x / drawn.marks.across();
            is_left = is_left or at <= column;
            is_right = is_right or at >= column;
            const away = if (at > column) at - column else column - at;
            if (away > distance or (away == distance and away > 0)) continue;
            if (away == 0 and found.count > 0) {
                found.count += 1;
                found.low = @min(found.low, value);
                found.high = @max(found.high, value);
                continue;
            }
            distance = away;
            found = .{ .index = index, .count = @intFromBool(away == 0), .low = value, .high = value };
        }

        return if (is_left and is_right) found else null;
    }

    /// Gives the dot column of a value, or `null` when it has no x value.
    fn dotX(
        /// The plot.
        drawn: ChartPlot,
        /// The series.
        series: Series,
        /// The value.
        index: usize,
    ) ?u16 {
        const wide = drawn.region.columns * drawn.marks.across();
        if (wide == 0) return null;
        var part: f64 = 0;
        if (series.x.len > 0) {
            if (index >= series.x.len or !std.math.isFinite(series.x[index])) return null;
            part = drawn.x.fraction(series.x[index]);
        } else if (drawn.len > 1) {
            part = @as(f64, @floatFromInt(index)) / @as(f64, @floatFromInt(drawn.len - 1));
        }

        return @intFromFloat(@round(part * @as(f64, @floatFromInt(wide - 1))));
    }

    /// Gives the dot row of a finite value, from the top.
    fn dotY(
        /// The plot.
        drawn: ChartPlot,
        /// The value.
        value: f64,
    ) u16 {
        const high = drawn.region.rows * drawn.marks.down();
        const part = 1 - drawn.y.fraction(value);

        return @intFromFloat(@round(part * @as(f64, @floatFromInt(high -| 1))));
    }
};

/// The lines that a chart gives to each part.
const Rows = struct {
    /// 1 with a legend.
    legend: u16,
    /// The lines of the plot.
    plot: u16,
    /// 1 with an x axis.
    axis: u16,
    /// 1 with x labels.
    labels: u16,

    /// Shares the lines. In a small area, the labels go first, then the legend,
    /// then the x axis.
    fn of(total: u16, series: []const Series, options: LineChartOptions) Rows {
        var rows: Rows = .{
            .legend = @intFromBool(plot.hasNames(series)),
            .plot = 0,
            .axis = @intFromBool(options.axes),
            .labels = @intFromBool(options.axes and options.x_labels.len > 0),
        };
        if (rows.legend + rows.axis + rows.labels >= total) rows.labels = 0;
        if (rows.legend + rows.axis >= total) rows.legend = 0;
        if (rows.axis >= total) rows.axis = 0;
        rows.plot = total -| (rows.legend + rows.axis + rows.labels);

        return rows;
    }
};

/// Gives the smallest and the largest finite number of some lists.
fn extent(
    /// The series.
    series: []const Series,
    /// `true` reads `x`, `false` reads `values`.
    of_x: bool,
) [2]f64 {
    var low = std.math.inf(f64);
    var high = -std.math.inf(f64);
    for (series[0..@min(series.len, plot.series_max)]) |one| {
        for (if (of_x) one.x else one.values) |value| {
            if (!std.math.isFinite(value)) continue;
            low = @min(low, value);
            high = @max(high, value);
        }
    }

    return .{ low, high };
}

/// The plot of a chart, with its y axis.
const Layout = struct {
    /// Where the lines go.
    drawn: ChartPlot,
    /// The y axis.
    gutter: plot.Gutter,
    /// The lines of each part.
    rows: Rows,
};

/// Gives each part of a chart its place.
fn layoutOf(
    /// The chart.
    area: Region,
    /// The series.
    series: []const Series,
    /// The settings.
    options: LineChartOptions,
) Layout {
    var rows: Rows = .of(area.rows, series, options);
    const found = extent(series, false);
    var y = plot.widen(options.min orelse found[0], options.max orelse found[1]);
    // About one mark for each 2 lines.
    const intervals = std.math.clamp((rows.plot -| 1) / 2, 2, 8);
    y = plot.roundBounds(y, intervals, options.min != null, options.max != null);
    var gutter: plot.Gutter = .init(plot.ticksOf(y, intervals), options.unit, area.columns);
    if (!options.axes) gutter.width = 0;
    const across = extent(series, true);
    var len: usize = 0;
    for (series[0..@min(series.len, plot.series_max)]) |one| len = @max(len, one.values.len);

    const region = area.sub(
        .{ .row = rows.legend, .column = gutter.width },
        .{ .rows = rows.plot, .columns = @min(area.columns - gutter.width, Dots.side_max) },
    );
    // A large plot has fewer rows, so that its dots fit in the buffer.
    const most: u16 = @intCast(@min(Dots.side_max, plot_cells_max / @max(1, region.columns)));
    rows.plot = @min(region.rows, most);

    return .{ .gutter = gutter, .rows = rows, .drawn = .{
        .region = region.sub(.{}, .{ .rows = rows.plot, .columns = region.columns }),
        .y = y,
        .x = plot.widen(options.x_min orelse across[0], options.x_max orelse across[1]),
        .len = len,
        .marks = options.marks,
    } };
}

/// Gives where `writeLineChart` puts the plot, without a draw. Use it to find the
/// values below the pointer.
///
/// ```zig
/// const drawn = stdx.Io.Terminal.draw.lineChartPlot(area, series, options);
/// if (drawn.region.locate(mouse.position)) |cell| options.cursor = cell.column;
/// ```
///
/// Returns the plot.
pub fn lineChartPlot(
    /// The cells of the whole chart.
    area: Region,
    /// The series of the chart.
    series: []const Series,
    /// The settings of the chart.
    options: LineChartOptions,
) ChartPlot {
    return layoutOf(area, series, options).drawn;
}

/// Draws a line chart that fills `area`: a legend when a series has a name, the y
/// axis with round values, the plot and the x axis. At most `draw.series_max`
/// series show. With more values than columns, each column keeps its smallest
/// and largest value, so spikes stay. A value outside `min` and `max` shows at
/// the edge. NaN and infinity make a gap. Only one chart has one y axis.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeLineChart(area, &.{
///     .{ .name = "build", .values = times },
/// }, .{ .unit = " ms", .x_labels = &.{ "95 commits ago", "now" } });
/// ```
pub fn writeLineChart(
    /// The cells of the whole chart. The cells that the chart does not use stay.
    area: Region,
    /// The values.
    series: []const Series,
    /// The settings.
    options: LineChartOptions,
) void {
    const layout = layoutOf(area, series, options);
    const shown = series[0..@min(series.len, plot.series_max)];
    if (layout.rows.legend > 0) writeNames(area, layout.gutter.width, shown, options);
    if (options.axes) writeAxes(area, layout, options);
    writePlot(layout.drawn, shown, options);
}

/// Writes the legend, with a sample of the line of each series.
fn writeNames(
    /// The chart.
    area: Region,
    /// The first cell.
    column: u16,
    /// The series.
    series: []const Series,
    /// The settings.
    options: LineChartOptions,
) void {
    const glyphs = [plot.series_max][]const u8{ "**", "++", "xx", "oo", "##", "@@" };
    var samples: [plot.series_max][]const u8 = glyphs;
    if (options.marks == .braille) {
        for (series, 0..) |one, index| {
            samples[index] = if (options.kind == .scatter) "••" else switch (plot.patternOf(one, index)) {
                .solid => "──",
                .dotted => "┈┈",
                .dashed => "╌╌",
            };
        }
    }
    plot.writeLegend(area, column, series, &samples, options.label_style);
}

/// Writes the y axis, the x axis and the x labels.
fn writeAxes(
    /// The chart.
    area: Region,
    /// The places.
    layout: Layout,
    /// The settings.
    options: LineChartOptions,
) void {
    const glyphs: plot.AxisGlyphs = .of(options.marks);
    const top = layout.rows.legend;
    const gutter = layout.gutter;
    for (top..top + layout.rows.plot) |row| {
        if (gutter.width > 0) plot.put(area, @intCast(row), gutter.width - 1, glyphs.vertical, 1, options.axis_style);
    }
    for (gutter.ticks.values[0..gutter.ticks.len]) |value| {
        if (layout.rows.plot == 0) break;
        const row = layout.drawn.dotY(value) / options.marks.down();
        gutter.mark(area, top + row, value, glyphs.tick, options.axis_style);
    }
    const bottom = top + layout.rows.plot;
    if (layout.rows.axis > 0) plot.writeBaseline(area, bottom, gutter.width, glyphs, options.axis_style);
    if (layout.rows.labels > 0) {
        const line = area.sub(
            .{ .row = bottom + layout.rows.axis, .column = gutter.width },
            .{ .rows = 1, .columns = layout.drawn.region.columns },
        );
        writeSpread(line, options.x_labels, options.label_style);
    }
}

/// Writes labels from the left to the right of one line. The first and the last
/// have priority. A label that touches one that is there does not show.
fn writeSpread(
    /// The line.
    line: Region,
    /// The labels.
    labels: []const []const u8,
    /// How they look.
    style: Style,
) void {
    const wide: usize = line.columns;
    if (labels.len == 0 or wide == 0) return;
    const first = @min(safe.safeWidth(labels[0]), wide);
    plot.put(line, 0, 0, labels[0], first, style);
    if (labels.len == 1) return;
    const last = @min(safe.safeWidth(labels[labels.len - 1]), wide);
    if (first + 1 + last > wide) return;
    plot.put(line, 0, @intCast(wide - last), labels[labels.len - 1], last, style);

    // The first cell that is free.
    var free = first + 1;
    for (labels[1 .. labels.len - 1], 1..) |label, index| {
        const width = safe.safeWidth(label);
        const centre: usize = @intCast(@as(u128, index) * (wide - 1) / (labels.len - 1));
        const start = centre -| width / 2;
        if (start < free or start + width + 1 + last > wide) continue;
        plot.put(line, 0, @intCast(start), label, width, style);
        free = start + width + 1;
    }
}

/// Writes the line of the cursor and the dots of each series.
fn writePlot(
    /// The plot.
    drawn: ChartPlot,
    /// The series.
    series: []const Series,
    /// The settings.
    options: LineChartOptions,
) void {
    const region = drawn.region;
    if (options.cursor) |column| {
        const line = region.sub(.{ .column = column }, .{ .rows = region.rows, .columns = 1 });
        line.fill(plot.AxisGlyphs.of(options.marks).vertical, options.cursor_style);
    }
    var buffer: [plot_cells_max]Dots.Cell = undefined;
    var dots: Dots = .init(&buffer, region.columns, region.rows, options.marks);
    var styles: [plot.series_max]Style = @splat(.{});
    // The first series goes last, so that it is on top.
    var index = series.len;
    while (index > 0) {
        index -= 1;
        styles[index] = plot.styleOf(series[index], index);
        writeSeries(&dots, drawn, series[index], @intCast(index), options.kind);
    }
    dots.draw(region, .{ .styles = &styles });
}

/// Sets the dots of one series.
fn writeSeries(
    /// The dots of the plot.
    dots: *Dots,
    /// The places of the values.
    drawn: ChartPlot,
    /// The series.
    series: Series,
    /// Its place.
    ink: u8,
    /// A line or a scatter.
    kind: ChartKind,
) void {
    const pattern = plot.patternOf(series, ink);
    var previous: ?Dots.Point = null;
    for (series.values, 0..) |value, index| {
        const x = drawn.dotX(series, index);
        if (x == null or !std.math.isFinite(value)) {
            previous = null;
            continue;
        }
        const point: Dots.Point = .{ .x = x.?, .y = drawn.dotY(value) };
        const from = if (kind == .line) previous else null;
        if (from) |start| {
            dots.patternLine(start, point, ink, if (dots.marks == .ascii) .solid else pattern);
        } else dots.set(point, ink);
        previous = point;
    }
}
