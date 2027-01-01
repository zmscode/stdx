//! An on and off switch.
//!
//! ```zig
//! var wrap: stdx.Io.Terminal.Toggle = .{ .is_on = true };
//! // For each event:
//! _ = wrap.handle(event);
//! // In each frame:
//! wrap.draw(area, .{ .focused = true });
//! ```

const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control = @import("control.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;

/// The type of this file.
const Toggle = @This();

/// `true` when the switch is on.
is_on: bool = false,
/// Where the last `draw` wrote the switch, in cells of the screen.
place: ?Region.Rect = null,

/// The characters of the switch. The two states differ with no colour.
///
/// ```zig
/// wrap.draw(area, .{ .marks = .ascii });
/// ```
pub const Marks = struct {
    /// The switch when it is on.
    on: []const u8 = "──●",
    /// The switch when it is off.
    off: []const u8 = "○──",

    /// ASCII only.
    pub const ascii: Marks = .{ .on = "--O", .off = "o--" };
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Toggle.Options = .{ .on_label = "yes", .off_label = "no" };
/// ```
pub const Options = struct {
    /// `true` when the switch has the focus.
    focused: bool = false,
    /// After the switch when it is on.
    on_label: []const u8 = "on",
    /// After the switch when it is off.
    off_label: []const u8 = "off",
    /// How the switch looks when it is on.
    on_style: Style = .{ .foreground = .{ .basic = .green } },
    /// How the switch looks when it is off.
    off_style: Style = .{ .dim = true },
    /// Added to the label with the focus: the label is bold.
    focused_style: Style = .{ .bold = true },
    /// The characters.
    marks: Marks = .{},
};

/// Writes the switch and its label on the first line of `area`.
///
/// ```zig
/// wrap.draw(area, .{});
/// ```
pub fn draw(
    /// The switch. It keeps its place for the mouse.
    toggle: *Toggle,
    /// Where it goes.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    const mark = if (toggle.is_on) options.marks.on else options.marks.off;
    const label = if (toggle.is_on) options.on_label else options.off_label;
    const cells = safe.safeWidth(mark) +| 1 +| safe.safeWidth(label);
    const line = area.sub(.{}, .{ .rows = 1, .columns = @intCast(@min(cells, 65535)) });
    toggle.place = line.rect();
    const style = if (toggle.is_on) options.on_style else options.off_style;
    const column = control.put(line, 0, mark, style);
    _ = control.put(line, column +| 1, label, if (options.focused) options.focused_style else .{});
}

/// Changes with Space or a click. Right puts the switch on, and Left puts it off.
/// Send keys only when the switch has the focus.
///
/// ```zig
/// if (wrap.handle(event) == .changed) redraw();
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The switch.
    toggle: *Toggle,
    /// The event.
    event: input_parser.Event,
) control.Result {
    switch (event) {
        .key => |key| {
            if (!control.isPlain(key)) return .ignored;
            if (key.is(.char(' '))) return toggle.set(!toggle.is_on);
            if (key.is(.left)) return toggle.set(false);
            if (key.is(.right)) return toggle.set(true);

            return .ignored;
        },
        .mouse => |mouse| {
            if (!control.isClick(toggle.place, mouse)) return .ignored;

            return toggle.set(!toggle.is_on);
        },
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => return .ignored,
    }
}

/// Puts the switch on or off. Returns `.changed` when the state changed.
fn set(
    /// The switch.
    toggle: *Toggle,
    /// The new state.
    is_on: bool,
) control.Result {
    if (toggle.is_on == is_on) return .used;
    toggle.is_on = is_on;

    return .changed;
}
