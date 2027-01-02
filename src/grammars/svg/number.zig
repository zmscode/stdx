//! The numbers of SVG, and the blanks and commas between them. SVG permits more
//! forms than `stdx.fmt.parseFloat`, such as `.5` and `+5`.

const std = @import("std");
const syntax = @import("../../syntax/syntax.zig");

// docs:context var cursor: stdx.syntax.Cursor = .{ .text = "1" };
// docs:context var count: usize = 0;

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
    return cursor.skipSeparator(blanks, ',');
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
    return syntax.numberLength(cursor.rest()) != null;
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
    const length = syntax.numberLength(cursor.rest()) orelse return error.InvalidNumber;
    const value = std.fmt.parseFloat(f32, cursor.rest()[0..length]) catch std.math.inf(f32);
    if (!std.math.isFinite(value)) return error.InvalidNumber;
    cursor.index += length;

    return value;
}
