const std = @import("std");
const samples = @import("../samples.zig");

const testing = std.testing;
const SampleSummary = samples.SampleSummary;

test "an empty list has no summary" {
    try testing.expectEqual(null, SampleSummary.of(&.{}));
}

test "one value is each measure" {
    var values = [_]f64{7};
    const summary = SampleSummary.of(&values).?;

    try testing.expectEqual(7, summary.median);
    try testing.expectEqual(7, summary.p95);
    try testing.expectEqual(0, summary.deviation);
    try testing.expectEqual(0, summary.outliers_high);
}

test "the median and the outliers of a list in any order" {
    var values = [_]f64{ 13, 90, 11, 12, 12, -60 };
    const summary = SampleSummary.of(&values).?;

    try testing.expectEqual(6, summary.count);
    try testing.expectEqual(-60, summary.min);
    try testing.expectEqual(90, summary.max);
    try testing.expectApproxEqAbs(13, summary.mean, 1e-9);
    try testing.expectEqual(12, summary.median);
    try testing.expectEqual(1, summary.outliers_low);
    try testing.expectEqual(1, summary.outliers_high);
}

test "a percentile between two values is between them" {
    const sorted = [_]f64{ 10, 20, 30, 40 };

    try testing.expectEqual(10, samples.percentileOfSorted(&sorted, 0));
    try testing.expectEqual(25, samples.percentileOfSorted(&sorted, 50));
    try testing.expectEqual(40, samples.percentileOfSorted(&sorted, 100));
}
