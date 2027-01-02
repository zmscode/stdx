//! What the form controls share: the result of an event, and the drawing of one
//! line.
//!
//! ```zig
//! if (slider.handle(event) == .changed) setVolume(slider.value);
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var slider: stdx.Io.Terminal.Slider = undefined;
// docs:context var toggle: stdx.Io.Terminal.Toggle = undefined;
// docs:context const line: stdx.Io.Terminal.Region = undefined;
// docs:context const place: ?stdx.Io.Terminal.Region.Rect = null;
// docs:context var setVolume: *const fn (f64) void = undefined;
// docs:context var save: *const fn (bool) void = undefined;

/// What an event did to a control.
///
/// ```zig
/// if (toggle.handle(event) == .changed) save(toggle.is_on);
/// ```
pub const Result = enum {
    /// The event is not for the control.
    ignored,
    /// The control took the event. Its value did not change.
    used,
    /// The value of the control changed.
    changed,
};

/// Writes one line of text from a column, safe and cut to the cells that remain.
///
/// Returns the column after the last character.
///
/// ```zig
/// // Draw a mark, then the label after it.
/// const column = put(line, 0, "[x] ", .{ .bold = true });
/// _ = put(line, column, "Wrap lines", .{});
/// ```
pub fn put(
    /// One line.
    line: Region,
    /// The first column.
    column: u16,
    /// Any bytes.
    text: []const u8,
    /// How it looks.
    style: Style,
) u16 {
    if (column >= line.columns) return column;
    var buffer: [safe.line_len_max]u8 = undefined;
    const short = safe.truncate(&buffer, text, line.columns - column, .{ .mark = "" });

    return line.printAt(.{ .column = column }, short, style);
}

/// Tells if a mouse event is a press of the main button in a rectangle of the
/// screen.
///
/// Returns `false` for `null`.
///
/// ```zig
/// var result: Result = .ignored;
/// if (isClick(place, mouse)) result = .changed;
/// ```
pub fn isClick(
    /// Where the control was drawn, or `null` before the first draw.
    place: ?Region.Rect,
    /// The event.
    mouse: input_parser.Mouse,
) bool {
    return mouse.action == .press and mouse.button == .left and contains(place, mouse);
}

/// Tells if the pointer is in a rectangle of the screen.
///
/// Returns `false` for `null`.
///
/// ```zig
/// // The wheel works only over the control.
/// const takes_wheel = mouse.action == .scroll_up and contains(place, mouse);
/// ```
pub fn contains(
    /// Where the control was drawn, or `null` before the first draw.
    place: ?Region.Rect,
    /// The event.
    mouse: input_parser.Mouse,
) bool {
    const rect = place orelse return false;

    return rect.contains(.{ .x = mouse.position.column, .y = mouse.position.row });
}

/// Tells if a key has no modifier.
///
/// Returns `true` with no Shift, Alt, Ctrl and Super.
///
/// ```zig
/// // Leave Ctrl+Enter to the program.
/// const takes_key = key.is(.enter) and isPlain(key);
/// ```
pub fn isPlain(
    /// The key.
    key: input_parser.Key,
) bool {
    return std.meta.eql(key.mods, .{});
}
