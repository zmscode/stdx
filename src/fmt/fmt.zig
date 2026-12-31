//! Text parsing that is more strict than `std.fmt`.

const std = @import("std");

pub const ParseDecimalError = std.fmt.ParseIntError;

/// Parses a base 10 integer. The text is digits, with one `-` in front for a
/// signed `T`. Unlike `std.fmt.parseInt`, it refuses `+` and `_`.
///
/// `error.InvalidCharacter` is any other text, and empty text.
/// `error.Overflow` is a number that `T` cannot hold.
pub fn parseDecimal(comptime T: type, text: []const u8) ParseDecimalError!T {
    const is_signed = @typeInfo(T).int.signedness == .signed;
    const has_minus = is_signed and text.len > 0 and text[0] == '-';
    const digits = text[@intFromBool(has_minus)..];

    if (digits.len == 0) return error.InvalidCharacter;

    for (digits) |byte| {
        if (!std.ascii.isDigit(byte)) return error.InvalidCharacter;
    }

    return std.fmt.parseInt(T, text, 10);
}

test parseDecimal {
    try std.testing.expectEqual(8080, try parseDecimal(u16, "8080"));
    try std.testing.expectEqual(-5, try parseDecimal(i8, "-5"));
    try std.testing.expectError(error.InvalidCharacter, parseDecimal(u32, "1_000"));
    try std.testing.expectError(error.InvalidCharacter, parseDecimal(u32, "+5"));
}
