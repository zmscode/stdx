//! A time of day, with no date and no time zone. It has no leap second.

const std = @import("std");

/// The type of this file: one time of day.
const Time = @This();

/// 0 to 23.
hour: u8,
/// 0 to 59.
minute: u8,
/// 0 to 59.
second: u8,
/// 0 to 999,999,999.
nanosecond: u32,

/// Why `init` refuses a time.
///
/// ```zig
/// // A day has no hour 24.
/// const result = stdx.time.Time.init(24, 0, 0, 0);
/// try std.testing.expectError(error.InvalidTime, result);
/// ```
pub const InitError = error{
    /// A value is out of range.
    InvalidTime,
};

/// Makes a time, and checks each value.
///
/// ```zig
/// // Check the start time of a job from a config file.
/// const start = try stdx.time.Time.init(16, 33, 0, 0);
/// std.debug.assert(start.minute == 33);
/// ```
///
/// Returns the time.
///
/// Errors:
/// - `error.InvalidTime`: a value is out of range.
pub fn init(
    /// 0 to 23.
    hour: u8,
    /// 0 to 59.
    minute: u8,
    /// 0 to 59. There is no leap second.
    second: u8,
    /// The fraction of the second, 0 to 999,999,999.
    nanosecond: u32,
) InitError!Time {
    if (hour > 23 or minute > 59 or second > 59) return error.InvalidTime;
    if (nanosecond >= std.time.ns_per_s) return error.InvalidTime;

    return .{ .hour = hour, .minute = minute, .second = second, .nanosecond = nanosecond };
}

/// Why `fromDayNanosecond` refuses a number.
///
/// ```zig
/// // The number is one whole day, which is the next midnight.
/// const result = stdx.time.Time.fromDayNanosecond(std.time.ns_per_day);
/// try std.testing.expectError(error.InvalidTime, result);
/// ```
pub const FromDayNanosecondError = error{
    /// The number is one day or more.
    InvalidTime,
};

/// Converts a number of nanoseconds after midnight to a time.
///
/// ```zig
/// // Show the time of day of a count of seconds after midnight.
/// const time = try stdx.time.Time.fromDayNanosecond(3_661 * std.time.ns_per_s);
/// std.debug.assert(time.hour == 1 and time.minute == 1 and time.second == 1);
/// ```
///
/// Returns the time.
///
/// Errors:
/// - `error.InvalidTime`: `day_ns` is one day or more.
pub fn fromDayNanosecond(
    /// The number of nanoseconds after midnight, less than one day.
    day_ns: u64,
) FromDayNanosecondError!Time {
    if (day_ns >= std.time.ns_per_day) return error.InvalidTime;

    const seconds = day_ns / std.time.ns_per_s;

    return .{
        .hour = @intCast(seconds / std.time.s_per_hour),
        .minute = @intCast(seconds / std.time.s_per_min % 60),
        .second = @intCast(seconds % 60),
        .nanosecond = @intCast(day_ns % std.time.ns_per_s),
    };
}

/// Writes a time as `16:33:00`. It adds nine digits when there is a fraction.
/// `{f}` in a format string calls it.
///
/// ```zig
/// // Put a time in a message.
/// var buffer: [32]u8 = undefined;
/// const time = try stdx.time.Time.init(16, 33, 0, 0);
/// const text = try std.fmt.bufPrint(&buffer, "at {f}", .{time});
/// std.debug.assert(std.mem.eql(u8, text, "at 16:33:00"));
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer refused the text.
pub fn format(
    /// The time.
    time: Time,
    /// Receives the text.
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    try out.print("{d:0>2}:{d:0>2}:{d:0>2}", .{ time.hour, time.minute, time.second });

    if (time.nanosecond != 0) try out.print(".{d:0>9}", .{time.nanosecond});
}
