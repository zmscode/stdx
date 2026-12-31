//! Civil dates and times, and their text. See time.md.
//!
//! `std.Io` reads the clocks. This module does not.
//!
//! `Time` is in this file, because a `Time.zig` next to `time.zig` is the same
//! file on a system that ignores case.

const std = @import("std");
const rfc3339 = @import("rfc3339.zig");

pub const Date = @import("Date.zig");

pub const Precision = rfc3339.Precision;
pub const WriteError = rfc3339.WriteError;
pub const timestamp_min = rfc3339.timestamp_min;
pub const timestamp_max = rfc3339.timestamp_max;
pub const writeRfc3339 = rfc3339.writeRfc3339;

/// A time of day, with no date and no time zone. It has no leap second.
pub const Time = struct {
    /// 0 to 23.
    hour: u8,
    /// 0 to 59.
    minute: u8,
    /// 0 to 59.
    second: u8,
    /// 0 to 999,999,999.
    nanosecond: u32,

    pub const InitError = error{InvalidTime};

    pub fn init(hour: u8, minute: u8, second: u8, nanosecond: u32) InitError!Time {
        if (hour > 23 or minute > 59 or second > 59) return error.InvalidTime;
        if (nanosecond >= std.time.ns_per_s) return error.InvalidTime;

        return .{ .hour = hour, .minute = minute, .second = second, .nanosecond = nanosecond };
    }

    pub const FromDayNanosecondError = error{InvalidTime};

    /// The time that is `day_ns` nanoseconds after midnight.
    pub fn fromDayNanosecond(day_ns: u64) FromDayNanosecondError!Time {
        if (day_ns >= std.time.ns_per_day) return error.InvalidTime;

        const seconds = day_ns / std.time.ns_per_s;

        return .{
            .hour = @intCast(seconds / std.time.s_per_hour),
            .minute = @intCast(seconds / std.time.s_per_min % 60),
            .second = @intCast(seconds % 60),
            .nanosecond = @intCast(day_ns % std.time.ns_per_s),
        };
    }

    /// Used by `{f}`: `16:33:00`, and nine more digits when there is a fraction.
    pub fn format(time: Time, out: *std.Io.Writer) std.Io.Writer.Error!void {
        try out.print("{d:0>2}:{d:0>2}:{d:0>2}", .{ time.hour, time.minute, time.second });

        if (time.nanosecond != 0) try out.print(".{d:0>9}", .{time.nanosecond});
    }
};

test Time {
    const time = try Time.init(16, 33, 0, 0);

    try std.testing.expectEqual(33, time.minute);
    try std.testing.expectError(error.InvalidTime, Time.init(24, 0, 0, 0));
}
