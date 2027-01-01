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
            const glyph = glyph_module.next(text[index..]);
            // A character wider than the whole line still goes somewhere.
            if (width + glyph.width > lines.width and index > 0) break;
            if (text[index] == ' ') space = index;
            width += glyph.width;
            index += glyph.len;
        }
        if (index >= text.len) return lines.take(index, index);
        if (text[index] == ' ') return lines.take(index, index + 1);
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
