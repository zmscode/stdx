//! The tiles of a dashboard: a large value with its change and its history, and a
//! gauge with limits.
//!
//! ```zig
//! const draw = stdx.Io.Terminal.draw;
//! draw.writeStat(left, .{ .label = "requests/s", .value = "12.4k", .change = 0.08, .history = &rates });
//! draw.writeGauge(right, 0.72, .{ .label = "disk" });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const progress_bar = @import("../charts/progress.zig");
const sparkline = @import("../charts/sparkline.zig");
const safe = @import("../text/safe.zig");
const digits = @import("digits.zig");

const Style = terminal_module.Style;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var left: stdx.Io.Terminal.Region = undefined;
// docs:context var right: stdx.Io.Terminal.Region = undefined;
// docs:context var rates: [8]u64 = @splat(0);
// docs:context var used: f64 = 1;
// docs:context var size: f64 = 2;

/// What `writeStat` shows.
///
/// ```zig
/// const options: stdx.Io.Terminal.draw.StatOptions = .{ .label = "p99", .value = "41", .unit = "ms", .better = .lower };
/// ```
pub const StatOptions = struct {
    /// What the value is.
    label: []const u8,
    /// The value as text.
    value: []const u8,
    /// The unit, after the value.
    unit: []const u8 = "",
    /// The change as a part, such as 0.08 for 8 percent more. `null`, NaN and
    /// infinity show no change.
    change: ?f64 = null,
    /// Which change is good, for its colour.
    better: Better = .higher,
    /// Values for a sparkline, the oldest first. The last ones show.
    history: []const u64 = &.{},
    /// Shows the value in characters of 3 rows, when they fit and the value has
    /// only digits and marks that `digits` has.
    large: bool = true,
    /// Uses ASCII characters only.
    ascii: bool = false,
    /// How the label and the unit look.
    label_style: Style = .{ .dim = true },
    /// How the value looks.
    value_style: Style = .{ .bold = true },
    /// How a good change looks.
    good_style: Style = .{ .foreground = .{ .basic = .green } },
    /// How a bad change looks.
    bad_style: Style = .{ .foreground = .{ .basic = .red } },
    /// How the sparkline looks.
    history_style: Style = .{ .foreground = .{ .basic = .cyan } },

    /// The direction of a good change.
    ///
    /// ```zig
    /// const errors: stdx.Io.Terminal.draw.StatOptions = .{ .label = "errors", .value = "3", .better = .lower };
    /// ```
    pub const Better = enum {
        /// More is good.
        higher,
        /// Less is good.
        lower,
    };
};

/// Writes a tile. From the top: the label, the value, the change and the
/// sparkline. A short area drops the sparkline first, and one row shows the label,
/// the value and the change side by side.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeStat(area, .{ .label = "memory", .value = "512", .unit = "MiB" });
/// ```
pub fn writeStat(
    /// Where it goes.
    area: Region,
    /// The value and how it looks.
    options: StatOptions,
) void {
    if (area.rows == 0) return;
    var change: [32]u8 = undefined;
    const text, const style = changeText(&change, options);
    if (area.rows == 1) {
        var canvas: Canvas = .of(area);
        put(&canvas, options.label, options.label_style);
        put(&canvas, " ", .{});
        put(&canvas, options.value, options.value_style);
        put(&canvas, options.unit, options.label_style);
        put(&canvas, " ", .{});
        put(&canvas, text, style);
        return;
    }
    var label: Canvas = .of(area.row(0));
    put(&label, options.label, options.label_style);
    const is_large = options.large and !options.ascii and area.rows >= 1 + digits.height and
        digits.width(options.value) != null and digits.width(options.value).? <= area.columns;
    var row: u16 = 1;
    var after: Canvas = .of(area.row(row));
    if (is_large) {
        digits.write(area.sub(.{ .row = row }, .{ .rows = digits.height, .columns = area.columns }), options.value, options.value_style);
        row += digits.height;
        // The unit sits on the base line of the large characters.
        after = .of(area.row(row - 1));
        after.region.cursor.column = @intCast(digits.width(options.value).? + 1);
        put(&after, options.unit, options.label_style);
    } else {
        put(&after, options.value, options.value_style);
        put(&after, " ", .{});
        put(&after, options.unit, options.label_style);
        row += 1;
    }
    if (text.len > 0 and row < area.rows) {
        area.row(row).print(text, style);
        row += 1;
    }
    if (options.history.len == 0 or row >= area.rows) return;
    const count = @min(options.history.len, area.columns);
    // A region has no errors.
    sparkline.writeSparkline(area.row(row), options.history[options.history.len - count ..], .{
        .levels = if (options.ascii) .ascii else .blocks,
        .style = options.history_style,
    }) catch unreachable;
}

/// Writes text from the caller at the cursor of a region, safe.
fn put(
    /// A canvas of a region.
    canvas: *Canvas,
    /// Any bytes.
    text: []const u8,
    /// How it looks.
    style: Style,
) void {
    const room = canvas.region.region.columns -| canvas.region.cursor.column;
    // A region has no errors.
    _ = safe.writeCut(canvas, text, room, style, .{ .mark = "" }) catch unreachable;
}

/// Makes the text of a change, such as `▲ 8.0%`, and gives its style.
fn changeText(
    /// Holds the text.
    buffer: []u8,
    /// The change and the styles.
    options: StatOptions,
) struct { []const u8, Style } {
    const change = options.change orelse return .{ "", .{} };
    if (!std.math.isFinite(change)) return .{ "", .{} };
    // A very large change has no use, and would not fit.
    const percent = std.math.clamp(change * 100, -99999, 99999);
    const is_flat = @abs(percent) < 0.05;
    const up: []const u8 = if (options.ascii) "+" else "▲";
    const down: []const u8 = if (options.ascii) "-" else "▼";
    const flat: []const u8 = if (options.ascii) "=" else "•";
    const mark = if (is_flat) flat else if (percent > 0) up else down;
    const is_good = (percent > 0) == (options.better == .higher);
    const style = if (is_flat) options.label_style else if (is_good) options.good_style else options.bad_style;
    // The buffer holds a mark and 7 digits.
    const text = std.fmt.bufPrint(buffer, "{s} {d:.1}%", .{ mark, @abs(percent) }) catch unreachable;

    return .{ text, style };
}

/// How `writeGauge` looks. A value at a limit or above has the style and the mark
/// of the limit.
///
/// ```zig
/// const options: stdx.Io.Terminal.draw.GaugeOptions = .{ .label = "cpu", .warn = 0.5, .critical = 0.8 };
/// ```
pub const GaugeOptions = struct {
    /// What the gauge measures.
    label: []const u8 = "",
    /// The part where the gauge warns, from 0 to 1.
    warn: f64 = 0.7,
    /// The part where the gauge is critical, from 0 to 1.
    critical: f64 = 0.9,
    /// Uses ASCII characters only.
    ascii: bool = false,
    /// How the label looks.
    label_style: Style = .{},
    /// The bar below the limits.
    style: Style = .{ .foreground = .{ .basic = .green } },
    /// The bar from `warn`.
    warn_style: Style = .{ .foreground = .{ .basic = .yellow } },
    /// The bar from `critical`.
    critical_style: Style = .{ .foreground = .{ .basic = .red }, .bold = true },
    /// The part of the bar that is empty.
    empty_style: Style = .{ .dim = true },
};

/// Writes a gauge: a label, a bar, the percentage, and `!` or `!!` above a limit.
/// With 2 rows or more, the label is above the bar.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeGauge(area.row(0), used / size, .{ .label = "disk" });
/// ```
pub fn writeGauge(
    /// Where it goes.
    area: Region,
    /// The value as a part, from 0 to 1. A value outside goes to the nearest
    /// limit, and NaN counts as 0.
    fraction: f64,
    /// The label, the limits and the styles.
    options: GaugeOptions,
) void {
    const done: f64 = if (std.math.isNan(fraction)) 0 else std.math.clamp(fraction, 0, 1);
    const is_critical = done >= options.critical;
    const is_warn = done >= options.warn;
    const style = if (is_critical) options.critical_style else if (is_warn) options.warn_style else options.style;
    const mark: []const u8 = if (is_critical) "!!" else if (is_warn) "!" else "";
    var line = area.row(0);
    if (area.rows > 1 and options.label.len > 0) {
        var label: Canvas = .of(line);
        put(&label, options.label, options.label_style);
        line = area.row(1);
    } else if (options.label.len > 0) {
        var label: Canvas = .of(line);
        put(&label, options.label, options.label_style);
        const used = @min(label.region.cursor.column + 1, line.columns);
        line = line.sub(.{ .column = used }, .{ .rows = 1, .columns = line.columns - used });
    }
    // The cells of ` 100% !!`.
    const tail: u16 = 8;
    const width = if (line.columns > tail + 2) line.columns - tail else 0;
    const bar = line.sub(.{}, .{ .rows = 1, .columns = width });
    // A region has no errors.
    progress_bar.writeProgressBar(bar, done, .{
        .fill = if (options.ascii) .ascii else .shades,
        .style = style,
        .empty_style = options.empty_style,
    }) catch unreachable;
    var buffer: [16]u8 = undefined;
    const percent: u8 = @intFromFloat(done * 100);
    // The text is at most ` 100% !!`, so it fits.
    const text = std.fmt.bufPrint(&buffer, "{s}{d:>3}% {s}", .{ if (width > 0) " " else "", percent, mark }) catch unreachable;
    _ = line.printAt(.{ .column = width }, std.mem.trimEnd(u8, text, " "), style);
}
