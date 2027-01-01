//! A cast between number types that gives `null` when the value would change.
//!
//! `std.math.cast` takes integers only, and `std.math.lossyCast` changes a value
//! that does not fit. `exactCast` takes all number types and changes no value.

const std = @import("std");

/// Converts a number to the type `T`, only if `T` can hold the same value.
///
/// ```zig
/// // A file gives a size as a float. The program needs a whole number of bytes.
/// const size: f64 = 4096;
/// const bytes = stdx.math.exactCast(u32, size).?; // 4096
/// // A fraction, a negative number or a too large number gives null, not a wrong result.
/// std.debug.assert(stdx.math.exactCast(u32, @as(f64, 0.5)) == null);
/// std.debug.assert(stdx.math.exactCast(u32, @as(i32, -1)) == null);
/// // A `f32` cannot hold each whole number above 16,777,216.
/// std.debug.assert(stdx.math.exactCast(f32, @as(u32, 16_777_217)) == null);
/// ```
///
/// Returns the value as a `T`, or `null` when the value would change: a value out
/// of range, a lost fraction or lost precision. NaN and the two infinities stay
/// as they are between float types. They give `null` for an integer type. The
/// sign of a zero is lost for an integer type, and the payload of a NaN can be.
///
/// The build fails if `T` or the type of `value` is not an integer or a float.
pub fn exactCast(
    /// A runtime integer or float type.
    comptime T: type,
    /// An integer or a float, also a comptime number.
    value: anytype,
) ?T {
    const V = @TypeOf(value);
    switch (@typeInfo(T)) {
        .int => switch (@typeInfo(V)) {
            .int, .comptime_int => return std.math.cast(T, value),
            .float => return intFromExact(T, value),
            .comptime_float => return intFromExact(T, @as(f128, value)),
            // lint:allow switch_else: all other types are not numbers.
            else => @compileError("exactCast needs a number, not " ++ @typeName(V)),
        },
        .float => switch (@typeInfo(V)) {
            .int => return floatFromExact(T, value),
            .comptime_int => {
                const Fitting = std.math.IntFittingRange(@min(value, 0), @max(value, 0));

                return floatFromExact(T, @as(Fitting, value));
            },
            .float => return narrowExact(T, value),
            .comptime_float => return narrowExact(T, @as(f128, value)),
            // lint:allow switch_else: all other types are not numbers.
            else => @compileError("exactCast needs a number, not " ++ @typeName(V)),
        },
        // lint:allow switch_else: all other types are not numbers.
        else => @compileError("exactCast cannot give a " ++ @typeName(T)),
    }
}

/// The integer with the value of the float, or null if there is none in `T`.
fn intFromExact(
    /// An integer type.
    comptime T: type,
    /// A float.
    value: anytype,
) ?T {
    const V = @TypeOf(value);
    const info = @typeInfo(T).int;
    if (!std.math.isFinite(value) or @trunc(value) != value) return null;

    // The limits are powers of two, so a float holds them exactly. A limit that
    // is too large for `V` is infinity, and then each finite value is inside it.
    const value_bits: i32 = info.bits - @intFromBool(info.signedness == .signed);
    const limit = std.math.ldexp(@as(V, 1), value_bits);
    const low: V = if (info.signedness == .signed) -limit else 0;
    if (value < low or value >= limit) return null;

    return @trunc(value);
}

/// The float with the value of the integer, or null if `T` must round it.
fn floatFromExact(
    /// A float type.
    comptime T: type,
    /// An integer.
    value: anytype,
) ?T {
    const result: T = @floatFromInt(value);
    const back = intFromExact(@TypeOf(value), result) orelse return null;

    return if (back == value) result else null;
}

/// The float in `T`, or null if `T` must round it.
fn narrowExact(
    /// A float type.
    comptime T: type,
    /// A float.
    value: anytype,
) ?T {
    const result: T = @floatCast(value);
    if (std.math.isNan(value)) return result;

    return if (@as(@TypeOf(value), @floatCast(result)) == value) result else null;
}
