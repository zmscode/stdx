//! Text parsing with a fixed set of accepted forms.
//!
//! `parseDecimal` is more strict than `std.fmt.parseInt`:
//!
//! | Text | `std.fmt.parseInt` | `parseDecimal` |
//! | --- | --- | --- |
//! | `1000` | 1000 | 1000 |
//! | `-5` for a signed type | -5 | -5 |
//! | `+5` | 5 | `error.InvalidCharacter` |
//! | `1_000` | 1000 | `error.InvalidCharacter` |
//! | `-0` for an unsigned type | 0 | `error.InvalidCharacter` |
//!
//! `std` has no function that parses a boolean. `parseBool` accepts four
//! spellings of each value. It refuses other capital letters, such as `TRUE`,
//! and words such as `yes`.
//!
//! `stdx.flags` uses `parseBool` and `parseDecimal`. The list indexes of
//! `stdx.zon.Document` use `parseDecimal`.
//!
//! Options for leading zeros, `+` and `-0` can come from
//! [atoi.zig](https://github.com/baskingspot/stdx/blob/main/src/fmt/atoi.zig).
//! Add them when a project needs them.

const std = @import("std");

pub const ParseBoolError = error{
    /// The text is not one of the accepted spellings.
    InvalidCharacter,
};

pub const ParseDecimalError = std.fmt.ParseIntError;

/// The spellings that `parseBool` reads as `true`.
const true_texts = [_][]const u8{ "true", "True", "t", "1" };
/// The spellings that `parseBool` reads as `false`.
const false_texts = [_][]const u8{ "false", "False", "f", "0" };

/// Parses a boolean.
///
/// ```zig
/// const verbose = try stdx.fmt.parseBool("True"); // true
/// ```
///
/// `true`, `True`, `t` and `1` are true. `false`, `False`, `f` and `0` are false.
///
/// Errors:
/// - `error.InvalidCharacter`: any other text, and empty text.
pub fn parseBool(
    /// The full text, with no spaces around it.
    text: []const u8,
) ParseBoolError!bool {
    for (true_texts) |accepted| {
        if (std.mem.eql(u8, text, accepted)) return true;
    }
    for (false_texts) |accepted| {
        if (std.mem.eql(u8, text, accepted)) return false;
    }

    return error.InvalidCharacter;
}

/// Parses a base 10 integer. The text is digits, with one `-` in front for a
/// signed `T`. Unlike `std.fmt.parseInt`, it refuses `+` and `_`. It accepts
/// leading zeros.
///
/// ```zig
/// const port = try stdx.fmt.parseDecimal(u16, "8080");
/// ```
///
/// Errors, with the names of `std.fmt.parseInt`:
/// - `error.InvalidCharacter`: any other text, and empty text.
/// - `error.Overflow`: a number that `T` cannot hold.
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
