//! The characters of a text, and the number of cells that each one takes.

const std = @import("std");

/// Gives the number of cells that `text` takes on a terminal.
///
/// ```zig
/// const width = stdx.Io.Terminal.draw.textWidth("héllo 世界"); // 10
/// ```
///
/// East Asian wide characters and most emoji take 2 cells. Combining marks take
/// none. An emoji that joins several, such as a family, a flag or a hand with a
/// skin tone, takes 2 cells. A control character or a byte that is not UTF-8 counts as 1 cell,
/// because the functions here write one character in its place. The tables are
/// short, so a rare character can get a wrong width. A terminal without grapheme
/// clustering shows a joined emoji as its parts, which take more cells.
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

/// One character of a text, as it goes on the screen. It can be more than one
/// code point, such as a letter with a mark or a joined emoji.
///
/// ```zig
/// const glyph = next("e\u{301}!"); // 3 bytes of text, 1 cell
/// ```
pub const Glyph = struct {
    /// What to write.
    bytes: []const u8,
    /// The number of bytes of the text that it replaces.
    len: usize,
    /// The number of cells: 0, 1 or 2.
    width: u2,
};

/// The zero width joiner, which makes one emoji of two.
const joiner = 0x200d;

/// Reads the first character of `text`, with all code points that join it.
///
/// ```zig
/// const glyph = next("🇦🇺!"); // the flag, 2 cells
/// ```
///
/// Returns the character. A control character becomes a space, and a byte that is
/// not UTF-8 becomes `U+FFFD`. An empty `text` stops the program in a safe build.
pub fn next(
    /// UTF-8 text, which is not empty.
    text: []const u8,
) Glyph {
    const invalid: Glyph = .{ .bytes = "\u{FFFD}", .len = 1, .width = 1 };
    const first = decode(text) orelse return invalid;
    // A control character could move the cursor or start an escape code.
    if (isControl(first.code)) return .{ .bytes = " ", .len = first.len, .width = 1 };

    var len: usize = first.len;
    var width = codeWidth(first.code);
    var last = first.code;
    // Each turn reads at least one byte.
    for (0..text.len) |_| {
        if (len >= text.len) break;
        const mark = decode(text[len..]) orelse break;
        if (isControl(mark.code)) break;
        width = joined(first.code, last, mark.code, width, len == first.len) orelse break;
        last = mark.code;
        len += mark.len;
    }

    return .{ .bytes = text[0..len], .len = len, .width = width };
}

/// Cuts a character to `max` bytes, between two code points and not after a
/// joiner. A family that is too long then shows as its first persons.
///
/// ```zig
/// const short = fit(glyph.bytes, 14);
/// ```
///
/// Returns the start of `bytes`, which is empty when not even one code point fits.
pub fn fit(
    /// One character from `next`.
    bytes: []const u8,
    /// The most bytes.
    max: usize,
) []const u8 {
    if (bytes.len <= max) return bytes;
    var index: usize = 0;
    var end: usize = 0;
    for (0..bytes.len) |_| {
        const point = decode(bytes[index..]) orelse break;
        index += point.len;
        if (index > max) break;
        if (point.code != joiner) end = index;
    }

    return bytes[0..end];
}

/// One code point of a text.
const Point = struct {
    /// The code point.
    code: u21,
    /// The number of bytes of its UTF-8.
    len: usize,
};

/// Reads the code point at the start of `text`, which is not empty. Gives `null`
/// when the bytes there are not UTF-8.
fn decode(
    /// UTF-8, which is not empty.
    text: []const u8,
) ?Point {
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return null;
    if (len > text.len) return null;
    const code = std.unicode.utf8Decode(text[0..len]) catch return null;

    return .{ .code = code, .len = len };
}

/// Tells if `code` is a control character of ASCII or Latin-1.
fn isControl(
    /// The code point.
    code: u21,
) bool {
    return code < 0x20 or (code >= 0x7f and code < 0xa0);
}

/// Gives the width of a character after `code` joins it, or `null` when `code`
/// starts the next character. These are the common rules of Unicode grapheme
/// clusters, not all of them.
fn joined(
    /// The first code point of the character.
    first: u21,
    /// The code point that joined last.
    last: u21,
    /// The code point that comes next.
    code: u21,
    /// The width of the character until now, in cells.
    width: u2,
    /// `true` when `code` is the second code point of the character.
    is_second: bool,
) ?u2 {
    // A character of no width, such as a lone mark, takes no more code points.
    if (width == 0) return null;
    // The emoji after a joiner.
    if (last == joiner and width == 2 and isPictograph(first) and isPictograph(code)) return 2;
    switch (code) {
        // Asks for the emoji form, and for the text form.
        0xfe0f => return if (hasEmojiForm(first)) 2 else width,
        0xfe0e => return if (hasEmojiForm(first) and first < 0x1f000) 1 else width,
        // A key cap, a skin tone and the tags of a flag.
        0x20e3 => return 2,
        0x1f3fb...0x1f3ff => return if (width == 2) 2 else null,
        0xe0020...0xe007f => return width,
        // Two regional letters make one flag.
        0x1f1e6...0x1f1ff => return if (is_second and isRegional(first)) 2 else null,
        // lint:allow switch_else: each other code point joins only as a mark.
        else => return if (codeWidth(code) == 0) width else null,
    }
}

/// Tells if `code` is a regional indicator, a letter of a flag.
fn isRegional(
    /// The code point.
    code: u21,
) bool {
    return code >= 0x1f1e6 and code <= 0x1f1ff;
}

/// Tells if `code` is an emoji, or a symbol that a joiner can add to one, such as
/// `U+2640`.
///
/// Returns `true` for those, by their range only.
fn isPictograph(
    /// The code point.
    code: u21,
) bool {
    return code >= 0x1f000 or (code >= 0x2190 and code <= 0x2bff) or code == 0xa9 or code == 0xae or code == 0x203c;
}

/// Tells if a variation selector can change the width of `code`: the signs for
/// copyright and registered, and all code points from U+203C.
fn hasEmojiForm(
    /// The code point.
    code: u21,
) bool {
    return code == 0xa9 or code == 0xae or code >= 0x203c;
}

/// Gives the number of cells of a code point that is not a control character.
fn codeWidth(
    /// The code point.
    code: u21,
) u2 {
    if (isMark(code)) return 0;

    return if (isWide(code)) 2 else 1;
}

/// Combining marks, joiners and variation selectors.
fn isMark(
    /// The code point.
    code: u21,
) bool {
    return switch (code) {
        0x0300...0x036f, 0x0483...0x0489, 0x0591...0x05bd, 0x0610...0x061a => true,
        0x064b...0x065f, 0x0900...0x0902, 0x093c, 0x0941...0x0948, 0x094d => true,
        0x0e31, 0x0e34...0x0e3a, 0x0e47...0x0e4e, 0x1ab0...0x1aff => true,
        0x1dc0...0x1dff, 0x200b...0x200f, 0x20d0...0x20ff, 0x3099...0x309a => true,
        0xfe00...0xfe0f, 0xfe20...0xfe2f, 0xe0020...0xe007f, 0xe0100...0xe01ef => true,
        // lint:allow switch_else: each other code point is not a mark.
        else => false,
    };
}

/// East Asian wide and full width characters, and emoji.
fn isWide(
    /// The code point.
    code: u21,
) bool {
    return switch (code) {
        0x1100...0x115f, 0x2e80...0x303e, 0x3041...0x33ff, 0x3400...0x4dbf => true,
        0x4e00...0x9fff, 0xa000...0xa4cf, 0xac00...0xd7a3, 0xf900...0xfaff => true,
        0xfe30...0xfe4f, 0xff00...0xff60, 0xffe0...0xffe6, 0x20000...0x3fffd => true,
        0x1f004, 0x1f0cf, 0x1f18e, 0x1f191...0x1f19a, 0x1f1e6...0x1f1ff => true,
        0x1f200...0x1f2ff, 0x1f300...0x1f64f, 0x1f680...0x1f6ff => true,
        0x1f7e0...0x1f7eb, 0x1f900...0x1f9ff, 0x1fa70...0x1faff => true,
        // lint:allow switch_else: the symbols have a list of their own.
        else => isWideSymbol(code),
    };
}

/// The symbols that show as emoji with no selector.
fn isWideSymbol(
    /// The code point.
    code: u21,
) bool {
    return switch (code) {
        0x231a...0x231b, 0x23e9...0x23ec, 0x23f0, 0x23f3, 0x25fd...0x25fe => true,
        0x2614...0x2615, 0x2648...0x2653, 0x267f, 0x2693, 0x26a1, 0x26aa...0x26ab => true,
        0x26bd...0x26be, 0x26c4...0x26c5, 0x26ce, 0x26d4, 0x26ea, 0x26f2...0x26f3 => true,
        0x26f5, 0x26fa, 0x26fd, 0x2705, 0x270a...0x270b, 0x2728, 0x274c, 0x274e => true,
        0x2753...0x2755, 0x2757, 0x2795...0x2797, 0x27b0, 0x27bf => true,
        0x2b1b...0x2b1c, 0x2b50, 0x2b55 => true,
        // lint:allow switch_else: each other code point takes one cell.
        else => false,
    };
}
