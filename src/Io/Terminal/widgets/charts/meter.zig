//! A meter of small marks in one line, such as the load of a processor. It can
//! colour by how full it is, and it can stack several parts.
//!
//! ```zig
//! const draw = stdx.Io.Terminal.draw;
//! draw.writeMeter(area.row(0), 0.72, .{});
//! draw.writeStackedMeter(area.row(1), &.{
//!     .{ .fraction = 0.4, .style = .{ .foreground = .{ .basic = .blue } } },
//!     .{ .fraction = 0.2, .style = .{ .foreground = .{ .basic = .magenta } } },
//! }, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var used: f64 = undefined;
// docs:context var size: f64 = undefined;

/// What chooses the style of a mark.
///
/// ```zig
/// const tone: stdx.Io.Terminal.draw.MeterTone = .position;
/// ```
pub const MeterTone = enum {
    /// The whole meter has the style of its value.
    value,
    /// Each mark has the style of its place, so that the end of a full meter
    /// warns.
    position,
};

/// How a meter looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.draw.MeterOptions = .{ .warn = 0.6, .critical = 0.85 };
/// ```
pub const MeterOptions = struct {
    /// One cell for each filled mark.
    mark: []const u8 = "▪",
    /// One cell for each empty mark.
    empty_mark: []const u8 = "▪",
    /// Uses `#` and `.` in place of the marks.
    ascii: bool = false,
    /// What chooses the style.
    tone: MeterTone = .value,
    /// The part where the meter warns, from 0 to 1.
    warn: f64 = 0.7,
    /// The part where the meter is critical, from 0 to 1.
    critical: f64 = 0.9,
    /// Below the limits.
    style: Style = .{ .foreground = .{ .basic = .green } },
    /// From `warn`.
    warn_style: Style = .{ .foreground = .{ .basic = .yellow } },
    /// From `critical`.
    critical_style: Style = .{ .foreground = .{ .basic = .red } },
    /// The empty marks.
    empty_style: Style = .{ .dim = true },
};

/// One part of a stacked meter.
///
/// ```zig
/// const part: stdx.Io.Terminal.draw.MeterPart = .{ .fraction = 0.25 };
/// ```
pub const MeterPart = struct {
    /// The part of the whole, from 0 to 1.
    fraction: f64,
    /// How its marks look.
    style: Style = .{},
};

/// Gives a value from 0 to 1. NaN counts as 0.
fn clamp(
    /// Any number.
    value: f64,
) f64 {
    return if (std.math.isNan(value)) 0 else std.math.clamp(value, 0, 1);
}

/// Gives the number of filled marks of a meter. A value above 0 has at least one
/// mark, so that a small load still shows.
fn filled(
    /// From 0 to 1.
    fraction: f64,
    /// The marks of the meter.
    columns: u16,
) u16 {
    const marks: u16 = @intFromFloat(@round(fraction * @as(f64, @floatFromInt(columns))));

    return if (fraction > 0 and columns > 0) @max(marks, 1) else marks;
}

/// Gives the style of a part of the whole.
fn styleAt(
    /// The limits and the styles.
    options: MeterOptions,
    /// From 0 to 1.
    fraction: f64,
) Style {
    if (fraction >= options.critical) return options.critical_style;

    return if (fraction >= options.warn) options.warn_style else options.style;
}

/// Writes a meter across the first line of a region, one mark for each cell.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeMeter(area.row(0), used / size, .{ .tone = .position });
/// ```
pub fn writeMeter(
    /// Where it goes.
    area: Region,
    /// From 0 to 1. A value outside goes to the nearest limit.
    fraction: f64,
    /// The marks and the styles.
    options: MeterOptions,
) void {
    const value = clamp(fraction);
    const count = filled(value, area.columns);
    for (0..area.columns) |index| {
        const column: u16 = @intCast(index);
        const on = column < count;
        const place = (@as(f64, @floatFromInt(column)) + 0.5) / @as(f64, @floatFromInt(area.columns));
        const style = if (!on) options.empty_style else styleAt(options, switch (options.tone) {
            .value => value,
            .position => place,
        });
        writeMark(area, column, on, style, options);
    }
}

/// Writes a meter of several parts, one after the other. Parts past the end of
/// the meter are lost.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeStackedMeter(area.row(0), &.{ .{ .fraction = 0.5 }, .{ .fraction = 0.1 } }, .{});
/// ```
pub fn writeStackedMeter(
    /// Where it goes.
    area: Region,
    /// The parts, from the left.
    parts: []const MeterPart,
    /// The marks and the style of the empty marks. The limits and `tone` do not
    /// count, because each part has its own style.
    options: MeterOptions,
) void {
    var column: u16 = 0;
    var total: f64 = 0;
    for (parts) |part| {
        total = clamp(total + clamp(part.fraction));
        // The end of each part comes from the sum, so the rounding does not grow.
        const end = @max(filled(total, area.columns), column);
        while (column < end) : (column += 1) writeMark(area, column, true, part.style, options);
    }
    while (column < area.columns) : (column += 1) writeMark(area, column, false, options.empty_style, options);
}

/// Writes one mark.
fn writeMark(
    /// The meter.
    area: Region,
    /// The cell from the left.
    column: u16,
    /// A filled mark.
    on: bool,
    /// How it looks.
    style: Style,
    /// The marks.
    options: MeterOptions,
) void {
    const plain: []const u8 = if (on) "#" else ".";
    const fancy = if (on) options.mark else options.empty_mark;
    _ = area.printAt(.{ .column = column }, if (options.ascii) plain else fancy, style);
}
