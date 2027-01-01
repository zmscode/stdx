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
pub fn isPlain(
    /// The key.
    key: input_parser.Key,
) bool {
    return std.meta.eql(key.mods, .{});
}
