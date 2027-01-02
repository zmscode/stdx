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
const glyph_module = @import("../../screen/glyph.zig");
const input_parser = @import("../../input/input_parser.zig");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context var field: stdx.Io.Terminal.TextField = undefined;
// docs:context var buffer: [128]u8 = undefined;
// docs:context const commands = [_][]const u8{ "trace", "test" };
// docs:context var submit: *const fn ([]const u8) void = undefined;

/// The type of this file.
const TextField = @This();

/// Holds the text, as UTF-8. The program owns it.
buffer: []u8,
/// The number of bytes of the text.
len: usize = 0,
/// The index of the byte before which the next character goes, from 0 to `len`.
cursor: usize = 0,
/// The index of the first byte that the view shows. `draw` moves it.
offset: usize = 0,

/// The settings of `draw`.
///
/// ```zig
/// // A field that does not have the focus.
/// field.draw(area.row(0), .{ .placeholder = "filter", .focused = false });
/// ```
pub const DrawOptions = struct {
    /// The style of the text.
    style: terminal_module.Style = .{},
    /// Shows, dim, while the field is empty.
    placeholder: []const u8 = "",
    /// Shows the cursor of the terminal in the field. A screen has one cursor, so
    /// the last `draw` with `true` gets it.
    focused: bool = true,
    /// Shows in place of each character, for a password, such as `•` or `*`. It
    /// must be one cell wide. Do not copy a masked text to the clipboard.
    mask: ?[]const u8 = null,
    /// Texts that the field can complete. The rest of the first one that starts
    /// with the text shows dim, while the cursor is at the end. See
    /// `acceptSuggestion`.
    suggestions: []const []const u8 = &.{},
    /// A message below the field, on the second row of the region, such as the
    /// result of a function of `stdx.Io.Terminal.checks`.
    message: ?[]const u8 = null,
    /// How the message looks.
    message_style: terminal_module.Style = .{ .foreground = .{ .basic = .red } },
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
/// Returns the text, which is part of `buffer`. It is valid until the next change.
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

/// Removes all text, and writes zeros over the whole buffer. Use it after a
/// password.
///
/// ```zig
/// defer field.wipe();
/// ```
pub fn wipe(
    /// The field.
    field: *TextField,
) void {
    std.crypto.secureZero(u8, field.buffer);
    field.clear();
}

/// Gives the part of a suggestion after the text: that of the first one that
/// starts with the text, in the same letter case.
///
/// ```zig
/// const rest = field.suggestion(&.{ "trace", "test" }); // "ace" after "tr"
/// ```
///
/// Returns the rest, or `null` with no text or no match, and when the cursor is
/// not at the end.
pub fn suggestion(
    /// The field.
    field: *const TextField,
    /// The texts.
    suggestions: []const []const u8,
) ?[]const u8 {
    if (field.len == 0 or field.cursor != field.len) return null;
    for (suggestions) |candidate| {
        if (candidate.len > field.len and std.mem.startsWith(u8, candidate, field.text())) {
            return candidate[field.len..];
        }
    }

    return null;
}

/// Adds the rest of the suggestion that shows. Call it for the Tab key.
///
/// ```zig
/// if (key.is(.tab)) _ = field.acceptSuggestion(&commands);
/// ```
///
/// Returns `false` when there is no suggestion.
pub fn acceptSuggestion(
    /// The field.
    field: *TextField,
    /// The texts of `draw`.
    suggestions: []const []const u8,
) bool {
    const rest = field.suggestion(suggestions) orelse return false;
    field.insert(rest);

    return true;
}

/// Adds text at the cursor, such as pasted text. It leaves out control characters,
/// such as tabs and line ends, and bytes that are not UTF-8. It adds whole code
/// points only, and stops at the first one that does not fit in `buffer`.
///
/// ```zig
/// field.insert("hello");
/// ```
pub fn insert(
    /// The field.
    field: *TextField,
    /// The text to add, as UTF-8. It must not be part of `buffer`.
    added: []const u8,
) void {
    // The new bytes go after the text first, and then move to the cursor. Thus
    // nothing moves while `added` is read, which can be a part of this text.
    const old_len = field.len;
    var index: usize = 0;
    // Each turn reads at least one byte.
    for (0..added.len) |_| {
        if (index >= added.len) break;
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
        if (field.len + bytes.len > field.buffer.len) break;
        @memmove(field.buffer[field.len..][0..bytes.len], bytes);
        field.len += bytes.len;
    }
    std.mem.rotate(u8, field.buffer[field.cursor..field.len], old_len - field.cursor);
    field.cursor += field.len - old_len;
}

/// Edits the text for a key: characters, Backspace, Delete, Left, Right, Home,
/// End, and Ctrl with A, E, U or K. Ctrl-A and Ctrl-E move to the start and the
/// end. Ctrl-U and Ctrl-K remove the text before and after the cursor. A move or
/// a removal takes a character with its combining marks.
///
/// ```zig
/// if (!field.handle(key) and key.is(.enter)) submit(field.text());
/// ```
///
/// Returns `true` when the key is one of these, also when the text does not
/// change, such as for a full buffer. Enter, Tab and Escape are the choice of the
/// program. It returns `false` for a character with Alt or Super, for Ctrl with
/// another character, and for another key with a modifier.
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

/// Edits the text for a character with Ctrl. Returns `true` when the character
/// is `a`, `e`, `u` or `k`.
fn control(
    /// The field.
    field: *TextField,
    /// The character of the key.
    point: u21,
) bool {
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
/// It does not clear the cells after the text. When `area` is empty, it writes
/// nothing.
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
    if (options.message) |message| {
        if (area.rows > 1) area.row(1).print(message, options.message_style);
    }
    const line = area.row(0);
    if (line.columns == 0 or line.rows == 0) return;
    field.offset = @min(field.offset, field.cursor);
    const is_masked = options.mask != null;
    var column = field.cells(field.offset, field.cursor, is_masked);
    // The cursor needs one cell of its own.
    for (0..field.len) |_| {
        if (column < line.columns) break;
        const next = field.after(field.offset);
        // A character can join across the cursor. Then the view starts at the cursor.
        if (next > field.cursor) {
            field.offset = field.cursor;
            column = 0;
            break;
        }
        column -= field.cells(field.offset, next, is_masked);
        field.offset = next;
    }

    if (field.len == 0) {
        var dim = options.style;
        dim.dim = true;
        line.print(options.placeholder, dim);
    } else if (options.mask) |mask| {
        var index = field.offset;
        for (0..line.columns) |at| {
            if (index >= field.len) break;
            _ = line.printAt(.{ .column = @intCast(at) }, mask, options.style);
            index = field.after(index);
        }
    } else {
        line.print(field.buffer[field.offset..field.len], options.style);
        if (field.suggestion(options.suggestions)) |rest| {
            var dim = options.style;
            dim.dim = true;
            const at = field.cells(field.offset, field.len, false);
            if (at < line.columns) _ = line.printAt(.{ .column = @intCast(at) }, rest, dim);
        }
    }
    if (options.focused) line.screen.cursor = .{
        .row = line.position.row,
        .column = line.position.column + @as(u16, @intCast(column)),
    };
}

/// Gives the cells of the text from `start` to `end`, as it shows.
fn cells(
    /// The field.
    field: *const TextField,
    /// The index of the first byte of a character.
    start: usize,
    /// The index of the byte after the last character.
    end: usize,
    /// `true` when each character shows as one cell.
    is_masked: bool,
) usize {
    if (!is_masked) return width(field.buffer[start..end]);
    var index = start;
    var count: usize = 0;
    // Each turn moves at least one byte.
    for (start..end) |_| {
        if (index >= end) break;
        index = field.after(index);
        count += 1;
    }

    return count;
}

/// Removes the bytes from `start` to the byte before `end`, and puts the cursor
/// at `start`.
fn remove(
    /// The field.
    field: *TextField,
    /// The index of the first byte to remove.
    start: usize,
    /// The index of the byte after the last one to remove, at most `len`.
    end: usize,
) void {
    const rest = field.buffer[end..field.len];
    @memmove(field.buffer[start..][0..rest.len], rest);
    field.len -= end - start;
    field.cursor = start;
}

/// Gives the start of the character before `index`, with its combining marks.
/// Returns 0 when `index` is 0.
fn before(
    /// The field.
    field: *const TextField,
    /// The index of a byte, at most `len`.
    index: usize,
) usize {
    var start: usize = 0;
    // Each turn moves at least one byte.
    for (0..index) |_| {
        const next = field.after(start);
        if (next >= index) break;
        start = next;
    }

    return start;
}

/// Gives the end of the character at `index`, with its combining marks. Returns
/// `len` when `index` is at the end.
fn after(
    /// The field.
    field: *const TextField,
    /// The index of the first byte of a character.
    index: usize,
) usize {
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

/// Gives the number of cells of a text.
fn width(
    /// UTF-8 text.
    bytes: []const u8,
) usize {
    return glyph_module.textWidth(bytes);
}
