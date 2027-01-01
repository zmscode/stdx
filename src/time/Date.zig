//! A day of the Gregorian calendar, from year 0 to year 9999, with no time zone.

const std = @import("std");
const epoch = std.time.epoch;

/// The type of this file: one day.
const Date = @This();

/// The last year that a date can have.
pub const year_max = 9999;

/// The first day, 0000-01-01, counted in days from 1970-01-01.
pub const epoch_day_min = -719_528;
/// The last day, 9999-12-31, counted in days from 1970-01-01.
pub const epoch_day_max = 2_932_896;

/// 0 to `year_max`.
year: u16,
/// 1 to 12. 1 is January.
month: u8,
/// The day of the month. The first day is 1.
day: u8,

/// A day of the week. Monday is first, as in ISO 8601.
///
/// ```zig
/// const is_weekend = switch (date.weekday()) {
///     .saturday, .sunday => true,
///     .monday, .tuesday, .wednesday, .thursday, .friday => false,
/// };
/// ```
pub const Weekday = enum {
    /// The first day of the week.
    monday,
    /// The second day of the week.
    tuesday,
    /// The third day of the week.
    wednesday,
    /// The fourth day of the week.
    thursday,
    /// The fifth day of the week.
    friday,
    /// The sixth day of the week.
    saturday,
    /// The seventh day of the week.
    sunday,
};

/// What `stdx.flags` shows for a wrong value.
pub const value_hint = "use a date, such as 2027-01-31";

/// Why `parse` refuses a text.
///
/// ```zig
/// const result = stdx.time.Date.parse("31/01/2027");
/// try std.testing.expectError(error.InvalidDate, result);
/// ```
pub const ParseError = error{
    /// The text is not `YYYY-MM-DD`, or the calendar has no such day.
    InvalidDate,
};

/// Why `init` refuses a date.
///
/// ```zig
/// // 2025 was not a leap year.
/// const result = stdx.time.Date.init(2025, 2, 29);
/// try std.testing.expectError(error.InvalidDate, result);
/// ```
pub const InitError = error{
    /// The calendar has no such day, or the year is after `year_max`.
    InvalidDate,
};

/// Makes a date, and checks that the calendar has it.
///
/// ```zig
/// // Check a date that a person typed.
/// const date = try stdx.time.Date.init(2024, 2, 29);
/// std.debug.assert(date.month == 2);
/// ```
///
/// Returns the date.
///
/// Errors:
/// - `error.InvalidDate`: a value is out of range, such as day 30 in February.
pub fn init(
    /// The year, 0 to `year_max`.
    year: u16,
    /// The month, 1 to 12.
    month: u8,
    /// The day of the month, from 1.
    day: u8,
) InitError!Date {
    if (year > year_max or month < 1 or month > 12) return error.InvalidDate;

    const day_max = epoch.getDaysInMonth(year, @fromBackingInt(@intCast(month)));
    if (day < 1 or day > day_max) return error.InvalidDate;

    return .{ .year = year, .month = month, .day = day };
}

/// Reads a date in the form `2024-04-28`, which `format` writes. `stdx.flags`,
/// `stdx.grammars.env` and `stdx.grammars.csv` use it for a field of this type.
///
/// ```zig
/// const due = try stdx.time.Date.parse("2024-04-28");
/// std.debug.assert(due.month == 4);
/// ```
///
/// Returns the date. The year has 4 digits, and the month and the day have 2.
///
/// Errors:
/// - `error.InvalidDate`: the text has a different form, or the calendar has no
///   such day.
pub fn parse(
    /// The full text, with no spaces around it.
    text: []const u8,
) ParseError!Date {
    if (text.len != "YYYY-MM-DD".len) return error.InvalidDate;
    for (text, 0..) |byte, index| {
        const is_dash = index == 4 or index == 7;
        const is_correct = if (is_dash) byte == '-' else std.ascii.isDigit(byte);
        if (!is_correct) return error.InvalidDate;
    }

    // The loop above proves that each part is only digits, and fits its type.
    const year = std.fmt.parseInt(u16, text[0..4], 10) catch unreachable;
    const month = std.fmt.parseInt(u8, text[5..7], 10) catch unreachable;
    const day = std.fmt.parseInt(u8, text[8..], 10) catch unreachable;

    return init(year, month, day);
}

/// Why `fromEpochDay` refuses a day number.
///
/// ```zig
/// // The day after 9999-12-31 has no date.
/// const after = stdx.time.Date.epoch_day_max + 1;
/// try std.testing.expectError(error.DateOutOfRange, stdx.time.Date.fromEpochDay(after));
/// ```
pub const FromEpochDayError = error{
    /// The day is before year 0 or after year 9999.
    DateOutOfRange,
};

/// Converts a day number to a date.
///
/// ```zig
/// // Find the date 30 days after an invoice.
/// const invoice = try stdx.time.Date.init(2024, 4, 28);
/// const due = try stdx.time.Date.fromEpochDay(invoice.toEpochDay() + 30);
/// std.debug.assert(due.month == 5 and due.day == 28);
/// ```
///
/// Returns the date. It uses `civil_from_days` by Howard Hinnant.
///
/// Errors:
/// - `error.DateOutOfRange`: the day is outside `epoch_day_min` to `epoch_day_max`.
pub fn fromEpochDay(
    /// The number of days from 1970-01-01. A negative number is before it.
    epoch_day: i64,
) FromEpochDayError!Date {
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

/// Converts a date to a day number, so that you can do sums with days.
///
/// ```zig
/// // Count the days between two dates.
/// const start = try stdx.time.Date.init(2024, 1, 1);
/// const end = try stdx.time.Date.init(2025, 1, 1);
/// std.debug.assert(end.toEpochDay() - start.toEpochDay() == 366);
/// ```
///
/// Returns the number of days from 1970-01-01. It is negative before that day. It
/// uses `days_from_civil` by Howard Hinnant.
pub fn toEpochDay(
    /// The date.
    date: Date,
) i64 {
    const year = @as(i64, date.year) - @intFromBool(date.month <= 2);
    const era = @divFloor(year, 400);
    const era_year = year - era * 400;
    const month: i64 = date.month;
    const march_month = if (month > 2) month - 3 else month + 9;
    const year_day = @divFloor(153 * march_month + 2, 5) + date.day - 1;
    const era_day = 365 * era_year + @divFloor(era_year, 4) - @divFloor(era_year, 100) + year_day;

    return era * 146_097 + era_day - 719_468;
}

/// Moves a date by some days.
///
/// ```zig
/// // An invoice is due 30 days after its date.
/// const issued = try stdx.time.Date.init(2024, 4, 28);
/// const due = try issued.addDays(30);
/// std.debug.assert(due.month == 5 and due.day == 28);
/// ```
///
/// Returns the new date.
///
/// Errors:
/// - `error.DateOutOfRange`: the new day is before year 0 or after year 9999.
pub fn addDays(
    /// The date to start from.
    date: Date,
    /// The number of days. A negative number goes back.
    days: i64,
) FromEpochDayError!Date {
    const epoch_day = std.math.add(i64, date.toEpochDay(), days) catch return error.DateOutOfRange;

    return fromEpochDay(epoch_day);
}

/// Finds the day of the week of a date.
///
/// ```zig
/// const date = try stdx.time.Date.init(2024, 2, 29);
/// std.debug.assert(date.weekday() == .thursday);
/// ```
///
/// Returns the day of the week.
pub fn weekday(
    /// The date.
    date: Date,
) Weekday {
    // 1970-01-01 was a Thursday, 3 days after a Monday.
    return @fromBackingInt(@intCast(@mod(date.toEpochDay() + 3, 7)));
}

/// Compares two dates.
///
/// ```zig
/// // Tell if a licence has expired.
/// const expires = try stdx.time.Date.init(2024, 4, 28);
/// const today = try stdx.time.Date.init(2024, 5, 1);
/// std.debug.assert(today.order(expires) == .gt);
/// ```
///
/// Returns `.lt` when `a` is before `b`, `.eq` for the same day and `.gt` when `a`
/// is after `b`.
pub fn order(
    /// The left date.
    a: Date,
    /// The right date.
    b: Date,
) std.math.Order {
    return std.math.order(a.toEpochDay(), b.toEpochDay());
}

/// Writes a date as `2024-04-28`. `{f}` in a format string calls it.
///
/// ```zig
/// // Name a report file after its day.
/// var buffer: [32]u8 = undefined;
/// const date = try stdx.time.Date.init(2024, 4, 28);
/// const name = try std.fmt.bufPrint(&buffer, "report-{f}.txt", .{date});
/// std.debug.assert(std.mem.eql(u8, name, "report-2024-04-28.txt"));
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer refused the text.
pub fn format(
    /// The date.
    date: Date,
    /// Receives the text.
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    try out.print("{d:0>4}-{d:0>2}-{d:0>2}", .{ date.year, date.month, date.day });
}
