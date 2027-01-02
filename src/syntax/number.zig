//! The form of a decimal number, for a lexer and a scanner.

const std = @import("std");

/// Gives the length of the number at the start of a text: a sign, digits with a
/// fraction or a fraction alone, and an exponent. It takes an `e` only with digits
/// after it, so that `1em` is `1` and a unit.
///
/// ```zig
/// const length = stdx.syntax.numberLength("-.5px") orelse 0; // 3
/// ```
///
/// Returns the length, or `null` when no number starts the text.
pub fn numberLength(
    /// The text.
    text: []const u8,
) ?usize {
    var index: usize = 0;
    if (index < text.len and (text[index] == '+' or text[index] == '-')) index += 1;

    const whole = digitCount(text[index..]);
    index += whole;
    var fraction: usize = 0;
    if (index < text.len and text[index] == '.') {
        fraction = digitCount(text[index + 1 ..]);
        // A point with no digit on either side is not a number.
        if (whole == 0 and fraction == 0) return null;
        index += 1 + fraction;
    }
    if (whole == 0 and fraction == 0) return null;

    if (index < text.len and (text[index] == 'e' or text[index] == 'E')) {
        var after = index + 1;
        if (after < text.len and (text[after] == '+' or text[after] == '-')) after += 1;
        const exponent = digitCount(text[after..]);
        if (exponent > 0) index = after + exponent;
    }
    return index;
}

/// Gives the number of digits at the start of a text.
fn digitCount(
    /// The text.
    text: []const u8,
) usize {
    for (text, 0..) |byte, index| {
        if (!std.ascii.isDigit(byte)) return index;
    }
    return text.len;
}
