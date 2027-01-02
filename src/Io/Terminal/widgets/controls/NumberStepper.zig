//! A whole number that the user raises and lowers.
//!
//! ```zig
//! var retries: stdx.Io.Terminal.NumberStepper = .{ .value = 3, .min = 0, .max = 10 };
//! // For each event:
//! _ = retries.handle(event);
//! // In each frame:
//! retries.draw(area, .{ .focused = true });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control = @import("control.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var retries: stdx.Io.Terminal.NumberStepper = undefined;
// docs:context var apply: *const fn (i64) void = undefined;

/// The type of this file.
const NumberStepper = @This();

/// The number.
value: i64 = 0,
/// The smallest number.
min: i64 = 0,
/// The largest number. When it is below `min`, the value is always `min`.
max: i64 = 100,
/// How much one key or click changes the number. Page Up and Page Down change it
/// ten times as much.
step: u32 = 1,
/// Where the last `draw` wrote the button that lowers.
down_place: ?Region.Rect = null,
/// Where the last `draw` wrote the button that raises.
up_place: ?Region.Rect = null,
/// Where the last `draw` wrote the whole control.
place: ?Region.Rect = null,

/// The characters of the two buttons.
///
/// ```zig
/// retries.draw(area, .{ .marks = .{ .down = "<", .up = ">" } });
/// ```
pub const Marks = struct {
    /// The button that lowers.
    down: []const u8 = "[−]",
    /// The button that raises.
    up: []const u8 = "[+]",

    /// ASCII only.
    pub const ascii: Marks = .{ .down = "[-]" };
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.NumberStepper.Options = .{ .focused = true };
/// ```
pub const Options = struct {
    /// `true` when the control has the focus.
    focused: bool = false,
    /// How the number looks.
    style: Style = .{},
    /// How the number looks with the focus.
    focused_style: Style = .{ .bold = true, .underline = true },
    /// How a button looks.
    button_style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// How a button looks when the number is at its limit.
    off_style: Style = .{ .dim = true },
    /// The characters.
    marks: Marks = .{},
    /// Keeps room for the widest number, so that `[+]` does not move. Without it,
    /// the number is in the middle of the two buttons for each value.
    keep_width: bool = false,
};

/// Gives the value inside the limits.
///
/// Returns the number.
///
/// ```zig
/// // `value` can be out of the limits when the program sets it.
/// const count = retries.clamped();
/// ```
pub fn clamped(
    /// The control.
    stepper: NumberStepper,
) i64 {
    return @max(stepper.min, @min(stepper.value, stepper.max));
}

/// Writes the buttons and the number on the first line of `area`. The number has
/// the width of the widest limit, so that the buttons do not move.
///
/// ```zig
/// retries.draw(area, .{});
/// ```
pub fn draw(
    /// The control. It keeps its places for the mouse.
    stepper: *NumberStepper,
    /// Where it goes.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    const line = area.row(0);
    var low: [24]u8 = undefined;
    var high: [24]u8 = undefined;
    var now: [24]u8 = undefined;
    // An `i64` has at most 20 bytes.
    const low_len = (std.fmt.bufPrint(&low, "{d}", .{stepper.min}) catch unreachable).len;
    const high_len = (std.fmt.bufPrint(&high, "{d}", .{stepper.max}) catch unreachable).len;
    const text = std.fmt.bufPrint(&now, "{d}", .{stepper.clamped()}) catch unreachable;
    const widest = @max(low_len, high_len, text.len);
    const number_width: u16 = @intCast(if (options.keep_width) widest else text.len);

    const at_low = stepper.clamped() <= stepper.min;
    const at_high = stepper.clamped() >= stepper.max;
    const marks = options.marks;
    var column = control.put(line, 0, marks.down, if (at_low) options.off_style else options.button_style);
    stepper.down_place = line.sub(.{}, .{ .rows = 1, .columns = column }).rect();
    column +|= 1 + number_width - @as(u16, @intCast(text.len));
    column = control.put(line, column, text, if (options.focused) options.focused_style else options.style);
    column +|= 1;
    const up_style = if (at_high) options.off_style else options.button_style;
    const end = control.put(line, column, marks.up, up_style);
    const up_width: u16 = @intCast(@min(safe.safeWidth(marks.up), line.columns));
    stepper.up_place = line.sub(.{ .column = column }, .{ .rows = 1, .columns = up_width }).rect();
    stepper.place = line.sub(.{}, .{ .rows = 1, .columns = end }).rect();
}

/// Changes the number with Left, Right, `-`, `+`, Page Up, Page Down, Home and
/// End, with a click on a button, and with the wheel. Up and Down are free for a
/// form. Send keys only when the control has the focus.
///
/// ```zig
/// if (retries.handle(event) == .changed) apply(retries.value);
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The control.
    stepper: *NumberStepper,
    /// The event.
    event: input_parser.Event,
) control.Result {
    const one: i64 = stepper.step;
    switch (event) {
        .key => |key| return stepper.handleKey(key),
        .mouse => |mouse| {
            if (control.isClick(stepper.down_place, mouse)) return stepper.set(stepper.clamped() -| one);
            if (control.isClick(stepper.up_place, mouse)) return stepper.set(stepper.clamped() +| one);
            if (!control.contains(stepper.place, mouse)) return .ignored;
            if (mouse.action == .scroll_up) return stepper.set(stepper.clamped() +| one);
            if (mouse.action == .scroll_down) return stepper.set(stepper.clamped() -| one);

            return .ignored;
        },
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => return .ignored,
    }
}

/// Does the part of `handle` for a key. Returns what the key did.
fn handleKey(
    /// The control.
    stepper: *NumberStepper,
    /// The key.
    key: input_parser.Key,
) control.Result {
    // `+` needs Shift on many keyboards.
    if (key.mods.ctrl or key.mods.alt or key.mods.super) return .ignored;
    const one: i64 = stepper.step;
    const value = stepper.clamped();
    const next = switch (key.code) {
        .left => value -| one,
        .right => value +| one,
        .page_down => value -| one *| 10,
        .page_up => value +| one *| 10,
        .home => stepper.min,
        .end => stepper.max,
        .char => |point| switch (point) {
            '-' => value -| one,
            '+', '=' => value +| one,
            // lint:allow switch_else: each other character is not for a number.
            else => return .ignored,
        },
        // lint:allow switch_else: each other key is not for a number.
        else => return .ignored,
    };

    return stepper.set(next);
}

/// Sets the number inside the limits. Returns `.changed` when it changed.
fn set(
    /// The control.
    stepper: *NumberStepper,
    /// The wanted number.
    value: i64,
) control.Result {
    const next = @max(stepper.min, @min(value, stepper.max));
    if (next == stepper.value) return .used;
    stepper.value = next;

    return .changed;
}
