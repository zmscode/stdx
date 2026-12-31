//! RFC 3339 text for a time in UTC. The number of fraction digits is fixed at
//! comptime, so that lines of a log sort by time.
//!
//! Adapted from baskingspot/stdx. See THIRD_PARTY.md.

const std = @import("std");
const Io = std.Io;
const Date = @import("Date.zig");
const Time = @import("Time.zig");

/// How many digits of the second `writeRfc3339` writes.
///
/// ```zig
/// // A log needs milliseconds, and each line has the same width.
/// const precision: stdx.time.Precision = .milliseconds;
/// var buffer: [32]u8 = undefined;
/// var out: std.Io.Writer = .fixed(&buffer);
/// try stdx.time.writeRfc3339(&out, .zero, precision);
/// std.debug.assert(out.buffered().len == 24);
/// ```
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

/// The errors of `writeRfc3339`. `error.WriteFailed` means that the writer refused
/// the text.
///
/// ```zig
/// // A writer with no space refuses the text.
/// var out: std.Io.Writer = .fixed(&.{});
/// const result = stdx.time.writeRfc3339(&out, .zero, .seconds);
/// try std.testing.expectError(error.WriteFailed, result);
/// ```
pub const WriteError = Io.Writer.Error || error{
    /// The time is before year 0 or after year 9999.
    TimestampOutOfRange,
};

/// The first instant of year 0. `writeRfc3339` refuses an earlier time.
pub const timestamp_min: Io.Timestamp = .fromNanoseconds(
    @as(i96, Date.epoch_day_min) * std.time.ns_per_day,
);
/// The last instant of year 9999. `writeRfc3339` refuses a later time.
pub const timestamp_max: Io.Timestamp = .fromNanoseconds(
    @as(i96, Date.epoch_day_max + 1) * std.time.ns_per_day - 1,
);

/// Writes a time in UTC as RFC 3339 text, such as `2024-04-28T16:33:00Z`.
///
/// ```zig
/// // Write the current time at the start of a log line.
/// var buffer: [64]u8 = undefined;
/// var out: std.Io.Writer = .fixed(&buffer);
/// try stdx.time.writeRfc3339(&out, .now(io, .real), .milliseconds);
/// std.debug.assert(std.mem.endsWith(u8, out.buffered(), "Z"));
/// ```
///
/// It cuts the digits below `precision`, and does not round them.
///
/// Errors:
/// - `error.TimestampOutOfRange`: the time is outside `timestamp_min` to
///   `timestamp_max`. The function then writes nothing.
/// - `error.WriteFailed`: the writer refused the text.
pub fn writeRfc3339(
    /// Receives the text. The function does not flush it.
    out: *Io.Writer,
    /// The time, counted from 1970 in UTC, such as the result of `.now(io, .real)`.
    timestamp: Io.Timestamp,
    /// The number of digits after the decimal point.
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
