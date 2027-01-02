//! The rules of XML for characters, names and references.

const std = @import("std");
const syntax = @import("../../syntax/syntax.zig");

/// The bytes that can start a name: a letter, `_`, `:` or a byte of a character
/// that is not ASCII.
const name_start: syntax.ByteSet = syntax.ByteSet.letters.join(.init("_:")).join(.range(0x80, 0xff));

/// The bytes that can follow the first one of a name.
const name_rest: syntax.ByteSet = name_start.join(.digits).join(.init("-."));

/// Tells if a byte can start a name.
///
/// ```zig
/// const yes = isNameStart('a');
/// ```
///
/// Returns `true` when it can.
pub fn isNameStart(
    /// The byte.
    byte: u8,
) bool {
    return name_start.has(byte);
}

/// Gives the length of the name at the start of a text.
///
/// ```zig
/// const length = nameLength("a:b='1'"); // 3
/// ```
///
/// Returns 0 when the text does not start with a name.
pub fn nameLength(
    /// The text.
    text: []const u8,
) usize {
    if (text.len == 0 or !name_start.has(text[0])) return 0;
    for (text[1..], 1..) |byte, index| {
        if (!name_rest.has(byte)) return index;
    }
    return text.len;
}

/// Tells if XML permits a character.
///
/// ```zig
/// const permitted = isChar(0); // false
/// ```
///
/// Returns `false` for most control characters, a surrogate, 0xFFFE and 0xFFFF.
pub fn isChar(
    /// The code point.
    code: u21,
) bool {
    return switch (code) {
        '\t', '\n', '\r' => true,
        0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF => true,
        // lint:allow switch_else: each other code point is not permitted.
        else => false,
    };
}

/// Finds the first character of a UTF-8 text that XML does not permit.
///
/// ```zig
/// const at = findBadChar("a\x00"); // 1
/// ```
///
/// Returns its index, or `null`.
pub fn findBadChar(
    /// Text that is UTF-8.
    text: []const u8,
) ?usize {
    for (text, 0..) |byte, index| {
        if (byte < 0x20 and byte != '\t' and byte != '\n' and byte != '\r') return index;
        // U+FFFE and U+FFFF.
        if (byte == 0xEF and index + 2 < text.len and text[index + 1] == 0xBF and text[index + 2] >= 0xBE) {
            return index;
        }
    }
    return null;
}

/// Why a `&` does not start a reference that the reader knows.
pub const ReferenceError = error{
    /// No `;` ends the reference.
    InvalidSyntax,
    /// The name is not one of `amp`, `lt`, `gt`, `quot` and `apos`.
    UnknownEntity,
    /// A number that is not of a permitted character.
    InvalidCharacter,
};

/// One reference, such as `&amp;` or `&#10;`.
///
/// ```zig
/// const reference: Reference = try readReference("&amp;");
/// std.log.info("code {d}, {d} bytes", .{ reference.code, reference.len });
/// ```
pub const Reference = struct {
    /// The character that it stands for.
    code: u21,
    /// The number of its bytes, with the `&` and the `;`.
    len: usize,
};

/// The five entities of XML.
const entities = [_]syntax.Escape{
    .{ .byte = '&', .text = "&amp;" },
    .{ .byte = '<', .text = "&lt;" },
    .{ .byte = '>', .text = "&gt;" },
    .{ .byte = '"', .text = "&quot;" },
    .{ .byte = '\'', .text = "&apos;" },
};

/// Reads the reference at the start of a text.
///
/// ```zig
/// const reference = try readReference("&#x41;"); // code 'A', len 6
/// ```
///
/// Returns the reference.
///
/// Errors: those of `ReferenceError`.
pub fn readReference(
    /// Text that starts with `&`.
    text: []const u8,
) ReferenceError!Reference {
    if (syntax.matchEscape(text, &entities)) |found| return .{ .code = found.byte, .len = found.len };
    if (!std.mem.startsWith(u8, text, "&#")) {
        const length = nameLength(text[1..]);
        if (length == 0 or 1 + length >= text.len or text[1 + length] != ';') return error.InvalidSyntax;
        return error.UnknownEntity;
    }

    const is_hex = text.len > 2 and text[2] == 'x';
    const start: usize = if (is_hex) 3 else 2;
    const base: u8 = if (is_hex) 16 else 10;
    var code: u21 = 0;
    for (text[start..], start..) |byte, index| {
        if (byte == ';') {
            if (index == start or !isChar(code)) return error.InvalidCharacter;
            return .{ .code = code, .len = index + 1 };
        }
        const digit = std.fmt.charToDigit(byte, base) catch return error.InvalidSyntax;
        code = std.math.mul(u21, code, base) catch return error.InvalidCharacter;
        code = std.math.add(u21, code, digit) catch return error.InvalidCharacter;
    }
    return error.InvalidSyntax;
}
