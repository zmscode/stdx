//! Facts about a whole text: its byte order mark, its UTF-8 and its lines.

const std = @import("std");

// docs:context const text: []const u8 = "";
// docs:context const entry_start: usize = 0;
// docs:context const next_start: usize = 0;
// docs:context var cursor: stdx.syntax.Cursor = .{ .text = "" };

/// The mark that some programs put at the start of a UTF-8 file.
pub const byte_order_mark = "\xEF\xBB\xBF";

/// Finds the first byte that is not a part of a UTF-8 character.
///
/// ```zig
/// if (stdx.syntax.findInvalidUtf8(text)) |at| std.log.err("bad byte at {d}", .{at});
/// ```
///
/// Returns its index, or `null` when the whole text is UTF-8.
pub fn findInvalidUtf8(
    /// The text.
    text: []const u8,
) ?usize {
    // The check of a correct text is the usual one, and is fast.
    if (std.unicode.utf8ValidateSlice(text)) return null;

    var index: usize = 0;
    // Each turn moves past one character.
    while (index < text.len) {
        const length = std.unicode.utf8ByteSequenceLength(text[index]) catch break;
        if (length > text.len - index) break;
        if (!std.unicode.utf8ValidateSlice(text[index..][0..length])) break;
        index += length;
    }
    return index;
}

/// Tells the line of each place of a text, for places that only move forward. It
/// reads each byte one time, where `Place.of` starts again for each place.
///
/// ```zig
/// var lines: stdx.syntax.Lines = .{ .text = text };
/// const first = lines.at(entry_start);
/// const second = lines.at(next_start);
/// ```
pub const Lines = struct {
    /// The text.
    text: []const u8,
    /// The place that is counted to.
    index: usize = 0,
    /// The line of `index`. The first line is 1.
    line: usize = 1,

    /// Gives the line of a place.
    ///
    /// ```zig
    /// const line = lines.at(cursor.index);
    /// ```
    ///
    /// Returns the line, from 1.
    pub fn at(
        /// The counter.
        lines: *Lines,
        /// The index of the byte. It is not before that of the call before.
        offset: usize,
    ) usize {
        std.debug.assert(offset >= lines.index and offset <= lines.text.len);
        lines.line += std.mem.countScalar(u8, lines.text[lines.index..offset], '\n');
        lines.index = offset;

        return lines.line;
    }
};
