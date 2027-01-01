//! The characters of a text, and the number of cells that each one takes.

const std = @import("std");

/// Gives the number of cells that `text` takes on a terminal.
///
/// ```zig
/// const width = stdx.Io.Terminal.draw.textWidth("héllo 世界"); // 10
/// ```
///
/// East Asian wide characters and most emoji take 2 cells. Combining marks take
/// none. A control character or a byte that is not UTF-8 counts as 1 cell,
/// because the functions here write one character in its place. The tables are
/// short, so a rare character or a joined emoji can get a wrong width.
pub fn textWidth(
    /// UTF-8 text without escape codes.
    text: []const u8,
) usize {
    var width: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const glyph = next(text[index..]);
        width += glyph.width;
        index += glyph.len;
    }

    return width;
}

/// One character of a text, as it goes on the screen.
pub const Glyph = struct {
    /// What to write.
    bytes: []const u8,
    /// The number of bytes of the text that it replaces.
    len: usize,
    /// The number of cells: 0, 1 or 2.
    width: u2,
};

/// Reads the first character of `text`.
///
/// ```zig
/// const glyph = next("é!"); // the bytes of "é", 1 cell
/// ```
///
/// Returns the character. A control character becomes a space.
pub fn next(
    /// UTF-8 text, which is not empty.
    text: []const u8,
) Glyph {
    const invalid: Glyph = .{ .bytes = "\u{FFFD}", .len = 1, .width = 1 };
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return invalid;
    if (len > text.len) return invalid;
    const code = std.unicode.utf8Decode(text[0..len]) catch return invalid;
    // A control character could move the cursor or start an escape code.
    if (code < 0x20 or (code >= 0x7f and code < 0xa0)) return .{ .bytes = " ", .len = len, .width = 1 };

    return .{ .bytes = text[0..len], .len = len, .width = codeWidth(code) };
}

/// Gives the number of cells of a code point that is not a control character.
fn codeWidth(code: u21) u2 {
    return switch (code) {
        // Combining marks, joiners and variation selectors.
        0x0300...0x036f, 0x1ab0...0x1aff, 0x1dc0...0x1dff, 0x200b...0x200f => 0,
        0x20d0...0x20ff, 0xfe00...0xfe0f, 0xfe20...0xfe2f, 0xe0100...0xe01ef => 0,
        // East Asian wide and full width characters, and emoji.
        0x1100...0x115f, 0x2e80...0x303e, 0x3041...0x33ff, 0x3400...0x4dbf => 2,
        0x4e00...0x9fff, 0xa000...0xa4cf, 0xac00...0xd7a3, 0xf900...0xfaff => 2,
        0xfe30...0xfe4f, 0xff00...0xff60, 0xffe0...0xffe6, 0x1f300...0x1f64f => 2,
        0x1f900...0x1f9ff, 0x20000...0x3fffd => 2,
        // lint:allow switch_else: each other code point takes one cell.
        else => 1,
    };
}
