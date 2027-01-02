//! Ranked bars: a label, a bar and a value on each line, on one scale.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Fill = @import("progress.zig").Fill;
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;

/// One line of `writeBars`.
///
/// ```zig
/// const bar: draw.Bar = .{ .label = "sort", .value = 404.4, .text = "404.4 ms" };
/// ```
pub const Bar = struct {
    /// The name, before the bar.
    label: []const u8,
    /// The length of the bar. A value below 0, and NaN, count as 0.
    value: f64,
    /// The value as you want it to show, after the bar.
    text: []const u8 = "",
    /// How this bar looks, to mark the line that matters.
    style: ?Style = null,
};

/// How `writeBars` draws.
///
/// ```zig
/// const options: draw.BarsOptions = .{ .width = 60, .indent = 2 };
/// ```
pub const BarsOptions = struct {
    /// The cells of a whole line.
    width: u16,
    /// The characters.
    fill: Fill = .line,
    /// The value of a full bar. `null` takes the largest value.
    max: ?f64 = null,
    /// The empty cells before each line.
    indent: u16 = 0,
    /// The empty cells between the label, the bar and the value.
    gap: u16 = 1,
    /// How the labels look.
    label_style: Style = .{},
    /// How the bars look.
    bar_style: Style = .{},
    /// How the values look.
    text_style: Style = .{},
    /// The mark of a label that is cut.
    mark: []const u8 = "…",
};

/// The cells of the parts of a line.
const Layout = struct {
    /// The cells of the labels.
    label: usize,
    /// The cells of the bars. 0 leaves them out.
    bar: usize,
    /// The cells of the values.
    text: usize,
};

/// Writes one line for each bar. In the order that you give them: sort them first.
/// A value above 0 shows at least the smallest mark. With too little space, the
/// bars go and the labels and the values stay.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeBars(terminal, &.{
///     .{ .label = "sort", .value = 404.4, .text = "404.4 ms" },
///     .{ .label = "fill", .value = 43.6, .text = "43.6 ms" },
/// }, .{ .width = 60 });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeBars(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The lines.
    bars: []const Bar,
    /// How they look.
    options: BarsOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    const layout = measure(bars, options);
    var max = options.max orelse 0;
    if (options.max == null) {
        for (bars) |bar| {
            if (std.math.isFinite(bar.value)) max = @max(max, bar.value);
        }
    }
    for (bars) |bar| {
        try writeLine(&canvas, bar, layout, max, options);
        try canvas.newline();
    }
}

/// Shares the width of a line between its parts.
fn measure(
    /// The lines.
    bars: []const Bar,
    /// The width, the indent and the gap.
    options: BarsOptions,
) Layout {
    var label: usize = 0;
    var text: usize = 0;
    for (bars) |bar| {
        label = @max(label, safe.safeWidth(bar.label));
        text = @max(text, safe.safeWidth(bar.text));
    }
    const room: usize = options.width -| options.indent;
    const text_part = if (text > 0) text + options.gap else 0;
    const bar = room -| (label + options.gap + text_part);
    label = @min(label, room -| text_part);

    return .{ .label = label, .bar = bar, .text = @min(text, room -| (label + options.gap)) };
}

/// Writes one line, with no new line.
///
/// Errors: those of `writeStyled`.
fn writeLine(
    /// Gets the line.
    canvas: *Canvas,
    /// The label and the value.
    bar: Bar,
    /// The cells of each part.
    layout: Layout,
    /// The value of a full bar.
    max: f64,
    /// How it looks.
    options: BarsOptions,
) Error!void {
    try canvas.repeat(" ", @min(options.indent, options.width), .{});
    const cut: safe.TruncateOptions = .{ .mark = options.mark };
    const used = try safe.writeCut(canvas, bar.label, layout.label, options.label_style, cut);
    var pending = layout.label - used;
    const has_text = layout.text > 0 and bar.text.len > 0;
    // A line with no bar and no value gets no spaces at its end.
    const has_bar = layout.bar > 0 and bar.value > 0 and max > 0;
    if (layout.bar > 0 and (has_bar or has_text)) {
        try canvas.repeat(" ", pending + options.gap, .{});
        pending = layout.bar;
        if (has_bar) pending -= try writeBar(canvas, bar, layout.bar, max, options);
    }
    if (!has_text) return;
    const text_width = @min(safe.safeWidth(bar.text), layout.text);
    try canvas.repeat(" ", pending + options.gap + layout.text - text_width, .{});
    _ = try safe.writeCut(canvas, bar.text, layout.text, options.text_style, cut);
}

/// Writes the bar of one line, for a value and a `max` above 0.
///
/// Returns the cells that it used.
///
/// Errors: those of `writeStyled`.
fn writeBar(
    /// Gets the bar.
    canvas: *Canvas,
    /// Its value and style.
    bar: Bar,
    /// The cells of a full bar.
    width: usize,
    /// The value of a full bar.
    max: f64,
    /// The characters and the style.
    options: BarsOptions,
) Error!usize {
    const style = bar.style orelse options.bar_style;
    const steps = options.fill.partial.len + 1;
    const part = @min(bar.value / max, 1);
    const exact = part * @as(f64, @floatFromInt(width * steps));
    // At least one step, so that a small value does not look like 0.
    const total: usize = @max(1, @as(usize, @intFromFloat(exact)));
    const full = total / steps;
    try canvas.repeat(options.fill.full, full, style);
    if (total % steps == 0) return full;
    try canvas.text(options.fill.partial[total % steps - 1], style);

    return full + 1;
}
