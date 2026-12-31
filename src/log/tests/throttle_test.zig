const std = @import("std");
const Throttle = @import("../Throttle.zig");

const testing = std.testing;
const Io = std.Io;

test Throttle {
    var throttle: Throttle = .default;

    try std.testing.expectEqual(0, throttle.admit(.zero));
    try std.testing.expectEqual(null, throttle.admit(.fromNanoseconds(1)));
    try std.testing.expectEqual(1, throttle.admit(.fromNanoseconds(std.time.ns_per_s)));
}

fn at(ms: i64) Io.Timestamp {
    return .fromNanoseconds(@as(i96, ms) * std.time.ns_per_ms);
}

test "one line in each interval, with the count that it held back" {
    var throttle: Throttle = try .init(.fromMilliseconds(100));

    try testing.expectEqual(0, throttle.admit(at(-50)));
    try testing.expectEqual(null, throttle.admit(at(0)));
    try testing.expectEqual(null, throttle.admit(at(49)));
    try testing.expectEqual(2, throttle.admit(at(50)));
    try testing.expectEqual(0, throttle.admit(at(60_000)));
}

test "an interval below one millisecond is refused" {
    try testing.expectError(error.IntervalTooShort, Throttle.init(.zero));
    try testing.expectError(error.IntervalTooShort, Throttle.init(.fromMilliseconds(-1)));
    try testing.expectError(error.IntervalTooShort, Throttle.init(.fromNanoseconds(999_999)));
}

test "a very long interval and a very large count do not overflow" {
    var throttle: Throttle = try .init(.max);
    try testing.expectEqual(0, throttle.admit(at(1)));

    throttle.suppressed = std.math.maxInt(u32);
    try testing.expectEqual(null, throttle.admit(at(2)));
    try testing.expectEqual(std.math.maxInt(u32), throttle.suppressed);
}
