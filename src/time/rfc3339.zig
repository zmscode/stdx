//! RFC 3339 text for a time in UTC. The number of fraction digits is fixed at
//! comptime, so that lines of a log sort by time.
//!
//! Adapted from baskingspot/stdx. See THIRD_PARTY.md.

const std = @import("std");
const Io = std.Io;
const Date = @import("Date.zig");
const Time = @import("time.zig").Time;

/// The number of digits after the decimal point.
pub const Precision = enum {
    /// No fraction.
    seconds,
    /// Three digits.
    milliseconds,
    /// Six digits.
    microseconds,
    /// Nine digits.
    nanoseconds,
};

pub const WriteError = Io.Writer.Error || error{TimestampOutOfRange};

/// The first instant of year 0 and the last instant of year 9999.
pub const timestamp_min: Io.Timestamp = .fromNanoseconds(
    @as(i96, Date.epoch_day_min) * std.time.ns_per_day,
);
pub const timestamp_max: Io.Timestamp = .fromNanoseconds(
    @as(i96, Date.epoch_day_max + 1) * std.time.ns_per_day - 1,
);

/// Writes `timestamp`, counted from 1970 in UTC, as `2024-04-28T16:33:00Z`.
/// Digits below `precision` are cut, not rounded.
pub fn writeRfc3339(
    out: *Io.Writer,
    timestamp: Io.Timestamp,
    comptime precision: Precision,
) WriteError!void {
    const ns = timestamp.nanoseconds;
    if (ns < timestamp_min.nanoseconds or ns > timestamp_max.nanoseconds) {
        return error.TimestampOutOfRange;
    }

    // The check above makes both calls safe.
    const date = Date.fromEpochDay(@intCast(@divFloor(ns, std.time.ns_per_day))) catch unreachable;
    const time = Time.fromDayNanosecond(@intCast(@mod(ns, std.time.ns_per_day))) catch unreachable;

    try out.print("{f}T{d:0>2}:{d:0>2}:{d:0>2}", .{ date, time.hour, time.minute, time.second });

    switch (precision) {
        .seconds => {},
        .milliseconds => try out.print(".{d:0>3}", .{time.nanosecond / std.time.ns_per_ms}),
        .microseconds => try out.print(".{d:0>6}", .{time.nanosecond / std.time.ns_per_us}),
        .nanoseconds => try out.print(".{d:0>9}", .{time.nanosecond}),
    }

    try out.writeByte('Z');
}

test writeRfc3339 {
    var buffer: [32]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try writeRfc3339(&out, .zero, .milliseconds);

    try std.testing.expectEqualStrings("1970-01-01T00:00:00.000Z", out.buffered());
}
