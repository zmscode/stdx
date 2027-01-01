const std = @import("std");
const math = @import("../math.zig");

const testing = std.testing;
const Comparison = math.Comparison;
const MeanInterval = math.MeanInterval;

fn summaryOf(values: []const f64) math.Summary {
    var summary: math.Summary = .{};
    for (values) |value| summary.add(value);

    return summary;
}

/// Makes a summary of `count` values with a mean of 0 and a deviation of about 1.
fn alternating(count: usize) math.Summary {
    var summary: math.Summary = .{};
    for (0..count) |index| summary.add(if (index % 2 == 0) 1 else -1);

    return summary;
}

test "the interval uses Student's t" {
    // The mean is 3, the deviation is sqrt(2.5), and t for 4 degrees is 2.776.
    const interval = MeanInterval.of(summaryOf(&.{ 1, 2, 3, 4, 5 })).?;

    try testing.expectEqual(3, interval.mean);
    try testing.expectApproxEqAbs(2.776 * @sqrt(0.5), interval.half_width, 1e-9);
    try testing.expectApproxEqAbs(interval.half_width / 3, interval.relative().?, 1e-12);
}

test "t for many values comes near to the normal distribution" {
    for ([_][2]f64{ .{ 31, 2.042 }, .{ 32, 2.040 }, .{ 101, 1.984 }, .{ 100_000, 1.960 } }) |case| {
        const summary = alternating(@intFromFloat(case[0]));
        const interval = MeanInterval.of(summary).?;
        const standard_error = @sqrt(summary.variance().? / case[0]);

        try testing.expectApproxEqAbs(case[1], interval.half_width / standard_error, 2e-3);
    }
}

test "one value, no spread and a mean of 0" {
    try testing.expectEqual(null, MeanInterval.of(.{}));
    try testing.expectEqual(null, MeanInterval.of(summaryOf(&.{4})));
    try testing.expectEqual(0, MeanInterval.of(summaryOf(&.{ 4, 4, 4 })).?.half_width);
    try testing.expectEqual(null, MeanInterval.of(summaryOf(&.{ -1, 1 })).?.relative());
}

test "a clear difference and a difference within the noise" {
    const base = summaryOf(&.{ 10, 11, 12, 10, 11, 12 });
    const double = summaryOf(&.{ 20, 22, 24, 20, 22 });

    const slower = Comparison.of(base, double);
    try testing.expectEqual(.higher, slower.verdict);
    try testing.expectApproxEqAbs(21.6 / 11.0, slower.ratio.?, 1e-12);
    try testing.expect(slower.ratio_range.?.low > 1);
    try testing.expect(slower.ratio_range.?.low < slower.ratio.?);
    try testing.expect(slower.ratio_range.?.high > slower.ratio.?);
    try testing.expectEqual(.lower, Comparison.of(double, base).verdict);

    const same = Comparison.of(base, summaryOf(&.{ 9, 13, 11, 10, 12.5 }));
    try testing.expectEqual(.within_noise, same.verdict);
    try testing.expect(same.ratio_range.?.low <= 1 and same.ratio_range.?.high >= 1);
}

test "a comparison without spread" {
    const three = summaryOf(&.{ 3, 3 });
    const six = summaryOf(&.{ 6, 6, 6 });

    const result = Comparison.of(three, six);
    try testing.expectEqual(.higher, result.verdict);
    try testing.expectEqual(2, result.ratio_range.?.low);
    try testing.expectEqual(2, result.ratio_range.?.high);
    try testing.expectEqual(.within_noise, Comparison.of(three, three).verdict);
}

test "a comparison with one value, no values or a base mean of 0" {
    const many = summaryOf(&.{ 5, 6, 5, 6 });

    const one = Comparison.of(summaryOf(&.{2}), many);
    try testing.expectEqual(.unknown, one.verdict);
    try testing.expectEqual(2.75, one.ratio.?);
    try testing.expectEqual(null, one.ratio_range);
    try testing.expectEqual(null, Comparison.of(.{}, many).ratio);
    try testing.expectEqual(null, Comparison.of(many, .{}).ratio);

    const zero = Comparison.of(summaryOf(&.{ 0, 0 }), many);
    try testing.expectEqual(.higher, zero.verdict);
    try testing.expectEqual(null, zero.ratio);
    try testing.expectEqual(null, zero.ratio_range);
    // A base mean that is near to 0 for its noise gives no limit to the ratio.
    try testing.expectEqual(null, Comparison.of(summaryOf(&.{ -1, 1.1 }), many).ratio_range);
}
