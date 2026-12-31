//! One log line in each interval, with a count of the lines that it held back.
//!
//! Use it for a condition that can occur many times each second. It is not safe
//! for use from more than one thread.
//!
//! Adapted from baskingspot/stdx. See THIRD_PARTY.md.

const std = @import("std");
const Io = std.Io;

const Throttle = @This();

interval: Io.Duration,
/// The time from which the next line can go. Null before the first line.
next: ?Io.Timestamp,
/// The lines held back after the last line. It stops at its largest value.
suppressed: u32,

/// An interval of one second.
pub const default: Throttle = .{ .interval = .fromSeconds(1), .next = null, .suppressed = 0 };

pub const InitError = error{IntervalTooShort};

/// The interval is one millisecond or more.
pub fn init(interval: Io.Duration) InitError!Throttle {
    if (interval.nanoseconds < std.time.ns_per_ms) return error.IntervalTooShort;

    return .{ .interval = interval, .next = null, .suppressed = 0 };
}

/// Returns null to hold the line back. Else, write the line, with the returned
/// number of lines held back after the one before. `now` must come from a clock
/// that does not go back, such as `.awake`.
pub fn admit(throttle: *Throttle, now: Io.Timestamp) ?u32 {
    if (throttle.next) |next| {
        if (now.nanoseconds < next.nanoseconds) {
            throttle.suppressed +|= 1;

            return null;
        }
    }

    throttle.next = .fromNanoseconds(now.nanoseconds +| throttle.interval.nanoseconds);
    defer throttle.suppressed = 0;

    return throttle.suppressed;
}

test admit {
    var throttle: Throttle = .default;

    try std.testing.expectEqual(0, throttle.admit(.zero));
    try std.testing.expectEqual(null, throttle.admit(.fromNanoseconds(1)));
    try std.testing.expectEqual(1, throttle.admit(.fromNanoseconds(std.time.ns_per_s)));
}
