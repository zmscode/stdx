//! A slider: a number on a track, horizontal or vertical. The user moves it with
//! keys, a click, a drag or the wheel.
//!
//! ```zig
//! var volume: stdx.Io.Terminal.Slider = .{ .value = 40 };
//! // For each event:
//! if (volume.handle(event) == .changed) setVolume(volume.value);
//! // In each frame:
//! volume.draw(area, .{ .focused = true });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control = @import("control.zig");

const Style = terminal_module.Style;
const Position = terminal_module.Position;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var volume: stdx.Io.Terminal.Slider = undefined;
// docs:context var setVolume: *const fn (f64) void = undefined;

/// The type of this file.
const Slider = @This();

/// The number. A number outside the limits shows at the nearest limit.
value: f64 = 0,
/// The smallest number. A value that is not finite counts as 0.
min: f64 = 0,
/// The largest number. When it is below `min` or not finite, it counts as `min`.
max: f64 = 100,
/// How much one arrow key or wheel step changes the number. A click gives a
/// number that is `min` plus a whole number of steps. 0 permits each number.
step: f64 = 1,
/// How much Page Up and Page Down change the number.
page: f64 = 10,
/// Which way the track goes.
orientation: Orientation = .horizontal,
/// Where the last `draw` wrote the track, in cells of the screen.
place: ?Region.Rect = null,
/// `true` while a button that went down on the track is down.
is_dragged: bool = false,

/// Which way a slider goes.
///
/// ```zig
/// var level: stdx.Io.Terminal.Slider = .{ .orientation = .vertical };
/// ```
pub const Orientation = enum {
    /// From left to right.
    horizontal,
    /// From bottom to top.
    vertical,
};

/// The characters of the track. Each one must be one cell wide. The filled part
/// and the thumb differ with no colour.
///
/// ```zig
/// volume.draw(area, .{ .glyphs = .ascii });
/// ```
pub const Glyphs = struct {
    /// The part below the value, in a horizontal track.
    filled: []const u8 = "━",
    /// The part above the value, in a horizontal track.
    empty: []const u8 = "─",
    /// The part below the value, in a vertical track.
    filled_vertical: []const u8 = "┃",
    /// The part above the value, in a vertical track.
    empty_vertical: []const u8 = "│",
    /// The place of the value.
    thumb: []const u8 = "●",
    /// The place of the value with the focus.
    thumb_focused: []const u8 = "◆",

    /// ASCII only.
    pub const ascii: Glyphs = .{
        .filled = "=",
        .empty = "-",
        .filled_vertical = "#",
        .empty_vertical = "|",
        .thumb = "O",
        .thumb_focused = "@",
    };
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Slider.Options = .{ .decimals = 1, .unit = " dB" };
/// ```
pub const Options = struct {
    /// `true` when the slider has the focus.
    focused: bool = false,
    /// `true` to write the number: after a horizontal track, and below a vertical
    /// one.
    show_value: bool = true,
    /// The digits after the point of the number, at most 6.
    decimals: u3 = 0,
    /// After the number, such as `%`.
    unit: []const u8 = "",
    /// How the filled part looks.
    filled_style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// How the empty part looks.
    empty_style: Style = .{ .dim = true },
    /// How the thumb looks.
    thumb_style: Style = .{ .bold = true },
    /// How the number looks.
    value_style: Style = .{},
    /// The characters.
    glyphs: Glyphs = .{},
};

/// The limits, as finite numbers with `low` not above `high`.
const Limits = struct {
    /// The smallest number.
    low: f64,
    /// The largest number.
    high: f64,
};

/// Gives the limits as finite numbers.
fn limits(
    /// The slider.
    slider: Slider,
) Limits {
    const low = if (std.math.isFinite(slider.min)) slider.min else 0;
    const high = if (std.math.isFinite(slider.max) and slider.max >= low) slider.max else low;

    return .{ .low = low, .high = high };
}

/// Gives the value that shows: inside the limits, and `low` for a value that is
/// not a number.
fn shown(
    /// The slider.
    slider: Slider,
) f64 {
    const range = slider.limits();
    if (std.math.isNan(slider.value)) return range.low;

    return std.math.clamp(slider.value, range.low, range.high);
}

/// Gives the place of the value on the track.
///
/// ```zig
/// const part = volume.fraction(); // 0.4 for 40 of 0 to 100
/// ```
///
/// Returns a number from 0 to 1. It is 0 for a value that is not a number, and for
/// limits that are equal.
pub fn fraction(
    /// The slider.
    slider: Slider,
) f64 {
    const range = slider.limits();
    // Halves cannot overflow.
    const span = range.high / 2 - range.low / 2;
    if (span <= 0 or std.math.isNan(slider.value)) return 0;

    return std.math.clamp((slider.value / 2 - range.low / 2) / span, 0, 1);
}

/// Writes the track in `area`: its first line when it is horizontal, and its first
/// column when it is vertical.
///
/// ```zig
/// volume.draw(area, .{ .unit = "%" });
/// ```
pub fn draw(
    /// The slider. It keeps the place of the track for the mouse.
    slider: *Slider,
    /// Where it goes.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    switch (slider.orientation) {
        .horizontal => slider.drawAcross(area.row(0), options),
        .vertical => slider.drawUp(area, options),
    }
}

/// Writes a horizontal track, and the number after it.
fn drawAcross(
    /// The slider.
    slider: *Slider,
    /// One line.
    line: Region,
    /// How it looks.
    options: Options,
) void {
    var buffer: [384]u8 = undefined;
    var low: [384]u8 = undefined;
    var high: [384]u8 = undefined;
    const range = slider.limits();
    const text = number(&buffer, slider.shown(), options.decimals);
    // The widest limit gives the width, so that the track does not change.
    const low_len = number(&low, range.low, options.decimals).len;
    const widest = @max(low_len, number(&high, range.high, options.decimals).len, text.len);
    const unit_width = terminal_module.draw.textWidth(options.unit);
    const taken = widest + unit_width + 1;
    const shows_value = options.show_value and taken + 2 <= line.columns;
    const columns: u16 = if (shows_value) line.columns - @as(u16, @intCast(taken)) else line.columns;
    const track = line.sub(.{}, .{ .rows = line.rows, .columns = columns });
    slider.place = track.rect();
    if (columns == 0) return;

    const thumb = cellOf(slider.fraction(), columns);
    const glyphs = options.glyphs;
    for (0..columns) |index| {
        const at: u16 = @intCast(index);
        const style = if (at < thumb) options.filled_style else options.empty_style;
        _ = track.printAt(.{ .column = at }, if (at < thumb) glyphs.filled else glyphs.empty, style);
    }
    const mark = if (options.focused) glyphs.thumb_focused else glyphs.thumb;
    _ = track.printAt(.{ .column = thumb }, mark, options.thumb_style);
    if (!shows_value) return;
    const column = columns + 1 + @as(u16, @intCast(widest - text.len));
    const end = control.put(line, column, text, options.value_style);
    _ = control.put(line, end, options.unit, options.value_style);
}

/// Writes a vertical track, and the number below it.
fn drawUp(
    /// The slider.
    slider: *Slider,
    /// The whole region.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    const shows_value = options.show_value and area.rows > 2;
    const rows = area.rows - @intFromBool(shows_value);
    const track = area.sub(.{}, .{ .rows = rows, .columns = @min(area.columns, 1) });
    slider.place = track.rect();
    if (rows == 0 or area.columns == 0) return;

    // The thumb counts from the bottom.
    const thumb = rows - 1 - cellOf(slider.fraction(), rows);
    const glyphs = options.glyphs;
    for (0..rows) |index| {
        const at: u16 = @intCast(index);
        const style = if (at > thumb) options.filled_style else options.empty_style;
        const glyph = if (at > thumb) glyphs.filled_vertical else glyphs.empty_vertical;
        _ = track.printAt(.{ .row = at }, glyph, style);
    }
    const mark = if (options.focused) glyphs.thumb_focused else glyphs.thumb;
    _ = track.printAt(.{ .row = thumb }, mark, options.thumb_style);
    if (!shows_value) return;
    var buffer: [384]u8 = undefined;
    const text = number(&buffer, slider.shown(), options.decimals);
    const end = control.put(area.row(rows), 0, text, options.value_style);
    _ = control.put(area.row(rows), end, options.unit, options.value_style);
}

/// Gives the cell of a fraction on a track of `len` cells, from 0.
fn cellOf(
    /// From 0 to 1.
    part: f64,
    /// The cells of the track, not 0.
    len: u16,
) u16 {
    return @intFromFloat(@round(part * @as(f64, @floatFromInt(len - 1))));
}

/// Writes a number into `buffer`. Returns `?` when it does not fit.
fn number(
    /// Holds the result.
    buffer: []u8,
    /// The number.
    value: f64,
    /// The digits after the point.
    decimals: u3,
) []const u8 {
    return std.fmt.bufPrint(buffer, "{d:.[1]}", .{ value, @as(usize, @min(decimals, 6)) }) catch "?";
}

/// Moves with Left and Right when horizontal, and with Up and Down when vertical.
/// Page Up, Page Down, Home and End also move it. The wheel moves it. A press on
/// the track sets the value, and a drag follows the pointer. Send keys only when
/// the slider has the focus.
///
/// ```zig
/// if (volume.handle(event) == .changed) setVolume(volume.value);
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The slider.
    slider: *Slider,
    /// The event.
    event: input_parser.Event,
) control.Result {
    switch (event) {
        .key => |key| return slider.handleKey(key),
        .mouse => |mouse| return slider.handleMouse(mouse),
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => return .ignored,
    }
}

/// Does the part of `handle` for a key. Returns what the key did.
fn handleKey(
    /// The slider.
    slider: *Slider,
    /// The key.
    key: input_parser.Key,
) control.Result {
    if (!control.isPlain(key)) return .ignored;
    const across = slider.orientation == .horizontal;
    const lower: input_parser.Key = if (across) .left else .down;
    const raise: input_parser.Key = if (across) .right else .up;
    if (key.is(lower)) return slider.move(-slider.stepSize());
    if (key.is(raise)) return slider.move(slider.stepSize());
    if (key.is(.page_down)) return slider.move(-slider.page);
    if (key.is(.page_up)) return slider.move(slider.page);
    if (key.is(.home)) return slider.set(slider.limits().low);
    if (key.is(.end)) return slider.set(slider.limits().high);

    return .ignored;
}

/// Gives the change of one step. With no step, it is one hundredth of the range.
fn stepSize(
    /// The slider.
    slider: Slider,
) f64 {
    if (slider.step > 0 and std.math.isFinite(slider.step)) return slider.step;
    const range = slider.limits();

    return range.high / 100 - range.low / 100;
}

/// Adds `change` to the value. Returns `.changed` when the value changed.
fn move(
    /// The slider.
    slider: *Slider,
    /// The number to add.
    change: f64,
) control.Result {
    const from = if (std.math.isNan(slider.value)) slider.limits().low else slider.value;

    return slider.set(from + change);
}

/// Sets the value inside the limits. Returns `.changed` when it changed.
fn set(
    /// The slider.
    slider: *Slider,
    /// The wanted number. A value that is not a number changes nothing.
    value: f64,
) control.Result {
    if (std.math.isNan(value)) return .used;
    const range = slider.limits();
    const next = std.math.clamp(value, range.low, range.high);
    if (next == slider.value) return .used;
    slider.value = next;

    return .changed;
}

/// Sets the value from the cell of the pointer. Returns what happened.
fn point(
    /// The slider, with a track.
    slider: *Slider,
    /// The cell of the screen.
    position: Position,
) control.Result {
    const rect = slider.place orelse return .ignored;
    const across = slider.orientation == .horizontal;
    const len = if (across) rect.size.width else rect.size.height;
    if (len <= 1) return .used;
    const from_start = if (across)
        @as(i32, position.column) - rect.origin.x
    else
        rect.origin.y + len - 1 - @as(i32, position.row);
    const part = std.math.clamp(@as(f64, @floatFromInt(from_start)) / @as(f64, @floatFromInt(len - 1)), 0, 1);
    const range = slider.limits();
    // The last cell is the largest number, also when no step reaches it.
    if (part == 1) return slider.set(range.high);
    var value = range.low * (1 - part) + range.high * part;
    if (slider.step > 0) {
        const snapped = range.low + @round((value - range.low) / slider.step) * slider.step;
        if (std.math.isFinite(snapped)) value = snapped;
    }

    return slider.set(value);
}

/// Does the part of `handle` for the mouse. Returns what the event did.
fn handleMouse(
    /// The slider.
    slider: *Slider,
    /// The event.
    mouse: input_parser.Mouse,
) control.Result {
    switch (mouse.action) {
        .press => {
            if (!control.isClick(slider.place, mouse)) return .ignored;
            slider.is_dragged = true;

            return slider.point(mouse.position);
        },
        .drag => return if (slider.is_dragged) slider.point(mouse.position) else .ignored,
        .release => {
            if (!slider.is_dragged) return .ignored;
            slider.is_dragged = false;

            return .used;
        },
        .scroll_up, .scroll_down => {
            if (!control.contains(slider.place, mouse)) return .ignored;
            const size = slider.stepSize();

            return slider.move(if (mouse.action == .scroll_up) size else -size);
        },
        .move => return .ignored,
    }
}
