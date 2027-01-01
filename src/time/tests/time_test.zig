const std = @import("std");
const timex = @import("../civil.zig");

const testing = std.testing;
const Io = std.Io;
const Date = timex.Date;
const Time = timex.Time;
const writeRfc3339 = timex.writeRfc3339;

test Time {
    const time = try Time.init(16, 33, 0, 0);

    try std.testing.expectEqual(33, time.minute);
    try std.testing.expectError(error.InvalidTime, Time.init(24, 0, 0, 0));
}

test writeRfc3339 {
    var buffer: [32]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try writeRfc3339(&out, .zero, .milliseconds);

    try std.testing.expectEqualStrings("1970-01-01T00:00:00.000Z", out.buffered());
}

test Date {
    const date = try Date.init(2024, 4, 28);

    try std.testing.expectEqual(4, date.month);
    try std.testing.expectError(error.InvalidDate, Date.init(2025, 2, 29));
}

fn expectText(ns: i96, comptime precision: timex.Precision, expected: []const u8) !void {
    var buffer: [40]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try timex.writeRfc3339(&out, .fromNanoseconds(ns), precision);
    try testing.expectEqualStrings(expected, out.buffered());
}

test "text before and after 1970, cut at the precision" {
    const second = std.time.ns_per_s;

    try expectText(1_798_728_866 * second, .seconds, "2026-12-31T14:54:26Z");
    try expectText(-1, .nanoseconds, "1969-12-31T23:59:59.999999999Z");
    try expectText(1_999_999_999, .microseconds, "1970-01-01T00:00:01.999999Z");
    try expectText(timex.timestamp_min.nanoseconds, .seconds, "0000-01-01T00:00:00Z");
    try expectText(timex.timestamp_max.nanoseconds, .milliseconds, "9999-12-31T23:59:59.999Z");
}

test "a year outside 0000 to 9999 is an error" {
    var buffer: [40]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    for ([_]i96{ timex.timestamp_min.nanoseconds - 1, timex.timestamp_max.nanoseconds + 1 }) |ns| {
        const result = timex.writeRfc3339(&out, .fromNanoseconds(ns), .seconds);
        try testing.expectError(error.TimestampOutOfRange, result);
    }
}

test "each day from year 0 to year 9999 goes to a date and back" {
    var expected: Date = try .init(0, 1, 1);
    var epoch_day: i64 = Date.epoch_day_min;

    while (epoch_day <= Date.epoch_day_max) : (epoch_day += 1) {
        const date: Date = try .fromEpochDay(epoch_day);
        try testing.expectEqual(expected, date);
        try testing.expectEqual(epoch_day, date.toEpochDay());

        expected = Date.init(date.year, date.month, date.day + 1) catch
            Date.init(date.year, date.month + 1, 1) catch
            Date.init(date.year + 1, 1, 1) catch break;
    }

    try testing.expectEqual(Date.epoch_day_max, epoch_day);
    try testing.expectError(error.DateOutOfRange, Date.fromEpochDay(Date.epoch_day_min - 1));
    try testing.expectError(error.DateOutOfRange, Date.fromEpochDay(Date.epoch_day_max + 1));
}

test "dates and times as text, and their order" {
    var buffer: [64]u8 = undefined;
    const date: Date = try .init(2024, 4, 28);
    const time: Time = try .init(16, 33, 0, 0);
    const late: Time = try .fromDayNanosecond(std.time.ns_per_day - 1);
    const text = try std.mem.print(&buffer, "{f} {f} {f}", .{ date, time, late });

    try testing.expectEqualStrings("2024-04-28 16:33:00 23:59:59.999999999", text);
    try testing.expectEqual(.lt, date.order(try .init(2024, 5, 1)));
    try testing.expectError(error.InvalidTime, Time.fromDayNanosecond(std.time.ns_per_day));
    try testing.expectError(error.InvalidDate, Date.init(10_000, 1, 1));
}

test "a date from text, and only the form that format writes" {
    try testing.expectEqual(try Date.init(2024, 2, 29), try Date.parse("2024-02-29"));
    for ([_][]const u8{ "", "2024-2-29", "2025-02-29", "2024/02/29", "+024-02-29", "2024-02-291" }) |text| {
        try testing.expectError(error.InvalidDate, Date.parse(text));
    }
}

test "addDays and weekday" {
    const leap: Date = try .init(2024, 2, 28);

    try testing.expectEqual(try Date.init(2024, 3, 1), try leap.addDays(2));
    try testing.expectEqual(try Date.init(2023, 12, 31), try (try Date.init(2024, 1, 1)).addDays(-1));
    try testing.expectError(error.DateOutOfRange, leap.addDays(std.math.maxInt(i64)));
    try testing.expectError(error.DateOutOfRange, (try Date.init(0, 1, 1)).addDays(-1));
    try testing.expectEqual(.wednesday, leap.weekday());
    try testing.expectEqual(.thursday, (try Date.init(1970, 1, 1)).weekday());
    try testing.expectEqual(.wednesday, (try Date.init(1969, 12, 31)).weekday());
}
