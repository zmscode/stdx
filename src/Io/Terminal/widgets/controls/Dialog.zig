//! A question in a box over the screen, with buttons. While it is open, it takes
//! each key and click.
//!
//! ```zig
//! var dialog: ?stdx.Io.Terminal.Dialog = null;
//! // For each event:
//! if (dialog) |*open| switch (open.handle(event)) {
//!     .chosen => |button| if (button == 0) return quit(),
//!     .cancelled => dialog = null,
//!     .used, .ignored => {},
//! };
//! // At the end of each frame, over the rest:
//! if (dialog) |*open| try open.draw(screen.area(), .{ .message = "Quit?", .buttons = &.{ "Yes", "No" } });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const glyph_module = @import("../../screen/glyph.zig");
const draw_module = @import("../draw.zig");
const Region = @import("../../screen/Region.zig");
const Lines = @import("../../screen/wrap.zig").Lines;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var result: stdx.Io.Terminal.Dialog.Result = undefined;
// docs:context var open_dialog: ?stdx.Io.Terminal.Dialog = undefined;
// docs:context var quit: *const fn () anyerror!void = undefined;

/// The type of this file.
const Dialog = @This();
const Style = terminal_module.Style;

/// The most buttons.
pub const buttons_max = 8;

/// The index of the button that Enter chooses, from 0.
selected: usize = 0,
/// Where the last `draw` wrote each button.
places: [buttons_max]?Region.Rect = @splat(null),
/// The buttons of the last `draw`.
count: usize = 0,

/// The settings of `draw`.
///
/// ```zig
/// // A question with two buttons and a title.
/// try dialog.draw(screen.area(), .{ .title = "Save", .message = "Save the file?", .buttons = &.{ "Save", "Discard" } });
/// ```
pub const DrawOptions = struct {
    /// Goes in the top line of the box.
    title: []const u8 = "",
    /// The question. It wraps to more lines when it is long.
    message: []const u8,
    /// The text of each button, at most `buttons_max`.
    buttons: []const []const u8 = &.{"OK"},
    /// The most columns of the box. The box is not wider than the area.
    width: u16 = 48,
    /// The style of the border.
    style: Style = .{},
    /// The style of the title, the message and the space in the box.
    text_style: Style = .{},
    /// The style of the selected button.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// The style of the other buttons.
    button_style: Style = .{ .foreground = .{ .basic = .black }, .background = .{ .basic = .white } },
};

/// What an event did to the dialog.
///
/// ```zig
/// // Close the dialog when the user chose a button or pressed Escape.
/// switch (result) {
///     .chosen, .cancelled => open_dialog = null,
///     .used, .ignored => {},
/// }
/// ```
pub const Result = union(enum) {
    /// The event is not for a dialog, such as a new window size.
    ignored,
    /// The dialog took the event. It stays open.
    used,
    /// The user chose the button with this index.
    chosen: usize,
    /// The user pressed Escape.
    cancelled,
};

/// Writes the box in the middle of `area`. Call it after the rest of the frame.
/// It keeps the places of the buttons for the clicks that `handle` gets.
///
/// `options.buttons` has at most `buttons_max` items. More is an assertion
/// failure. When `area` has too few lines, the content of the box is cut at the
/// bottom, and the buttons can be out of sight. Enter still chooses the selected
/// button.
///
/// ```zig
/// try dialog.draw(screen.area(), .{ .message = "Delete the file?", .buttons = &.{ "Delete", "Keep" } });
/// ```
///
/// Errors: those of `draw.writeBox`.
pub fn draw(
    /// The dialog.
    dialog: *Dialog,
    /// Usually the whole screen.
    area: Region,
    /// The text and the styles.
    options: DrawOptions,
) draw_module.Error!void {
    std.debug.assert(options.buttons.len <= buttons_max);
    dialog.count = options.buttons.len;
    dialog.selected = @min(dialog.selected, dialog.count -| 1);
    const width = @min(options.width, area.columns);
    var lines: Lines = .{ .text = options.message, .width = width -| 4 };
    var rows: u16 = 0;
    while (lines.next()) |_| rows +|= 1;

    // The borders, an empty line above and below the message, and the buttons.
    const box = area.centred(.{ .rows = rows +| 5, .columns = width });
    box.fill(" ", options.text_style);
    try draw_module.writeBox(box, &.{}, .{
        .title = options.title,
        .width = box.columns,
        .height = box.rows,
        .style = options.style,
        .title_style = options.text_style,
    });
    const inside = box.inset(1).sub(.{ .column = 1 }, .{ .rows = box.rows, .columns = box.columns -| 4 });
    lines = .{ .text = options.message, .width = inside.columns };
    var row: u16 = 0;
    while (lines.next()) |line| : (row +|= 1) inside.row(row +| 1).print(line, options.text_style);
    dialog.drawButtons(inside.row(rows +| 2), options);
}

/// Writes the buttons at the right side of a line, and keeps their places. Buttons
/// that do not fit are cut.
fn drawButtons(
    /// The dialog. It gets the new `places`.
    dialog: *Dialog,
    /// The line of the box for the buttons.
    line: Region,
    /// The labels and the styles.
    options: DrawOptions,
) void {
    var total: usize = 0;
    for (options.buttons) |label| total += glyph_module.textWidth(label) + 3;
    var column: u16 = @intCast(line.columns -| (total -| 1));
    dialog.places = @splat(null);
    for (options.buttons, 0..) |label, index| {
        const width: u16 = @intCast(@min(glyph_module.textWidth(label) + 2, line.columns));
        const place = line.sub(.{ .column = column }, .{ .rows = 1, .columns = width });
        const style = if (index == dialog.selected) options.selected_style else options.button_style;
        place.fill(" ", style);
        _ = place.printAt(.{ .column = 1 }, label, style);
        if (place.columns > 0 and place.rows > 0) dialog.places[index] = place.rect();
        column +|= width +| 1;
    }
}

/// Moves between the buttons with Left, Right, Tab and Shift-Tab, chooses with
/// Enter or a click on a button, and cancels with Escape. All buttons of the
/// mouse click. It uses only the Shift modifier, for Shift-Tab.
///
/// It uses the places and the number of the buttons from the last `draw`. Before
/// the first `draw`, Enter chooses `selected` and a click chooses nothing.
///
/// ```zig
/// const result = dialog.handle(event);
/// ```
///
/// Returns what happened. Close the dialog on `.chosen` and `.cancelled`. It
/// returns `.used` for all other keys, mouse events and pasted text, and
/// `.ignored` for the other events.
pub fn handle(
    /// The dialog.
    dialog: *Dialog,
    /// The event.
    event: input_parser.Event,
) Result {
    return switch (event) {
        .key => |key| dialog.handleKey(key),
        .mouse => |mouse| dialog.handleMouse(mouse),
        .text => .used,
        .resize, .focus, .colour_scheme, .unknown, .wake => .ignored,
    };
}

/// Does the part of `handle` for a key. Returns what happened.
fn handleKey(
    /// The dialog.
    dialog: *Dialog,
    /// The key that the user pressed.
    key: input_parser.Key,
) Result {
    const count = @max(dialog.count, 1);
    switch (key.code) {
        .escape => return .cancelled,
        // There is nothing to choose before `draw`, or with no buttons.
        .enter => return if (dialog.count == 0) .used else .{ .chosen = dialog.selected },
        .left => dialog.selected = (dialog.selected + count - 1) % count,
        .right => dialog.selected = (dialog.selected + 1) % count,
        .tab => dialog.selected = (dialog.selected + if (key.mods.shift) count - 1 else 1) % count,
        // lint:allow switch_else: the dialog takes each other key, and does nothing.
        else => {},
    }

    return .used;
}

/// Does the part of `handle` for the mouse. Returns `.chosen` for a press on a
/// button, and `.used` for all other events.
fn handleMouse(
    /// The dialog.
    dialog: *Dialog,
    /// The mouse event.
    mouse: input_parser.Mouse,
) Result {
    if (mouse.action != .press) return .used;
    const point: Region.Point = .{ .x = mouse.position.column, .y = mouse.position.row };
    for (dialog.places[0..dialog.count], 0..) |place, index| {
        if (place != null and place.?.contains(point)) return .{ .chosen = index };
    }

    return .used;
}
