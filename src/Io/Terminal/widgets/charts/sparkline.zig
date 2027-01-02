//! Sparklines: a small chart of values in one line.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;

/// The characters of a sparkline, from the lowest to the highest. A sparkline is a
/// chart in one line of text.
///
/// ```zig
/// const levels: draw.Levels = .ascii;
/// ```
pub const Levels = enum {
    /// Blocks of 1 to 8 eighths of a cell: `▁▂▃▄▅▆▇█`.
    blocks,
    /// ASCII only: `_.-=+*#@`.
    ascii,
};

/// How `writeSparkline` draws.
///
/// ```zig
/// const options: draw.SparklineOptions = .{ .max = 100 };
/// ```
pub const SparklineOptions = struct {
    /// The characters.
    levels: Levels = .blocks,
    /// The value that fills a cell. `null` takes the largest value.
    max: ?u64 = null,
    /// The value of the lowest character. Raise it, so that values
    /// that are close together do not look flat.
    min: u64 = 0,
    /// A value that means "no value". It shows as a space.
    gap: ?u64 = null,
    /// How it looks.
    style: Style = .{},
};

/// Writes a small chart with one cell for each value, and no new line.
///
/// ```zig
/// // ▁▂▄█▄
/// try stdx.Io.Terminal.draw.writeSparkline(terminal, &.{ 0, 1, 3, 7, 3 }, .{});
/// ```
///
/// A value of 0 gets the lowest character. A value above `max` gets the highest.
/// With a largest value or a `max` of 0, each value gets the lowest character.
/// `target` is a `std.Io.Terminal` or a `Region`.
///
/// Errors: those of `writeStyled`.
pub fn writeSparkline(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// One value for each cell, from left to right. Give only the last values when
    /// there are more than the width of your space.
    values: []const u64,
    /// How it looks.
    options: SparklineOptions,
) Error!void {
    const levels: [8][]const u8 = switch (options.levels) {
        .blocks => .{ "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" },
        .ascii => .{ "_", ".", "-", "=", "+", "*", "#", "@" },
    };
    var max: u64 = options.max orelse 0;
    if (options.max == null) {
        for (values) |value| {
            if (value != options.gap) max = @max(max, value);
        }
    }
    const span = max -| options.min;

    var canvas: Canvas = .of(target);
    for (values) |value| {
        if (value == options.gap) {
            try canvas.text(" ", .{});
            continue;
        }
        const above = @min(value, max) -| options.min;
        const level: usize = if (span == 0) 0 else @intCast(@as(u128, above) * 7 / span);
        try canvas.text(levels[level], options.style);
    }
}
