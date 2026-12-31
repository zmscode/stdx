//! One log line in each interval, with a count of the lines that it held back.
//!
//! Use it for a condition that can occur many times each second. It is not safe
//! for use from more than one thread.
//!
//! Adapted from baskingspot/stdx. See THIRD_PARTY.md.
//!
//! ```zig
//! // A server cannot accept connections. Write one line each second, not one for
//! // each attempt.
//! var throttle: stdx.log.Throttle = .default;
//! if (throttle.admit(.now(io, .awake))) |held_back| {
//!     std.log.warn("accept failed, {d} more held back", .{held_back});
//! }
//! ```

const std = @import("std");
const Io = std.Io;

/// The type of this file: one throttle.
const Throttle = @This();

/// The shortest time between two lines.
interval: Io.Duration,
/// The time from which the next line can go, or `null` before the first line.
next: ?Io.Timestamp,
/// The lines held back after the last line. It stops at its largest value.
suppressed: u32,

/// A throttle with an interval of one second.
pub const default: Throttle = .{ .interval = .fromSeconds(1), .next = null, .suppressed = 0 };

/// Why `init` refuses an interval.
///
/// ```zig
/// // Zero would not hold any line back.
/// const result = stdx.log.Throttle.init(.zero);
/// try std.testing.expectError(error.IntervalTooShort, result);
/// ```
pub const InitError = error{
    /// The interval is less than one millisecond.
    IntervalTooShort,
};

/// Makes a throttle with its own interval.
///
/// ```zig
/// // A retry loop writes one line each 10 seconds.
/// const throttle = try stdx.log.Throttle.init(.fromSeconds(10));
/// std.debug.assert(throttle.suppressed == 0);
/// ```
///
/// Returns the throttle.
///
/// Errors:
/// - `error.IntervalTooShort`: `interval` is less than one millisecond.
pub fn init(
    /// The shortest time between two lines. One millisecond or more.
    interval: Io.Duration,
) InitError!Throttle {
    if (interval.nanoseconds < std.time.ns_per_ms) return error.IntervalTooShort;

    return .{ .interval = interval, .next = null, .suppressed = 0 };
}

/// Tells if a line can go now.
///
/// ```zig
/// // The first line goes. The next one is too early.
/// var throttle: stdx.log.Throttle = .default;
/// std.debug.assert(throttle.admit(.zero).? == 0);
/// std.debug.assert(throttle.admit(.fromNanoseconds(1)) == null);
/// ```
///
/// Returns `null` to hold the line back. Else, write the line. The value is the
/// number of lines held back after the line before.
pub fn admit(
    /// The throttle. The call changes its count.
    throttle: *Throttle,
    /// The time of this line, from a clock that does not go back, such as `.awake`.
    now: Io.Timestamp,
) ?u32 {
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
