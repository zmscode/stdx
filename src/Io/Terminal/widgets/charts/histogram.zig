//! A histogram: how many samples are in each of some equal ranges.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Fill = @import("progress.zig").Fill;
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var samples: []const f64 = undefined;
// docs:context var counts: [16]u64 = undefined;
// docs:context var edges: [17][]const u8 = undefined;

/// The counts of `bin`, and the range of each one.
///
/// ```zig
/// const bins = draw.bin(samples, &counts, .{});
/// const second_edge = bins.edge(1);
/// ```
pub const Bins = struct {
    /// The lower edge of the first bin.
    min: f64,
    /// The size of each bin. 0 when all samples are equal.
    size: f64,
    /// The number of samples in each bin, in the buffer of `bin`.
    counts: []const u64,

    /// Gives the lower edge of a bin.
    ///
    /// ```zig
    /// // The second bin holds the samples from this value up.
    /// const second_edge = bins.edge(1);
    /// ```
    ///
    /// Returns the edge.
    pub fn edge(
        /// The bins.
        bins: Bins,
        /// The bin, from 0.
        index: usize,
    ) f64 {
        return bins.min + bins.size * @as(f64, @floatFromInt(index));
    }
};

/// The range that `bin` cuts into bins.
///
/// ```zig
/// // Bins of 2 ms from 10 ms, with 8 counts.
/// const options: draw.BinOptions = .{ .min = 10, .max = 26 };
/// ```
pub const BinOptions = struct {
    /// The lower edge of the first bin. `null` takes the smallest sample.
    min: ?f64 = null,
    /// The upper edge of the last bin. `null` takes the largest sample.
    max: ?f64 = null,
};

/// Counts the samples in bins of equal size, one bin for each element of
/// `counts`. It draws nothing. A sample outside the range goes to the first or
/// the last bin, and a sample that is not a finite number is left out.
///
/// ```zig
/// var counts: [16]u64 = undefined;
/// const bins = stdx.Io.Terminal.draw.bin(samples, &counts, .{});
/// ```
///
/// Returns the bins, with the counts in `counts`.
pub fn bin(
    /// The values.
    samples: []const f64,
    /// Gets one count for each bin.
    counts: []u64,
    /// The range.
    options: BinOptions,
) Bins {
    @memset(counts, 0);
    var low = std.math.inf(f64);
    var high = -std.math.inf(f64);
    for (samples) |sample| {
        if (!std.math.isFinite(sample)) continue;
        low = @min(low, sample);
        high = @max(high, sample);
    }
    // No samples.
    if (low > high) return .{ .min = options.min orelse 0, .size = 0, .counts = counts };
    const min = options.min orelse low;
    const max = options.max orelse high;
    const size = if (max > min and counts.len > 0) (max - min) / @as(f64, @floatFromInt(counts.len)) else 0;
    if (counts.len == 0) return .{ .min = min, .size = size, .counts = counts };

    for (samples) |sample| {
        if (!std.math.isFinite(sample)) continue;
        var index: usize = 0;
        if (size > 0 and sample > min) {
            const place = @min((sample - min) / size, @as(f64, @floatFromInt(counts.len - 1)));
            index = @intFromFloat(place);
        }
        counts[index] += 1;
    }

    return .{ .min = min, .size = size, .counts = counts };
}

/// Which way the bars of a histogram go.
///
/// ```zig
/// const options: draw.HistogramOptions = .{ .width = 60, .direction = .across };
/// ```
pub const HistogramDirection = enum {
    /// Bars that stand on an axis, one beside the next.
    up,
    /// One row for each bin, with its bar from left to right.
    across,
};

/// How `writeHistogram` draws.
///
/// ```zig
/// const options: draw.HistogramOptions = .{ .width = 60, .labels = &edges };
/// ```
pub const HistogramOptions = struct {
    /// The cells of a whole line.
    width: u16,
    /// Which way the bars go.
    direction: HistogramDirection = .up,
    /// The rows of the tallest bar that goes up.
    height: u16 = 8,
    /// The empty cells between two bars that go up.
    gap: u16 = 1,
    /// The parts of a bar that goes up: a cell with 0 to 8 eighths.
    columns: [9][]const u8 = .{ " ", "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" },
    /// The name of each bin, such as its lower edge as you want it to show. With
    /// none, the edge shows with one decimal.
    labels: []const []const u8 = &.{},
    /// The characters. Only `full` and `partial` show.
    fill: Fill = .{ .full = "▇", .empty = " " },
    /// The line between the label and the bar.
    axis: []const u8 = "│",
    /// The empty cells before each line.
    indent: u16 = 0,
    /// How the bars look.
    bar_style: Style = .{},
    /// How the labels, the axis and the counts look.
    text_style: Style = .{},
};

/// Writes one line for each bin: its label, a bar and its count. An empty bin
/// shows too, and a bin with a sample shows at least one mark.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeHistogram(terminal, bins, .{ .width = 60 });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeHistogram(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The counts, from `bin`.
    bins: Bins,
    /// How they look.
    options: HistogramOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    if (options.direction == .up) return writeUp(&canvas, bins, options);
    var label_width: usize = 0;
    var most: u64 = 0;
    for (bins.counts, 0..) |count, index| {
        var buffer: [32]u8 = undefined;
        label_width = @max(label_width, safe.safeWidth(label(&buffer, bins, index, options)));
        most = @max(most, count);
    }
    const count_width: usize = @intCast(std.fmt.count("{d}", .{most}));
    // The indent, the label, a space, the axis, the bar, two spaces and the count.
    const used = options.indent + label_width + 1 + safe.safeWidth(options.axis) + 2 + count_width;
    const bar_width = options.width -| used;

    for (bins.counts, 0..) |count, index| {
        var label_buffer: [32]u8 = undefined;
        const name = label(&label_buffer, bins, index, options);
        try canvas.repeat(" ", options.indent + label_width - safe.safeWidth(name), .{});
        _ = try safe.writeCut(&canvas, name, label_width, options.text_style, .{});
        try canvas.text(" ", .{});
        try canvas.text(options.axis, options.text_style);
        const cells = try writeBar(&canvas, count, most, bar_width, options);
        var count_buffer: [32]u8 = undefined;
        const text = std.fmt.bufPrint(&count_buffer, "{d}", .{count}) catch "";
        try canvas.repeat(" ", bar_width - cells + 2 + count_width - text.len, .{});
        try canvas.text(text, options.text_style);
        try canvas.newline();
    }
}

/// The sizes of a histogram with bars that go up.
const Upright = struct {
    /// The count of the tallest bar.
    most: u64,
    /// The cells of the numbers at the left, without the indent.
    label_width: usize,
    /// The cells of one bar.
    bar: usize,
    /// The bins that fit.
    count: usize,

    /// Measures the bins for a width.
    fn of(
        /// The bins.
        bins: Bins,
        /// The settings.
        options: HistogramOptions,
    ) Upright {
        var most: u64 = 0;
        for (bins.counts) |count| most = @max(most, count);
        const label_width: usize = @intCast(std.fmt.count("{d}", .{most}));
        // The indent, the number, a space and the axis.
        const room = options.width -| (options.indent + label_width + 2);
        const share = room / @max(bins.counts.len, 1);
        const bar = @max(share -| options.gap, 1);
        const count = @min(bins.counts.len, room / (bar + options.gap));

        return .{ .most = most, .label_width = label_width, .bar = bar, .count = count };
    }
};

/// Writes bars that stand on an axis, with the counts at the left and the low
/// edges of the bins below.
fn writeUp(
    /// Gets the rows.
    canvas: *Canvas,
    /// The bins.
    bins: Bins,
    /// The settings.
    options: HistogramOptions,
) Error!void {
    const size: Upright = .of(bins, options);
    for (0..options.height) |row| {
        const level = options.height - row;
        const middle: ?u64 = if (row == options.height / 2) size.most / 2 else null;
        const named: ?u64 = if (row == 0) size.most else middle;
        var buffer: [24]u8 = undefined;
        const text = if (named) |number| std.fmt.bufPrint(&buffer, "{d}", .{number}) catch unreachable else "";
        try canvas.repeat(" ", options.indent + size.label_width - text.len, .{});
        try canvas.text(text, options.text_style);
        try canvas.text(" ", .{});
        try canvas.text(options.axis, options.text_style);
        for (bins.counts[0..size.count]) |count| {
            const eighths = if (size.most == 0) 0 else @as(u128, count) * options.height * 8 / size.most;
            // A bin with a sample always shows.
            const shown: usize = @intCast(@max(eighths, @intFromBool(count > 0)));
            const part = @min(shown -| (level - 1) * 8, 8);
            try canvas.repeat(options.columns[part], size.bar, options.bar_style);
            try canvas.repeat(" ", options.gap, .{});
        }
        try canvas.newline();
    }
    try writeAxisRows(canvas, bins, size, options);
}

/// Writes the axis under the bars, and the low edge of each bin that has room.
fn writeAxisRows(
    /// Gets the rows.
    canvas: *Canvas,
    /// The bins.
    bins: Bins,
    /// The sizes.
    size: Upright,
    /// The settings.
    options: HistogramOptions,
) Error!void {
    const step = size.bar + options.gap;
    try canvas.repeat(" ", options.indent + size.label_width + 1, .{});
    try canvas.text("└", options.text_style);
    try canvas.repeat("─", size.count * step, options.text_style);
    try canvas.newline();
    var widest: usize = 0;
    for (0..size.count) |index| {
        var buffer: [32]u8 = undefined;
        widest = @max(widest, safe.safeWidth(label(&buffer, bins, index, options)));
    }
    // Every bin gets a name, or every second one, and so on.
    const every = @max((widest + step) / @max(step, 1), 1);
    try canvas.repeat(" ", options.indent + size.label_width + 2, .{});
    var index: usize = 0;
    while (index < size.count) : (index += every) {
        var buffer: [32]u8 = undefined;
        const text = label(&buffer, bins, index, options);
        const used = try safe.writeCut(canvas, text, every * step, options.text_style, .{});
        try canvas.repeat(" ", every * step - used, .{});
    }
    try canvas.newline();
}

/// Gives the name of a bin.
fn label(
    /// Holds a name that this makes.
    buffer: *[32]u8,
    /// The bins.
    bins: Bins,
    /// The bin.
    index: usize,
    /// The names of the caller.
    options: HistogramOptions,
) []const u8 {
    if (index < options.labels.len) return options.labels[index];

    // An edge too large for the buffer shows with an exponent.
    return std.fmt.bufPrint(buffer, "{d:.1}", .{bins.edge(index)}) catch
        std.fmt.bufPrint(buffer, "{e:.2}", .{bins.edge(index)}) catch "?";
}

/// Writes the bar of one bin.
///
/// Returns the cells that it used.
///
/// Errors: those of `writeStyled`.
fn writeBar(
    /// Gets the bar.
    canvas: *Canvas,
    /// The samples of the bin.
    count: u64,
    /// The samples of the fullest bin.
    most: u64,
    /// The cells of a full bar.
    width: usize,
    /// The characters and the style.
    options: HistogramOptions,
) Error!usize {
    if (count == 0 or width == 0) return 0;
    const steps = options.fill.partial.len + 1;
    const total: usize = @intCast(@max(1, @as(u128, count) * width * steps / most));
    const full = total / steps;
    try canvas.repeat(options.fill.full, full, options.bar_style);
    if (total % steps == 0) return full;
    try canvas.text(options.fill.partial[total % steps - 1], options.bar_style);

    return full + 1;
}
