//! A code of a fixed length, such as a one-time password, with one box for each
//! character. The program owns the buffer.
//!
//! ```zig
//! var digits: [6]u8 = undefined;
//! var code: stdx.Io.Terminal.CodeField = .{ .buffer = &digits };
//! // For each event:
//! if (event == .key) _ = code.handle(event.key);
//! if (event == .text) code.insert(event.text);
//! if (code.isComplete()) check(code.text());
//! // In each frame:
//! code.draw(area, .{ .group = 3 });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context var buffer: [6]u8 = undefined;
// docs:context var code: stdx.Io.Terminal.CodeField = undefined;
// docs:context var check: *const fn ([]const u8) void = undefined;

/// The type of this file.
const CodeField = @This();

/// Holds the code. Its length is the number of boxes.
buffer: []u8,
/// The number of characters that are typed.
len: usize = 0,
/// Which characters the field takes.
kind: Kind = .digits,

/// Which characters a code has.
///
/// ```zig
/// var code: stdx.Io.Terminal.CodeField = .{ .buffer = &buffer, .kind = .letters_and_digits };
/// ```
pub const Kind = enum {
    /// `0` to `9`.
    digits,
    /// ASCII letters and digits. A letter shows as a capital.
    letters_and_digits,
};

/// How `draw` looks.
///
/// ```zig
/// code.draw(area, .{ .mask = "•", .focused = true });
/// ```
pub const DrawOptions = struct {
    /// Shows in place of each typed character. It must be one cell wide.
    mask: ?[]const u8 = null,
    /// The boxes between two spaces, such as 3 for `123 456`. 0 for none.
    group: u16 = 0,
    /// How the typed characters look.
    style: Style = .{ .bold = true },
    /// How the boxes look.
    box_style: Style = .{ .dim = true },
    /// How the box of the next character looks.
    next_style: Style = .{},
    /// Shows the cursor of the terminal in the next box.
    focused: bool = true,
};

/// Gives the typed characters.
///
/// Returns them, as part of `buffer`.
///
/// ```zig
/// if (code.isComplete()) check(code.text());
/// ```
pub fn text(
    /// The field.
    field: *const CodeField,
) []const u8 {
    return field.buffer[0..field.len];
}

/// Tells if each box has a character.
///
/// Returns `false` for a field with no boxes.
///
/// ```zig
/// // Send the code only when each box has a character.
/// if (code.isComplete()) check(code.text());
/// ```
pub fn isComplete(
    /// The field.
    field: *const CodeField,
) bool {
    return field.len > 0 and field.len == field.buffer.len;
}

/// Removes all characters, and writes zeros over the buffer.
///
/// ```zig
/// code.wipe();
/// ```
pub fn wipe(
    /// The field.
    field: *CodeField,
) void {
    std.crypto.secureZero(u8, field.buffer);
    field.len = 0;
}

/// Adds the characters of a text, such as a paste. It leaves out each character
/// that the field does not take, such as a space or a `-`, and those after the
/// last box.
///
/// ```zig
/// code.insert("123-456");
/// ```
pub fn insert(
    /// The field.
    field: *CodeField,
    /// Any bytes.
    added: []const u8,
) void {
    for (added) |byte| field.add(byte);
}

/// Adds one character, when the field takes it and has a box for it.
fn add(
    /// The field.
    field: *CodeField,
    /// The character.
    byte: u8,
) void {
    const takes = switch (field.kind) {
        .digits => std.ascii.isDigit(byte),
        .letters_and_digits => std.ascii.isAlphanumeric(byte),
    };
    if (!takes or field.len >= field.buffer.len) return;
    field.buffer[field.len] = std.ascii.toUpper(byte);
    field.len += 1;
}

/// Types a character, or removes the last one with Backspace. Ctrl-U removes all.
///
/// ```zig
/// if (!code.handle(key) and key.is(.escape)) return;
/// ```
///
/// Returns `true` when the key is one of these.
pub fn handle(
    /// The field.
    field: *CodeField,
    /// The key that the user pressed.
    key: input_parser.Key,
) bool {
    if (key.is(.backspace)) {
        field.len -|= 1;
        return true;
    }
    if (key.is(.ctrl('u'))) {
        field.len = 0;
        return true;
    }
    if (key.code != .char or key.mods.ctrl or key.mods.alt or key.mods.super) return false;
    if (std.math.cast(u8, key.code.char)) |byte| field.add(byte);

    return true;
}

/// The cells of one box, with its sides.
const box_width = 5;
/// The cells of one box of the small form: `[1]`.
const small_width = 3;

/// Writes the boxes. With three rows and room for all boxes it draws them as
/// boxes, and else as `[1][2][ ]`. Boxes that do not fit are lost.
///
/// ```zig
/// code.draw(area, .{});
/// ```
pub fn draw(
    /// The field.
    field: *const CodeField,
    /// Where to write.
    area: Region,
    /// The mask, the groups and the styles.
    options: DrawOptions,
) void {
    const count = field.buffer.len;
    const gaps = if (options.group > 0) (count -| 1) / options.group else 0;
    const is_large = area.rows >= 3 and count * box_width + gaps <= area.columns;
    const step: usize = if (is_large) box_width else small_width;

    var column: usize = 0;
    for (0..count) |index| {
        if (options.group > 0 and index > 0 and index % options.group == 0) column += 1;
        if (column + step > area.columns) return;
        const is_next = index == @min(field.len, count - 1);
        const style = if (is_next and options.focused) options.next_style else options.box_style;
        var shown: []const u8 = " ";
        if (index < field.len) shown = options.mask orelse field.buffer[index..][0..1];
        const at: u16 = @intCast(column);
        const row: u16 = if (is_large) 1 else 0;
        const middle = at + @as(u16, if (is_large) 2 else 1);
        if (is_large) {
            _ = area.printAt(.{ .column = at }, "╭───╮", style);
            _ = area.printAt(.{ .row = 1, .column = at }, "│   │", style);
            _ = area.printAt(.{ .row = 2, .column = at }, "╰───╯", style);
        } else {
            _ = area.printAt(.{ .column = at }, "[ ]", style);
        }
        _ = area.printAt(.{ .row = row, .column = middle }, shown, options.style);
        if (is_next and options.focused) area.screen.cursor = .{
            .row = area.position.row + row,
            .column = area.position.column + middle,
        };
        column += step;
    }
}
