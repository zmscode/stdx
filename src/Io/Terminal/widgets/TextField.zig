//! One line of text that the user edits. It uses a buffer of the program, and does
//! not allocate.
//!
//! ```zig
//! var buffer: [128]u8 = undefined;
//! var field: stdx.Io.Terminal.TextField = .init(&buffer);
//! // For each event:
//! if (event == .key) _ = field.handle(event.key);
//! if (event == .text) field.insert(event.text);
//! // In each frame:
//! field.draw(area, .{ .placeholder = "name" });
//! ```

const std = @import("std");
const glyph_module = @import("../screen/glyph.zig");
const input_parser = @import("../input/input_parser.zig");
const terminal_module = @import("../terminal.zig");
const Region = @import("../screen/Region.zig");

const TextField = @This();

/// Holds the text. A character that does not fit is not added.
buffer: []u8,
/// The number of bytes of the text.
len: usize = 0,
/// The byte before which the next character goes.
cursor: usize = 0,
/// The first byte that the view shows. `draw` moves it.
offset: usize = 0,

/// The settings of `draw`.
pub const DrawOptions = struct {
    /// The style of the text.
    style: terminal_module.Style = .{},
    /// Shows while the field is empty.
    placeholder: []const u8 = "",
    /// Shows the cursor of the terminal. Only one field of a frame can have it.
    focused: bool = true,
};

/// Makes an empty field.
///
/// ```zig
/// var field: stdx.Io.Terminal.TextField = .init(&buffer);
/// ```
///
/// Returns the field.
pub fn init(
    /// Holds the text. It must live as long as the field.
    buffer: []u8,
) TextField {
    return .{ .buffer = buffer };
}

/// Gives the text of the field.
///
/// ```zig
/// const name = field.text();
/// ```
///
/// Returns the text. It is valid until the next change.
pub fn text(
    /// The field.
    field: *const TextField,
) []const u8 {
    return field.buffer[0..field.len];
}

/// Removes all text.
///
/// ```zig
/// field.clear();
/// ```
pub fn clear(
    /// The field.
    field: *TextField,
) void {
    field.len = 0;
    field.cursor = 0;
    field.offset = 0;
}

/// Adds text at the cursor, such as pasted text. It leaves out control characters,
/// such as line ends, and bytes that are not UTF-8. It adds whole characters only,
/// as many as fit.
///
/// ```zig
/// field.insert("hello");
/// ```
pub fn insert(
    /// The field.
    field: *TextField,
    /// The text to add.
    added: []const u8,
) void {
    var index: usize = 0;
    // Each turn reads at least one byte.
    for (0..added.len) |_| {
        if (index >= added.len) return;
        // A byte that starts no character, or starts a cut off one, is left out
        // alone. `utf8Decode` must get a whole sequence.
        const size = std.unicode.utf8ByteSequenceLength(added[index]) catch {
            index += 1;
            continue;
        };
        const bytes = added[index..@min(index + size, added.len)];
        const decoded: ?u21 = if (bytes.len < size) null else std.unicode.utf8Decode(bytes) catch null;
        const code = decoded orelse {
            index += 1;
            continue;
        };
        index += size;
        if (code < 0x20 or (code >= 0x7f and code < 0xa0)) continue;
        if (field.len + bytes.len > field.buffer.len) return;
        const rest = field.buffer[field.cursor..field.len];
        @memmove(field.buffer[field.cursor + bytes.len ..][0..rest.len], rest);
        @memcpy(field.buffer[field.cursor..][0..bytes.len], bytes);
        field.len += bytes.len;
        field.cursor += bytes.len;
    }
}

/// Edits the text for a key: characters, Backspace, Delete, Left, Right, Home,
/// End, and Ctrl with A, E, U or K.
///
/// ```zig
/// if (!field.handle(key) and key.is(.enter)) submit(field.text());
/// ```
///
/// Returns `true` when the key is one of these. Enter, Tab and Escape are the
/// choice of the program.
pub fn handle(
    /// The field.
    field: *TextField,
    /// The key that the user pressed.
    key: input_parser.Key,
) bool {
    const mods = key.mods;
    if (key.code == .char) {
        if (mods.alt or mods.super) return false;
        if (mods.ctrl) return field.control(key.code.char);
        var bytes: [4]u8 = undefined;
        const size = std.unicode.utf8Encode(key.code.char, &bytes) catch return false;
        field.insert(bytes[0..size]);

        return true;
    }
    if (!std.meta.eql(mods, .{})) return false;
    switch (key.code) {
        .left => field.cursor = field.before(field.cursor),
        .right => field.cursor = field.after(field.cursor),
        .home => field.cursor = 0,
        .end => field.cursor = field.len,
        .backspace => field.remove(field.before(field.cursor), field.cursor),
        .delete => field.remove(field.cursor, field.after(field.cursor)),
        // lint:allow switch_else: each other key is not for a text field.
        else => return false,
    }

    return true;
}

/// Edits the text for a character with Ctrl.
fn control(field: *TextField, point: u21) bool {
    switch (point) {
        'a' => field.cursor = 0,
        'e' => field.cursor = field.len,
        'u' => field.remove(0, field.cursor),
        'k' => field.remove(field.cursor, field.len),
        // lint:allow switch_else: each other key is the choice of the program.
        else => return false,
    }

    return true;
}

/// Writes the part of the text that holds the cursor into the first line of `area`.
///
/// ```zig
/// field.draw(area.row(0), .{ .placeholder = "filter", .focused = true });
/// ```
pub fn draw(
    /// The field. Its view moves to show the cursor.
    field: *TextField,
    /// Where to write.
    area: Region,
    /// The style, the placeholder and the focus.
    options: DrawOptions,
) void {
    const line = area.row(0);
    if (line.columns == 0 or line.rows == 0) return;
    field.offset = @min(field.offset, field.cursor);
    var column = width(field.buffer[field.offset..field.cursor]);
    // The cursor needs one cell of its own.
    for (0..field.len) |_| {
        if (column < line.columns) break;
        const next = field.after(field.offset);
        column -= width(field.buffer[field.offset..next]);
        field.offset = next;
    }

    if (field.len == 0) {
        var dim = options.style;
        dim.dim = true;
        line.print(options.placeholder, dim);
    } else {
        line.print(field.buffer[field.offset..field.len], options.style);
    }
    if (options.focused) line.screen.cursor = .{
        .row = line.position.row,
        .column = line.position.column + @as(u16, @intCast(column)),
    };
}

/// Removes the bytes from `start` to `end`.
fn remove(field: *TextField, start: usize, end: usize) void {
    const rest = field.buffer[end..field.len];
    @memmove(field.buffer[start..][0..rest.len], rest);
    field.len -= end - start;
    field.cursor = start;
}

/// Gives the start of the character before `index`, with its combining marks.
fn before(field: *const TextField, index: usize) usize {
    var start: usize = 0;
    // Each turn moves at least one byte.
    for (0..index) |_| {
        const next = field.after(start);
        if (next >= index) break;
        start = next;
    }

    return start;
}

/// Gives the end of the character at `index`, with its combining marks.
fn after(field: *const TextField, index: usize) usize {
    if (index >= field.len) return field.len;
    const rest = field.text();
    var end = index + glyph_module.next(rest[index..]).len;
    for (0..rest.len) |_| {
        if (end >= rest.len) break;
        const mark = glyph_module.next(rest[end..]);
        if (mark.width != 0) break;
        end += mark.len;
    }

    return end;
}

fn width(bytes: []const u8) usize {
    return glyph_module.textWidth(bytes);
}
