//! The numbers of SVG, and the blanks and commas between them. SVG permits more
//! forms than `stdx.fmt.parseFloat`, such as `.5` and `+5`.

const std = @import("std");
const syntax = @import("../../syntax/syntax.zig");

/// The blanks of SVG.
pub const blanks: syntax.ByteSet = .init(" \t\r\n\x0c");

/// Moves past the blanks.
///
/// ```zig
/// skipBlanks(&cursor);
/// ```
pub fn skipBlanks(
    /// The cursor.
    cursor: *syntax.Cursor,
) void {
    _ = cursor.takeWhile(blanks);
}

/// Moves past blanks with one comma at most.
///
/// ```zig
/// const had_comma = skipComma(&cursor);
/// ```
///
/// Returns `true` when it passed a comma.
pub fn skipComma(
    /// The cursor.
    cursor: *syntax.Cursor,
) bool {
    skipBlanks(cursor);
    const had_comma = cursor.eat(',');
    skipBlanks(cursor);

    return had_comma;
}

/// Tells if a number starts at the cursor.
///
/// ```zig
/// while (startsNumber(cursor)) count += @intFromBool(try take(&cursor) > 0);
/// ```
///
/// Returns `true` for a digit, and for a sign or a point before one.
pub fn startsNumber(
    /// The cursor.
    cursor: syntax.Cursor,
) bool {
    var ahead: usize = 0;
    if (cursor.peek() == '+' or cursor.peek() == '-') ahead = 1;
    if (cursor.peekAt(ahead) == '.') ahead += 1;

    return std.ascii.isDigit(cursor.peekAt(ahead) orelse return false);
}

/// Reads one number, such as `-1.5`, `.5` or `2e-3`.
///
/// ```zig
/// var cursor: stdx.syntax.Cursor = .{ .text = "1.5.5" };
/// const first = try take(&cursor); // 1.5, and then .5
/// ```
///
/// Returns the number, which is finite.
///
/// Errors:
/// - `error.InvalidNumber`: no number is at the cursor, or it is too large. The
///   cursor does not move.
pub fn take(
    /// The cursor.
    cursor: *syntax.Cursor,
) error{
    /// No number that an `f32` holds is at the cursor.
    InvalidNumber,
}!f32 {
    if (!startsNumber(cursor.*)) return error.InvalidNumber;
    const start = cursor.index;
    if (cursor.peek() == '+' or cursor.peek() == '-') cursor.index += 1;
    _ = cursor.takeWhile(.range('0', '9'));
    if (cursor.eat('.')) _ = cursor.takeWhile(.range('0', '9'));

    // An `e` with no digit after it starts a unit, such as `em`.
    const has_exponent = (cursor.peek() == 'e' or cursor.peek() == 'E') and digit: {
        const signed = cursor.peekAt(1) == '+' or cursor.peekAt(1) == '-';
        break :digit std.ascii.isDigit(cursor.peekAt(if (signed) 2 else 1) orelse 0);
    };
    if (has_exponent) {
        cursor.index += 2;
        _ = cursor.takeWhile(.range('0', '9'));
    }

    const value = std.fmt.parseFloat(f32, cursor.text[start..cursor.index]) catch std.math.inf(f32);
    if (!std.math.isFinite(value)) {
        cursor.index = start;
        return error.InvalidNumber;
    }
    return value;
}
