//! A button that the user presses with Enter, Space or a click.
//!
//! ```zig
//! var save: stdx.Io.Terminal.Button = .{};
//! // For each event:
//! if (save.handle(event) == .pressed) try saveFile();
//! // In each frame:
//! save.draw(area, "Save", .{ .focused = true });
//! ```

const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control = @import("control.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var save: stdx.Io.Terminal.Button = undefined;
// docs:context var saveFile: *const fn () anyerror!void = undefined;
// docs:context var submit: *const fn () void = undefined;

/// The type of this file.
const Button = @This();

/// Where the last `draw` wrote the button, in cells of the screen.
place: ?Region.Rect = null,

/// What an event did to a button.
///
/// ```zig
/// if (button.handle(event) == .pressed) submit();
/// ```
pub const Result = enum {
    /// The event is not for the button.
    ignored,
    /// The button took the event.
    used,
    /// The user pressed the button.
    pressed,
};

/// The characters at the two sides of the label. Each set shows with no colour.
///
/// ```zig
/// save.draw(area, "Save", .{ .marks = .ascii });
/// ```
pub const Marks = struct {
    /// Before the label.
    left: []const u8 = "[ ",
    /// After the label.
    right: []const u8 = " ]",
    /// Before the label with the focus.
    focused_left: []const u8 = "▶ ",
    /// After the label with the focus.
    focused_right: []const u8 = " ◀",
    /// Before the label of a disabled button.
    disabled_left: []const u8 = "· ",
    /// After the label of a disabled button.
    disabled_right: []const u8 = " ·",

    /// ASCII only.
    pub const ascii: Marks = .{ .focused_left = "> ", .focused_right = " <", .disabled_left = "- ", .disabled_right = " -" };
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Button.Options = .{ .focused = true };
/// ```
pub const Options = struct {
    /// `true` when the button has the focus.
    focused: bool = false,
    /// `true` when the button does nothing. Do not send it events then.
    disabled: bool = false,
    /// How the button looks.
    style: Style = .{},
    /// How the button looks with the focus.
    focused_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// How a disabled button looks.
    disabled_style: Style = .{ .dim = true },
    /// The characters at the two sides.
    marks: Marks = .{},
};

/// Gives the cells of a button with a label.
///
/// ```zig
/// const width = stdx.Io.Terminal.Button.width("Save", .{});
/// ```
///
/// Returns the number of cells, at most 65535.
pub fn width(
    /// The label.
    label: []const u8,
    /// The marks.
    marks: Marks,
) u16 {
    const cells = safe.safeWidth(marks.left) +| safe.safeWidth(label) +| safe.safeWidth(marks.right);

    return @intCast(@min(cells, 65535));
}

/// Writes the button on the first line of `area`, from its left. A label that does
/// not fit is cut.
///
/// ```zig
/// save.draw(area, "Save", .{});
/// ```
pub fn draw(
    /// The button. It keeps its place for the mouse.
    button: *Button,
    /// Where it goes.
    area: Region,
    /// The text, on one line.
    label: []const u8,
    /// How it looks.
    options: Options,
) void {
    const marks = options.marks;
    const line = area.sub(.{}, .{ .rows = 1, .columns = width(label, marks) });
    button.place = line.rect();
    var style = if (options.focused) options.focused_style else options.style;
    if (options.disabled) style = options.disabled_style;
    var left = if (options.focused) marks.focused_left else marks.left;
    var right = if (options.focused) marks.focused_right else marks.right;
    if (options.disabled) {
        left = marks.disabled_left;
        right = marks.disabled_right;
    }
    var column = control.put(line, 0, left, style);
    // The right mark keeps its cells when the label is too long.
    const right_width: u16 = @intCast(@min(safe.safeWidth(right), line.columns));
    const room = line.sub(.{}, .{ .rows = 1, .columns = line.columns - right_width });
    column = control.put(room, column, label, style);
    _ = control.put(line, column, right, style);
}

/// Presses with Enter, Space or a click of the main button on the button. Send keys
/// only when the button has the focus.
///
/// ```zig
/// if (save.handle(event) == .pressed) try saveFile();
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The button.
    button: *const Button,
    /// The event.
    event: input_parser.Event,
) Result {
    switch (event) {
        .key => |key| {
            const presses = key.is(.enter) or key.is(.char(' '));

            return if (presses) .pressed else .ignored;
        },
        .mouse => |mouse| return if (control.isClick(button.place, mouse)) .pressed else .ignored,
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => return .ignored,
    }
}
