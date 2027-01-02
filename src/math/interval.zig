//! The confidence interval of a mean, and the comparison of two means, such as
//! the times of a program before and after a change.
//!
//! ```zig
//! var times: stdx.math.Summary = .{};
//! for ([_]f64{ 101, 99, 100 }) |ms| times.add(ms);
//! const interval = stdx.math.MeanInterval.of(times).?;
//! // interval.mean is 100, and interval.half_width is about 2.48
//! ```

const std = @import("std");
const Summary = @import("stats.zig").Summary;

// docs:context var before: stdx.math.Summary = undefined;
// docs:context var after: stdx.math.Summary = undefined;
// docs:context var times: stdx.math.Summary = undefined;
// docs:context var measure: *const fn () anyerror!f64 = undefined;

/// The 95 % point of Student's t distribution, with two tails, for 1 to 30
/// degrees of freedom.
const t_table = [_]f64{
    12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228,
    2.201,  2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086,
    2.080,  2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042,
};

/// A range of numbers.
///
/// ```zig
/// // Print the range of a ratio, when there is one.
/// if (stdx.math.Comparison.of(before, after).ratio_range) |range| {
///     std.log.info("ratio from {d:.2} to {d:.2}", .{ range.low, range.high });
/// }
/// ```
pub const Range = struct {
    /// The smallest number of the range.
    low: f64,
    /// The largest number of the range.
    high: f64,
};

/// The 95 % confidence interval of a mean: `mean` plus or minus `half_width`.
///
/// If you repeat the measurement many times, 95 % of such intervals contain the
/// true mean. This is correct for values that are independent and have a normal
/// distribution. The mean of many values comes near to this.
///
/// ```zig
/// var times: stdx.math.Summary = .{};
/// for ([_]f64{ 101, 99, 100 }) |ms| times.add(ms);
/// // There are 3 values, so the interval is not null.
/// const interval = stdx.math.MeanInterval.of(times).?;
/// std.log.info("{d} plus or minus {d:.2} ms", .{ interval.mean, interval.half_width });
/// ```
pub const MeanInterval = struct {
    /// The mean of the values.
    mean: f64,
    /// Half of the width of the interval, in the unit of the values. It is 0
    /// when all values are equal.
    half_width: f64,

    /// Calculates the interval of the values of a summary.
    ///
    /// ```zig
    /// const interval = stdx.math.MeanInterval.of(times) orelse return;
    /// ```
    ///
    /// Returns the interval, or `null` for fewer than 2 values, which have no
    /// spread.
    pub fn of(
        /// The summary of the values.
        summary: Summary,
    ) ?MeanInterval {
        const variance = summary.variance() orelse return null;
        const count: f64 = @floatFromInt(summary.count);

        return .{ .mean = summary.mean, .half_width = tCritical(count - 1) * @sqrt(variance / count) };
    }

    /// Calculates the half width as a part of the mean. A caller can take more
    /// values until this is small enough.
    ///
    /// ```zig
    /// // Stop at 1 % of the mean, or at 200 values.
    /// while (times.count < 200) {
    ///     times.add(try measure());
    ///     const interval = stdx.math.MeanInterval.of(times) orelse continue;
    ///     if ((interval.relative() orelse 1) <= 0.01) break;
    /// }
    /// ```
    ///
    /// Returns the part, such as 0.01 for 1 %, or `null` when the mean is 0.
    pub fn relative(
        /// The interval.
        interval: MeanInterval,
    ) ?f64 {
        if (interval.mean == 0) return null;

        return interval.half_width / @abs(interval.mean);
    }
};

/// What `Comparison.of` found about two means.
///
/// ```zig
/// const text = switch (stdx.math.Comparison.of(before, after).verdict) {
///     .higher => "the values went up",
///     .lower => "the values went down",
///     .within_noise => "no clear change",
///     .unknown => "take more values",
/// };
/// ```
pub const Verdict = enum {
    /// The mean of the other values is larger than the noise permits.
    higher,
    /// The mean of the other values is smaller than the noise permits.
    lower,
    /// The difference can come from the noise only.
    within_noise,
    /// A set has fewer than 2 values, so the noise has no measure.
    unknown,
};

/// The mean of one set of values against the mean of a base set.
///
/// ```zig
/// var before: stdx.math.Summary = .{};
/// var after: stdx.math.Summary = .{};
/// for ([_]f64{ 101, 99, 100 }) |ms| before.add(ms);
/// for ([_]f64{ 81, 79, 80 }) |ms| after.add(ms);
/// const result: stdx.math.Comparison = .of(before, after);
/// // The new times are 0.8 times the old ones, and the difference is not noise.
/// std.debug.assert(result.verdict == .lower and result.ratio.? == 0.8);
/// ```
pub const Comparison = struct {
    /// The mean of the other set divided by the mean of the base set. Null when
    /// the mean of the base set is 0.
    ratio: ?f64,
    /// The 95 % confidence interval of `ratio`. Null when a set has fewer than 2
    /// values, and when the base mean is not clearly different from 0.
    ratio_range: ?Range,
    /// Whether the difference of the means is larger than the noise.
    verdict: Verdict,

    /// Compares two sets with Welch's t-test at 95 %. The sets can have different
    /// sizes and different spreads.
    ///
    /// `ratio_range` uses Fieller's theorem with the same limit. Thus it does not
    /// contain 1 when `verdict` is `.higher` or `.lower`.
    ///
    /// ```zig
    /// const result = stdx.math.Comparison.of(before, after);
    /// // For a time, a ratio below 1 with `.lower` shows that `after` is faster.
    /// if (result.verdict == .lower) std.log.info("{d:.2} times the time", .{result.ratio.?});
    /// ```
    ///
    /// Returns the comparison.
    pub fn of(
        /// The summary of the base values, such as the old times.
        base: Summary,
        /// The summary of the values to compare with the base.
        other: Summary,
    ) Comparison {
        const both = base.count > 0 and other.count > 0;
        var result: Comparison = .{
            .ratio = if (both and base.mean != 0) other.mean / base.mean else null,
            .ratio_range = null,
            .verdict = .unknown,
        };

        // The squares of the standard errors of the two means.
        const base_error = errorSquared(base) orelse return result;
        const other_error = errorSquared(other) orelse return result;
        const t = tCritical(welchFreedom(base, base_error, other, other_error));

        const difference = other.mean - base.mean;
        result.verdict = if (@abs(difference) <= t * @sqrt(base_error + other_error))
            .within_noise
        else if (difference > 0) .higher else .lower;
        result.ratio_range = fieller(base.mean, base_error, other.mean, other_error, t);

        return result;
    }
};

/// The square of the standard error of the mean: the variance divided by the
/// number of values.
///
/// Returns it, or `null` for fewer than 2 values.
fn errorSquared(
    /// The summary of the set.
    summary: Summary,
) ?f64 {
    const variance = summary.variance() orelse return null;

    return variance / @as(f64, @floatFromInt(summary.count));
}

/// The degrees of freedom of Welch and Satterthwaite.
///
/// Returns the number, which can have a fraction.
fn welchFreedom(
    /// The base set, of 2 values or more.
    base: Summary,
    /// The square of the standard error of the base mean.
    base_error: f64,
    /// The other set, of 2 values or more.
    other: Summary,
    /// The square of the standard error of the other mean.
    other_error: f64,
) f64 {
    const base_free: f64 = @floatFromInt(base.count - 1);
    const other_free: f64 = @floatFromInt(other.count - 1);
    const sum = base_error + other_error;
    // Without noise, each number of degrees gives the same result.
    if (sum == 0) return base_free + other_free;

    // The parts of the sum keep the squares in the range of the type.
    const base_part = base_error / sum;
    const other_part = other_error / sum;

    return 1 / (base_part * base_part / base_free + other_part * other_part / other_free);
}

/// Finds each ratio `r` for which `other - r * base` is within the noise.
///
/// Returns the range, or `null` when the base mean can be 0, because the ratio
/// then has no limit.
fn fieller(
    /// The base mean.
    base: f64,
    /// The square of the standard error of the base mean.
    base_error: f64,
    /// The other mean.
    other: f64,
    /// The square of the standard error of the other mean.
    other_error: f64,
    /// The point of the t distribution.
    t: f64,
) ?Range {
    const square = t * t;
    const divisor = base * base - square * base_error;
    if (divisor <= 0) return null;

    const inner = base * base * other_error + other * other * base_error -
        square * base_error * other_error;
    const root = t * @sqrt(@max(inner, 0));

    return .{ .low = (base * other - root) / divisor, .high = (base * other + root) / divisor };
}

/// The 95 % point of Student's t distribution, with two tails. A part of a
/// degree goes down, which makes the interval a little wider.
///
/// Returns the point. From 31 degrees, it is an approximation.
fn tCritical(
    /// The degrees of freedom. A value below 1 counts as 1.
    freedom: f64,
) f64 {
    if (freedom < t_table.len + 1) {
        const index: usize = @intFromFloat(@max(freedom, 1));

        return t_table[index - 1];
    }

    // The expansion of Cornish and Fisher about the normal distribution.
    const z = 1.959964;
    const z3 = z * z * z;
    const z5 = z3 * z * z;

    return z + (z3 + z) / (4 * freedom) + (5 * z5 + 16 * z3 + 3 * z) / (96 * freedom * freedom);
}
