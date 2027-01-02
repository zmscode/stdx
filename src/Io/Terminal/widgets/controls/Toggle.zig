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

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var wrap: stdx.Io.Terminal.Toggle = undefined;
// docs:context var redraw: *const fn () void = undefined;

/// The type of this file.
const Toggle = @This();

/// `true` when the switch is on.
is_on: bool = false,
/// Where the last `draw` wrote the switch, in cells of the screen.
place: ?Region.Rect = null,

/// The characters of the switch: a track with a knob. The two states differ with
/// no colour, because the knob moves.
///
/// ```zig
/// wrap.draw(area, .{ .marks = .ascii });
/// ```
pub const Marks = struct {
    /// The track when the switch is on, with the knob at the right.
    on: []const u8 = "   ██",
    /// The track when the switch is off, with the knob at the left.
    off: []const u8 = "██   ",
    /// Before the track. An end has the colour of what it touches: the knob or the
    /// track.
    left: []const u8 = "",
    /// After the track.
    right: []const u8 = "",

    /// Round ends. It needs a font with the Powerline characters, such as a Nerd
    /// Font.
    pub const pill: Marks = .{ .on = "  █", .off = "█  ", .left = "\u{e0b6}", .right = "\u{e0b4}" };
    /// ASCII only.
    pub const ascii: Marks = .{ .on = "  ##", .off = "##  ", .left = "[", .right = "]" };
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
    /// How the switch looks when it is on. The foreground is the knob, and the
    /// background is the track.
    on_style: Style = .{ .foreground = .{ .basic = .bright_white }, .background = .{ .basic = .green } },
    /// How the switch looks when it is off.
    off_style: Style = .{ .foreground = .{ .basic = .white }, .background = .{ .basic = .bright_black } },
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
    const ends = safe.safeWidth(options.marks.left) +| safe.safeWidth(options.marks.right);
    const cells = ends +| safe.safeWidth(mark) +| 1 +| safe.safeWidth(label);
    const line = area.sub(.{}, .{ .rows = 1, .columns = @intCast(@min(cells, 65535)) });
    toggle.place = line.rect();
    const style = if (toggle.is_on) options.on_style else options.off_style;
    var column = control.put(line, 0, options.marks.left, endStyle(style, mark, 0));
    column = control.put(line, column, mark, style);
    column = control.put(line, column, options.marks.right, endStyle(style, mark, mark.len -| 1));
    _ = control.put(line, column +| 1, label, if (options.focused) options.focused_style else .{});
}

/// Gives the look of an end of the track: the colour of the knob when the knob
/// is at that end, and else the colour of the track.
fn endStyle(
    /// The look of the switch.
    style: Style,
    /// The track with its knob.
    mark: []const u8,
    /// The first or the last byte at that end.
    at: usize,
) Style {
    const is_track = at >= mark.len or mark[at] == ' ';

    return .{ .foreground = if (is_track) style.background else style.foreground };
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
