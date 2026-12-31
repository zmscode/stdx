//! A day of the Gregorian calendar, from year 0 to year 9999, with no time zone.

const std = @import("std");
const epoch = std.time.epoch;

const Date = @This();

pub const year_max = 9999;

/// The first and the last day, counted from 1970-01-01.
pub const epoch_day_min = -719_528;
pub const epoch_day_max = 2_932_896;

year: u16,
/// 1 is January.
month: u8,
/// The first day is 1.
day: u8,

pub const InitError = error{InvalidDate};

pub fn init(year: u16, month: u8, day: u8) InitError!Date {
    if (year > year_max or month < 1 or month > 12) return error.InvalidDate;

    const day_max = epoch.getDaysInMonth(year, @fromBackingInt(@intCast(month)));
    if (day < 1 or day > day_max) return error.InvalidDate;

    return .{ .year = year, .month = month, .day = day };
}

test init {
    const date = try Date.init(2024, 4, 28);

    try std.testing.expectEqual(4, date.month);
    try std.testing.expectError(error.InvalidDate, Date.init(2025, 2, 29));
}

pub const FromEpochDayError = error{DateOutOfRange};

/// The day that is `epoch_day` days after 1970-01-01. A negative number is before.
///
/// This is `civil_from_days` by Howard Hinnant.
pub fn fromEpochDay(epoch_day: i64) FromEpochDayError!Date {
    if (epoch_day < epoch_day_min or epoch_day > epoch_day_max) return error.DateOutOfRange;

    // Days from 0000-03-01, in eras of 400 years.
    const shifted = epoch_day + 719_468;
    const era = @divFloor(shifted, 146_097);
    const era_day = shifted - era * 146_097;
    const leap_days = @divFloor(era_day, 1_460) - @divFloor(era_day, 36_524) +
        @divFloor(era_day, 146_096);
    const era_year = @divFloor(era_day - leap_days, 365);
    const year_day = era_day -
        (365 * era_year + @divFloor(era_year, 4) - @divFloor(era_year, 100));
    // The year starts in March here, so that the leap day is its last day.
    const march_month = @divFloor(5 * year_day + 2, 153);
    const day = year_day - @divFloor(153 * march_month + 2, 5) + 1;
    const month = if (march_month < 10) march_month + 3 else march_month - 9;
    const year = era_year + era * 400 + @intFromBool(month <= 2);

    return .{ .year = @intCast(year), .month = @intCast(month), .day = @intCast(day) };
}

/// The number of days from 1970-01-01. This is `days_from_civil` by Howard Hinnant.
pub fn toEpochDay(date: Date) i64 {
    const year = @as(i64, date.year) - @intFromBool(date.month <= 2);
    const era = @divFloor(year, 400);
    const era_year = year - era * 400;
    const month: i64 = date.month;
    const march_month = if (month > 2) month - 3 else month + 9;
    const year_day = @divFloor(153 * march_month + 2, 5) + date.day - 1;
    const era_day = 365 * era_year + @divFloor(era_year, 4) - @divFloor(era_year, 100) + year_day;

    return era * 146_097 + era_day - 719_468;
}

pub fn order(a: Date, b: Date) std.math.Order {
    return std.math.order(a.toEpochDay(), b.toEpochDay());
}

/// Used by `{f}`: `2024-04-28`.
pub fn format(date: Date, out: *std.Io.Writer) std.Io.Writer.Error!void {
    try out.print("{d:0>4}-{d:0>2}-{d:0>2}", .{ date.year, date.month, date.day });
}
