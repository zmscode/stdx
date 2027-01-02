//! The middle, spread and outliers of a list of measurements.

const std = @import("std");
const stats = @import("stats.zig");

// docs:context var times: std.ArrayList(f64) = undefined;

/// A description of a list of numbers, such as the times of the runs of a program.
///
/// `Summary` needs no list, and has no median. `SampleSummary` needs all the
/// values at one time, and gives the median and the outliers too.
///
/// ```zig
/// var times = [_]f64{ 12, 11, 13, 12, 90 };
/// const summary = stdx.math.SampleSummary.of(&times).?;
/// // summary.median is 12, and summary.outliers_high is 1
/// ```
pub const SampleSummary = struct {
    /// The number of values.
    count: usize,
    /// The smallest value.
    min: f64,
    /// The largest value.
    max: f64,
    /// The sum of the values divided by `count`.
    mean: f64,
    /// The sample standard deviation, or 0 for one value.
    deviation: f64,
    /// The value in the middle.
    median: f64,
    /// 25 % of the values are at or below it.
    quartile_low: f64,
    /// 75 % of the values are at or below it.
    quartile_high: f64,
    /// 95 % of the values are at or below it.
    p95: f64,
    /// The values far below the rest: more than 1.5 times the distance between
    /// the quartiles below `quartile_low`.
    outliers_low: usize,
    /// The values as far above `quartile_high`.
    outliers_high: usize,

    /// Describes `samples`, or returns null for an empty list.
    ///
    /// It sorts the list, so the order of your values changes.
    ///
    /// ```zig
    /// const summary = stdx.math.SampleSummary.of(times.items) orelse return;
    /// ```
    pub fn of(
        /// The values, which must be finite. A value that is not stops the program.
        samples: []f64,
    ) ?SampleSummary {
        if (samples.len == 0) return null;

        var summary: stats.Summary = .{};
        for (samples) |value| summary.add(value);
        std.mem.sort(f64, samples, {}, std.sort.asc(f64));

        const low = percentileOfSorted(samples, 25);
        const high = percentileOfSorted(samples, 75);
        const reach = 1.5 * (high - low);
        var outliers_low: usize = 0;
        var outliers_high: usize = 0;
        for (samples) |value| {
            if (value < low - reach) outliers_low += 1;
            if (value > high + reach) outliers_high += 1;
        }

        return .{
            .count = samples.len,
            .min = summary.min,
            .max = summary.max,
            .mean = summary.mean,
            .deviation = summary.deviation() orelse 0,
            .median = percentileOfSorted(samples, 50),
            .quartile_low = low,
            .quartile_high = high,
            .p95 = percentileOfSorted(samples, 95),
            .outliers_low = outliers_low,
            .outliers_high = outliers_high,
        };
    }
};

/// The value at a percentile of a list that is sorted from small to large. A
/// percentile between two values gives a number between them, on a straight line.
///
/// ```zig
/// const p99 = stdx.math.percentileOfSorted(&.{ 10, 20, 30, 40 }, 50); // 25
/// ```
pub fn percentileOfSorted(
    /// The values, sorted, and not empty.
    sorted: []const f64,
    /// From 0 to 100. A different value stops a safe build.
    percentile: f64,
) f64 {
    std.debug.assert(sorted.len > 0);
    std.debug.assert(percentile >= 0 and percentile <= 100);

    const position = percentile / 100 * @as(f64, @floatFromInt(sorted.len - 1));
    const below: usize = @intFromFloat(@floor(position));
    const above = @min(below + 1, sorted.len - 1);
    const part = position - @floor(position);

    return sorted[below] + (sorted[above] - sorted[below]) * part;
}
