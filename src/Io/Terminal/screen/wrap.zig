//! Cuts text into the lines that fit a width, at the spaces between words.

const std = @import("std");
const glyph_module = @import("glyph.zig");

/// Gives one line at a time. It allocates no memory.
///
/// ```zig
/// var lines: Lines = .{ .text = "one two three", .width = 7 };
/// while (lines.next()) |line| try print(line); // "one two", "three"
/// ```
pub const Lines = struct {
    /// The text that is not given yet. A new line always ends a line.
    text: []const u8,
    /// The most cells of a line. With 0 there are no lines.
    width: usize,
    /// The cells between two tab stops. 0 makes a tab one space.
    tab_width: usize = 0,

    /// Gives the next line.
    ///
    /// Returns the line without the space or the new line at its end, or `null`
    /// after the last one.
    pub fn next(
        /// The lines.
        lines: *Lines,
    ) ?[]const u8 {
        const text = lines.text;
        if (text.len == 0 or lines.width == 0) return null;
        var index: usize = 0;
        var width: usize = 0;
        var space: ?usize = null;
        while (index < text.len) {
            if (text[index] == '\n') return lines.take(index, index + 1);
            const byte = text[index];
            // Printable ASCII with no mark after it needs no decoding.
            const is_plain = byte >= ' ' and byte < 0x7f and (index + 1 >= text.len or text[index + 1] < 0x80);
            var cells: usize = 1;
            var len: usize = 1;
            if (!is_plain) {
                const glyph = glyph_module.next(text[index..]);
                cells = glyph.width;
                len = glyph.len;
            }
            if (byte == '\t' and lines.tab_width > 0) cells = lines.tab_width - width % lines.tab_width;
            // A character wider than the whole line still goes somewhere.
            if (width + cells > lines.width and index > 0) break;
            if (byte == ' ' or byte == '\t') space = index;
            width += cells;
            index += len;
        }
        if (index >= text.len) return lines.take(index, index);
        if (text[index] == ' ' or text[index] == '\t') return lines.take(index, index + 1);
        if (space) |at| return lines.take(at, at + 1);

        return lines.take(index, index);
    }

    /// Gives the text before `end`, and starts the next line at `start`.
    fn take(lines: *Lines, end: usize, start: usize) []const u8 {
        const line = std.mem.trimEnd(u8, lines.text[0..end], "\r");
        lines.text = lines.text[start..];

        return line;
    }
};
