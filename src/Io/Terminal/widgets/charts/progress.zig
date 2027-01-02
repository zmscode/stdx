//! Progress bars, and the characters that fill them.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Style = terminal_module.Style;
const Error = terminal_module.StyleError;
const Gradient = @import("../text/gradient.zig").Gradient;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var done: f64 = undefined;
// docs:context var total: f64 = undefined;

/// The characters of a progress bar. Each one must be one cell wide.
///
/// ```zig
/// const dots: draw.Fill = .{ .full = "•", .empty = "·" };
/// ```
pub const Fill = struct {
    /// A full cell.
    full: []const u8,
    /// An empty cell.
    empty: []const u8,
    /// Cells that are partly full, from the least to the most. It can be empty,
    /// and the bar then moves in steps of one cell.
    partial: []const []const u8 = &.{},

    /// Solid blocks, in steps of an eighth of a cell: `██▌  `.
    pub const blocks: Fill = .{
        .full = "█",
        .empty = " ",
        .partial = &.{ "▏", "▎", "▍", "▌", "▋", "▊", "▉" },
    };

    /// Solid blocks on a light background: `██░░░`.
    pub const shades: Fill = .{ .full = "█", .empty = "░" };

    /// A thick line on a thin line: `━━───`.
    pub const line: Fill = .{ .full = "━", .empty = "─", .partial = &.{"╸"} };

    /// ASCII only: `##---`.
    pub const ascii: Fill = .{ .full = "#", .empty = "-" };
};

/// How `writeProgressBar` draws.
///
/// ```zig
/// const options: draw.ProgressOptions = .{ .width = 30, .fill = .shades, .percent = true };
/// ```
pub const ProgressOptions = struct {
    /// The number of cells of the bar, without the percentage. `null` fills a
    /// region, and gives 40 cells on a terminal.
    width: ?u16 = null,
    /// The characters.
    fill: Fill = .blocks,
    /// How the done part looks. A gradient replaces its foreground.
    style: Style = .{},
    /// How the part that is not done looks.
    empty_style: Style = .{},
    /// Colours along the full width of the bar.
    gradient: ?Gradient = null,
    /// Writes the percentage after the bar, such as ` 42%`.
    percent: bool = false,
    /// Shows at least the smallest mark for a fraction above 0, and `<1%`.
    show_nonzero: bool = false,
};

/// Writes a progress bar, with no new line. To move the bar on a terminal, write
/// `\r` and then write it again. `target` is a `std.Io.Terminal` or a `Region`.
///
/// ```zig
/// try terminal.writer.writeByte('\r');
/// try stdx.Io.Terminal.draw.writeProgressBar(terminal, done / total, .{ .percent = true });
/// try terminal.writer.flush();
/// ```
///
/// A cell shows as full only when its work is done, and the percentage rounds
/// down. Thus 100% shows only at the end.
///
/// Errors: those of `writeStyled`.
pub fn writeProgressBar(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The part that is done, from 0 to 1. A value outside goes to the nearest
    /// limit, and NaN counts as 0.
    fraction: f64,
    /// How it looks.
    options: ProgressOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    const done: f64 = if (std.math.isNan(fraction)) 0 else std.math.clamp(fraction, 0, 1);
    const width = options.width orelse barWidth(&canvas, options.percent);
    const steps: usize = options.fill.partial.len + 1;
    var total: usize = @intFromFloat(done * @as(f64, @floatFromInt(width * steps)));
    if (options.show_nonzero and done > 0 and width > 0) total = @max(total, 1);
    const full = total / steps;
    const part = total % steps;

    try writeCells(&canvas, options.fill.full, .{ .start = 0, .count = full, .width = width }, options);
    var used = full;
    if (part > 0) {
        const cells: Cells = .{ .start = full, .count = 1, .width = width };
        try writeCells(&canvas, options.fill.partial[part - 1], cells, options);
        used += 1;
    }
    try canvas.repeat(options.fill.empty, width - used, options.empty_style);
    if (options.percent) {
        var buffer: [8]u8 = undefined;
        const percent: u8 = @intFromFloat(done * 100);
        // The text is at most ` 100%`, so it fits.
        var label = std.fmt.bufPrint(&buffer, " {d:>3}%", .{percent}) catch unreachable;
        if (options.show_nonzero and percent == 0 and done > 0) {
            label = std.fmt.bufPrint(&buffer, "  <1%", .{}) catch unreachable;
        }
        try canvas.text(label, .{});
    }
}

/// Gives the width of a bar that has no width of its own.
fn barWidth(
    /// The target of the bar.
    canvas: *const Canvas,
    /// `true` when the percentage needs room.
    percent: bool,
) u16 {
    return switch (canvas.*) {
        .terminal => 40,
        // 5 cells for the percentage.
        .region => |pane| pane.region.columns -| @as(u16, if (percent) 5 else 0),
    };
}

/// Some done cells of a progress bar.
const Cells = struct {
    /// The first cell.
    start: usize,
    /// The number of cells.
    count: usize,
    /// The width of the whole bar, for the gradient.
    width: usize,
};

/// Writes done cells of a progress bar.
///
/// Errors: those of `writeStyled`.
fn writeCells(
    /// Gets the cells.
    canvas: *Canvas,
    /// The character of a cell.
    glyph: []const u8,
    /// Which cells, and the width of the bar.
    cells: Cells,
    /// The styles and the gradient.
    options: ProgressOptions,
) Error!void {
    const gradient = options.gradient orelse return canvas.repeat(glyph, cells.count, options.style);
    for (cells.start..cells.start + cells.count) |cell| {
        var style = options.style;
        style.foreground = .{ .rgb = gradient.at(cell, cells.width) };
        try canvas.text(glyph, style);
    }
}
