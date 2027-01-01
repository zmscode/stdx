//! Calculations, statistics, matrices and geometry that `std` does not have.
//!
//! The overview of the module is in `docs/math.md`, beside this file.
//!
//! ```zig
//! // Find the typical response time. One slow request does not change the median.
//! var times = [_]u32{ 80, 12, 15, 900, 14 };
//! // With 5 values, the median has rank 2.
//! const median = stdx.math.select(u32, &times, 2).?;
//! std.debug.assert(median == 15);
//! ```

const std = @import("std");
const assert = std.debug.assert;
const debug = @import("../debug/debug.zig");
const sort = @import("../sort/sort.zig");
/// A complex number, the item type of `fft`.
const Complex = std.math.Complex(f64);

const stats = @import("stats.zig");
const sample_summary = @import("samples.zig");
const interval = @import("interval.zig");
const linear = @import("linear.zig");
const prime = @import("prime.zig");
const geometry = @import("geometry.zig");
const layout = @import("layout.zig");
const cast = @import("cast.zig");
const ratio = @import("ratio.zig");
const id = @import("id.zig");
const units = @import("units.zig");
const bounds = @import("bounds.zig");

pub const Summary = stats.Summary;
/// The middle, spread and outliers of a list of measurements.
pub const SampleSummary = sample_summary.SampleSummary;
/// The value at a percentile of a sorted list.
pub const percentileOfSorted = sample_summary.percentileOfSorted;
/// The 95 % confidence interval of a mean.
pub const MeanInterval = interval.MeanInterval;
/// The mean of one set of values against the mean of a base set.
pub const Comparison = interval.Comparison;
/// What `Comparison.of` found about two means.
pub const Verdict = interval.Verdict;
/// A range of numbers, such as a confidence interval.
pub const Range = interval.Range;
pub const Histogram = stats.Histogram;
pub const MovingAverage = stats.MovingAverage;
pub const RateCounter = stats.RateCounter;
pub const Extreme = stats.Extreme;
pub const SlidingExtreme = stats.SlidingExtreme;
pub const Reservoir = stats.Reservoir;
pub const TopK = stats.TopK;
pub const HyperLogLog = stats.HyperLogLog;
pub const CountMin = stats.CountMin;
pub const LinearFit = stats.LinearFit;

pub const exactCast = cast.exactCast;

pub const Percent = ratio.Percent;
pub const Probability = ratio.Probability;

pub const Id = id.Id;

pub const BigInt = @import("BigInt.zig");

pub const Limit = bounds.Limit;
pub const Bounded = bounds.Bounded;

pub const Angle = units.Angle;
pub const Distance = units.Distance;
pub const ParseUnitError = units.ParseUnitError;

pub const Geometry = geometry.Geometry;
pub const GeometryOptions = geometry.Options;

/// The size of one part of a split of a rectangle or a terminal region.
pub const Length = layout.Length;
/// Divides one length into parts.
pub const split = layout.split;

pub const Matrix = linear.Matrix;
pub const Quaternion = linear.Quaternion;
pub const dot = linear.dot;
pub const cross = linear.cross;
pub const length = linear.length;
pub const normalise = linear.normalise;

/// How `mulDiv` rounds a result that is not a whole number.
///
/// ```zig
/// // A file store keeps data in blocks of 4096 bytes. How many blocks does a file use?
/// const bytes: u64 = 10_000;
/// // A part of a block still uses a full block, so round up.
/// const blocks = try stdx.math.mulDiv(u64, bytes, 1, 4096, .up);
/// std.debug.assert(blocks == 3);
/// // `.down` counts only the full blocks.
/// std.debug.assert(try stdx.math.mulDiv(u64, bytes, 1, 4096, .down) == 2);
/// ```
pub const Rounding = enum {
    /// Towards zero.
    down,
    /// Away from zero.
    up,
    /// To the nearer whole number. A half goes up.
    nearest,
};

/// The errors of a division.
///
/// ```zig
/// // Convert timer ticks to milliseconds. The device reports the tick rate, and it can report 0.
/// const ticks: u64 = 48_000;
/// const ticks_per_second: u64 = 0;
/// // Handle each error with its own fallback value.
/// const elapsed_ms = stdx.math.mulDiv(u64, ticks, 1000, ticks_per_second, .down) catch |err|
///     switch (err) {
///         error.Overflow => std.math.maxInt(u64),
///         error.DivisionByZero => 0,
///     };
/// std.debug.assert(elapsed_ms == 0);
/// ```
pub const DivisionError = error{
    /// The result does not fit in the type.
    Overflow,
    /// The divisor is 0.
    DivisionByZero,
};

pub const isPrime = prime.isPrime;

/// Calculates `value * numerator / denominator` for unsigned numbers. The product
/// in the middle cannot overflow.
///
/// Returns the quotient, rounded as `rounding` tells. The build fails if `T` is not an
/// unsigned whole number type.
///
/// Errors:
/// - `error.DivisionByZero`: `denominator` is 0.
/// - `error.Overflow`: the result does not fit in `T`.
///
/// ```zig
/// // A download has 3 of 7 gigabytes. What percent is that?
/// const gigabyte = 1 << 30;
/// const done: u64 = 3 * gigabyte;
/// const total: u64 = 7 * gigabyte;
/// // `done * 100 / total` can overflow for large counts. `mulDiv` cannot.
/// const percent = try stdx.math.mulDiv(u64, done, 100, total, .down);
/// std.debug.assert(percent == 42); // 42.857, rounded down
/// // The last argument selects the rounding.
/// std.debug.assert(try stdx.math.mulDiv(u64, done, 100, total, .nearest) == 43);
/// ```
pub fn mulDiv(
    /// An unsigned whole number type.
    comptime T: type,
    /// The number to scale.
    value: T,
    /// The number to multiply by.
    numerator: T,
    /// The number to divide by.
    denominator: T,
    /// What to do with a remainder.
    rounding: Rounding,
) DivisionError!T {
    comptime assert(@typeInfo(T).int.signedness == .unsigned);
    if (denominator == 0) return error.DivisionByZero;

    const product = std.math.mulWide(T, value, numerator);
    const quotient = product / denominator;
    const remainder = product % denominator;
    const extra = switch (rounding) {
        .down => false,
        .up => remainder != 0,
        .nearest => remainder >= denominator - remainder,
    };

    return std.math.cast(T, quotient + @intFromBool(extra)) orelse error.Overflow;
}

/// Finds the value that would be at `rank` after a sort, without a full sort
/// (`stdx.sort.select`). The usual time is linear, and it is never quadratic.
///
/// Returns that value, or `null` when `rank` is not an index of `items`. It also
/// changes the order of `items`.
///
/// ```zig
/// // Find the median of response times without a full sort.
/// var times = [_]u32{ 80, 12, 15, 900, 14 };
/// // Rank 0 is the smallest, so the median of 5 values has rank 2.
/// const median = stdx.math.select(u32, &times, 2).?;
/// std.debug.assert(median == 15);
/// // The slice now has a new order: smaller values are before rank 2.
/// std.debug.assert(times[0] <= median and times[1] <= median);
/// // There is no sixth value.
/// std.debug.assert(stdx.math.select(u32, &times, 5) == null);
/// ```
pub fn select(
    /// A type that `<` can compare.
    comptime T: type,
    /// The values. They must not contain NaN, because NaN has no order.
    items: []T,
    /// 0 for the smallest value.
    rank: usize,
) ?T {
    if (rank >= items.len) return null;

    return sort.select(T, items, rank, {}, std.sort.asc(T));
}

/// Fills `sums[i]` with the sum of the first `i` values. Then the sum of
/// `values[a..b]` is `sums[b] - sums[a]`, with no loop.
///
/// The result is in `sums`. Stops the program if `sums` is not one item longer than
/// `values`.
///
/// Errors:
/// - `error.Overflow`: a sum of whole numbers does not fit in `T`.
///
/// ```zig
/// // Sales for each day. You want the total of many ranges of days.
/// const sales = [_]u32{ 5, 2, 8, 1 };
/// // `sums` has one item more than the values. `sums[0]` is 0.
/// var sums: [sales.len + 1]u32 = undefined;
/// try stdx.math.prefixSums(u32, &sales, &sums);
/// std.debug.assert(sums[4] == 16);
/// // The total of day 1 and day 2 is one subtraction.
/// std.debug.assert(sums[3] - sums[1] == 10);
/// ```
pub fn prefixSums(
    /// A whole number or float type.
    comptime T: type,
    /// The values to add.
    values: []const T,
    /// Receives the sums. It must be one longer than `values`. The caller owns it.
    sums: []T,
) error{
    /// A running sum does not fit in `T`. A float type cannot cause it.
    Overflow,
}!void {
    debug.assert(sums.len == values.len + 1, "sums has {d} items, not {d}", .{ sums.len, values.len + 1 });

    sums[0] = 0;
    for (values, sums[0..values.len], sums[1..]) |value, before, *after| {
        after.* = switch (@typeInfo(T)) {
            .float => before + value,
            // lint:allow switch_else: all other types are whole numbers here.
            else => try std.math.add(T, before, value),
        };
    }
}

/// Makes a type for sums of ranges of values that change (a Fenwick tree). Each
/// change and each sum takes logarithmic time.
///
/// Returns the type. The sums must fit in `T`. A safe build stops the program if a sum of
/// whole numbers does not fit.
///
/// ```zig
/// var buffer: [4]u32 = undefined;
/// const scores: stdx.math.Fenwick(u32) = .init(&buffer);
/// scores.add(2, 10);
/// // scores.prefix(4) is 10
/// ```
pub fn Fenwick(
    /// The type of a value and of a sum.
    comptime T: type,
) type {
    return struct {
        const Self = @This();

        /// Internal sums. Use the methods to read and change them.
        tree: []T,

        /// Makes a tree in which all values are 0.
        ///
        /// Returns the tree. It points into `buffer`, so `buffer` must stay valid.
        ///
        /// ```zig
        /// // Count the requests in each of 24 hours, and ask for totals while the counts change.
        /// var buffer: [24]u32 = undefined;
        /// // `init` sets each count to 0. The tree uses `buffer`, so no allocator is necessary.
        /// const requests: stdx.math.Fenwick(u32) = .init(&buffer);
        /// std.debug.assert(requests.prefix(24) == 0);
        /// // Record one request at 09:00.
        /// requests.add(9, 1);
        /// std.debug.assert(requests.prefix(24) == 1);
        /// ```
        pub fn init(
            /// Memory of the caller, one item for each value.
            buffer: []T,
        ) Self {
            @memset(buffer, 0);

            return .{ .tree = buffer };
        }

        /// Adds `delta` to one value.
        ///
        /// Stops the program if `index` is not less than the number of values.
        ///
        /// ```zig
        /// // A shop keeps the stock of 3 shelves, and the stock goes up and down.
        /// var buffer: [3]i64 = undefined;
        /// const stock: stdx.math.Fenwick(i64) = .init(&buffer);
        /// // A delivery puts 20 boxes on shelf 1. Shelves start at 0.
        /// stock.add(1, 20);
        /// // A customer takes 3 boxes. A negative amount removes them.
        /// stock.add(1, -3);
        /// std.debug.assert(stock.range(1, 2) == 17);
        /// ```
        pub fn add(
            /// The tree. The method writes to its buffer.
            fenwick: Self,
            /// The value to change. It must be less than the number of values.
            index: usize,
            /// The amount to add. It can be negative for a signed `T`.
            delta: T,
        ) void {
            debug.assert(index < fenwick.tree.len, "index is {d} and the length is {d}", .{ index, fenwick.tree.len });

            var at = index + 1;
            while (at <= fenwick.tree.len) : (at += at & (~at +% 1)) fenwick.tree[at - 1] += delta;
        }

        /// Returns the sum of the values before `end`.
        ///
        /// Stops the program if `end` is larger than the number of values.
        ///
        /// ```zig
        /// // How many players have a score below 3? Scores are from 0 to 4.
        /// var buffer: [5]u32 = undefined;
        /// const players: stdx.math.Fenwick(u32) = .init(&buffer);
        /// // Each item counts the players with that score.
        /// for ([_]usize{ 4, 0, 2, 3, 2 }) |score| players.add(score, 1);
        /// // `prefix(3)` adds the counts of scores 0, 1 and 2.
        /// const below = players.prefix(3);
        /// std.debug.assert(below == 3);
        /// ```
        pub fn prefix(
            /// The tree.
            fenwick: Self,
            /// The number of values to add, from the start. At most the number of values.
            end: usize,
        ) T {
            debug.assert(end <= fenwick.tree.len, "end is {d} and the length is {d}", .{ end, fenwick.tree.len });

            var result: T = 0;
            var at = end;
            while (at > 0) : (at &= at - 1) result += fenwick.tree[at - 1];

            return result;
        }

        /// Returns the sum of the values from `start` up to, but not including, `end`.
        ///
        /// Stops the program if `start` is larger than `end`. It also stops the program if
        /// `end` is larger than the number of values.
        ///
        /// ```zig
        /// // Find the rain in one part of a week, from the amount for each day.
        /// var buffer: [7]u32 = undefined;
        /// const rain_mm: stdx.math.Fenwick(u32) = .init(&buffer);
        /// for ([_]u32{ 0, 4, 9, 0, 2, 0, 7 }, 0..) |amount, day| rain_mm.add(day, amount);
        /// // Days 1 to 4: `start` is 1, and `end` is the day after the last one.
        /// const total = rain_mm.range(1, 5);
        /// std.debug.assert(total == 15);
        /// ```
        pub fn range(
            /// The tree.
            fenwick: Self,
            /// The first index. It must not be larger than `end`.
            start: usize,
            /// The index after the last one.
            end: usize,
        ) T {
            debug.assert(start <= end, "start {d} is after end {d}", .{ start, end });

            return fenwick.prefix(end) - fenwick.prefix(start);
        }
    };
}

/// Maps a hash to an index with a multiplication, which is faster than a division.
/// It uses the high bits of the hash, so the hash must have random high bits.
///
/// Returns a number from 0 to `len - 1`, or 0 when `len` is 0.
///
/// ```zig
/// // Select 1 of 3 workers for a hash, without the slow `%` operator.
/// const hash: u64 = 0xC000_0000_0000_0000; // 3/4 of the largest u64
/// // The result is the hash, scaled to the range 0 to 2.
/// const worker = stdx.math.reduce(hash, 3);
/// std.debug.assert(worker == 2);
/// ```
pub fn reduce(
    /// A hash value, as from `std.hash.Wyhash`.
    hash: u64,
    /// The number of possible results, such as the number of shards.
    len: u64,
) u64 {
    return @intCast(std.math.mulWide(u64, hash, len) >> 64);
}

/// Makes a float sum that keeps the digits that each addition loses (the method
/// of Neumaier). Use it for long totals.
///
/// Returns the type.
///
/// ```zig
/// var sum: stdx.math.CompensatedSum(f64) = .{};
/// for ([_]f64{ 1, 1e100, 1, -1e100 }) |value| sum.add(value);
/// // sum.total() is 2
/// ```
pub fn CompensatedSum(
    /// A float type.
    comptime T: type,
) type {
    return struct {
        const Self = @This();

        /// The sum without the lost digits.
        sum: T = 0,
        /// The digits that the additions lost.
        lost: T = 0,

        /// Adds one value.
        ///
        /// ```zig
        /// // Add many small payments to a large balance without a loss of digits.
        /// var balance: stdx.math.CompensatedSum(f32) = .{ .sum = 16_777_216 };
        /// // A plain `f32` cannot add 1 to this number: each result rounds back down.
        /// for (0..4) |_| balance.add(1);
        /// // The sum keeps the lost digits, so the total is correct.
        /// std.debug.assert(balance.total() == 16_777_220);
        /// ```
        pub fn add(
            /// The sum to change.
            compensated: *Self,
            /// The value to add.
            value: T,
        ) void {
            const next = compensated.sum + value;
            compensated.lost += if (@abs(compensated.sum) >= @abs(value))
                (compensated.sum - next) + value
            else
                (value - next) + compensated.sum;
            compensated.sum = next;
        }

        /// Returns the sum, with the lost digits added back.
        ///
        /// ```zig
        /// // Calculate the mean of readings that have very different sizes.
        /// const readings = [_]f64{ 1e16, 3, -1e16, 1 };
        /// var sum: stdx.math.CompensatedSum(f64) = .{};
        /// for (readings) |reading| sum.add(reading);
        /// // Read `total`, not the `sum` field: `total` adds the lost digits back.
        /// const mean = sum.total() / readings.len;
        /// std.debug.assert(mean == 1);
        /// ```
        pub fn total(
            /// The sum to read.
            compensated: Self,
        ) T {
            return compensated.sum + compensated.lost;
        }
    };
}

/// Finds where `x` is between two numbers. It is the reverse of `std.math.lerp`.
///
/// Returns 0 at `start` and 1 at `end`. Outside the range, the result is below 0
/// or above 1. Stops the program if `start` is equal to `end`.
///
/// ```zig
/// // A slider goes from 20 to 30 degrees. Where is 25 on it?
/// const position = stdx.math.inverseLerp(f32, 20, 30, 25);
/// std.debug.assert(position == 0.5); // 0 is the start, 1 is the end
/// // A value outside the range gives a result outside 0 to 1.
/// std.debug.assert(stdx.math.inverseLerp(f32, 20, 30, 40) == 2);
/// ```
pub fn inverseLerp(
    /// A float type.
    comptime T: type,
    /// The value that gives 0.
    start: T,
    /// The value that gives 1. It must differ from `start`.
    end: T,
    /// The value to place.
    x: T,
) T {
    debug.assert(start != end, "start and end are both {d}", .{start});

    return (x - start) / (end - start);
}

/// Moves a number from one range to another range.
///
/// Returns the number in the range `to` that is at the same place as `x` in
/// `from`. It does not limit the result to the range. Stops the program if the two
/// numbers of `from` are equal.
///
/// ```zig
/// // Change a sensor reading from 0..1023 into a voltage from 0..5.
/// const reading: f64 = 511.5;
/// // The ranges are pairs of start and end.
/// const volts = stdx.math.remap(f64, reading, .{ 0, 1023 }, .{ 0, 5 });
/// std.debug.assert(volts == 2.5);
/// ```
pub fn remap(
    /// A float type.
    comptime T: type,
    /// The value to move.
    x: T,
    /// The start and end of the range of `x`. They must differ.
    from: [2]T,
    /// The start and end of the range of the result.
    to: [2]T,
) T {
    return std.math.lerp(to[0], to[1], inverseLerp(T, from[0], from[1], x));
}

/// Gives a smooth change from 0 to 1, for example for an animation.
///
/// Returns 0 up to `start`, 1 from `end`, and a smooth curve between them. Stops the
/// program if `start` is equal to `end`.
///
/// ```zig
/// // Fade a menu in between second 1 and second 3, with a soft start and end.
/// const half = stdx.math.smoothstep(f32, 1, 3, 2);
/// std.debug.assert(half == 0.5); // the middle of the time
/// // Before the start it is 0, and after the end it is 1.
/// std.debug.assert(stdx.math.smoothstep(f32, 1, 3, 0) == 0);
/// std.debug.assert(stdx.math.smoothstep(f32, 1, 3, 9) == 1);
/// ```
pub fn smoothstep(
    /// A float type.
    comptime T: type,
    /// Where the curve leaves 0.
    start: T,
    /// Where the curve reaches 1. It must differ from `start`.
    end: T,
    /// The position, such as a time.
    x: T,
) T {
    const t = std.math.clamp(inverseLerp(T, start, end, x), 0, 1);

    return t * t * (3 - 2 * t);
}

/// Makes a fixed-point number type: a whole number in which some low bits are a
/// fraction. The same input gives the same result on each target.
///
/// Returns the type. `mul` and `div` round towards zero. The build fails if `Int` is not
/// signed, or if `fraction_bits` is not less than the bits of `Int` minus 1.
///
/// ```zig
/// const Money = stdx.math.Fixed(i64, 16);
/// const price: Money = try .fromFloat(2.5);
/// const total = try price.mul(try .fromInt(3));
/// // total.toFloat() is 7.5
/// ```
pub fn Fixed(
    /// A signed whole number type that stores the value.
    comptime Int: type,
    /// The number of bits after the point. Less than the bits of `Int` minus 1.
    comptime fraction_bits: u7,
) type {
    const info = @typeInfo(Int).int;
    comptime assert(info.signedness == .signed and fraction_bits < info.bits - 1);
    const Wide = @Int(.signed, info.bits * 2);
    const one: comptime_int = 1 << fraction_bits;

    return struct {
        const Self = @This();

        /// The value times `2^fraction_bits`.
        raw: Int,

        /// Converts a whole number.
        ///
        /// Returns the fixed-point number.
        ///
        /// Errors:
        /// - `error.Overflow`: `value` is too large for the type.
        ///
        /// ```zig
        /// // Turn a whole number of coins into a fixed-point amount of money.
        /// const Money = stdx.math.Fixed(i32, 8);
        /// const coins = try Money.fromInt(3);
        /// // The value is stored as 3 * 256, because 8 bits hold the fraction.
        /// std.debug.assert(coins.raw == 768);
        /// // 8 bits of the 32 are for the fraction, so very large numbers do not fit.
        /// std.debug.assert(Money.fromInt(10_000_000) == error.Overflow);
        /// ```
        pub fn fromInt(
            /// The whole number.
            value: Int,
        ) error{
            /// The result does not fit in the type.
            Overflow,
        }!Self {
            return narrow(@as(Wide, value) * one);
        }

        /// Converts a float, rounded to the nearest step.
        ///
        /// Returns the fixed-point number.
        ///
        /// Errors:
        /// - `error.Overflow`: `value` is out of range, or NaN.
        ///
        /// ```zig
        /// // Read a speed from a settings file, then use it in a game that must repeat exactly.
        /// const Speed = stdx.math.Fixed(i32, 8);
        /// const setting: f64 = 1.3;
        /// const speed = try Speed.fromFloat(setting);
        /// // The nearest step of 1/256 is 333/256.
        /// std.debug.assert(speed.raw == 333);
        /// // A value that is not a number gives an error.
        /// std.debug.assert(Speed.fromFloat(std.math.nan(f64)) == error.Overflow);
        /// ```
        pub fn fromFloat(
            /// The float.
            value: f64,
        ) error{
            /// The float does not fit in the type, or is not a number.
            Overflow,
        }!Self {
            const scaled = @round(value * one);
            const limit = std.math.pow(f64, 2, info.bits - 1);
            // NaN fails both comparisons.
            if (!(scaled >= -limit and scaled < limit)) return error.Overflow;

            return .{ .raw = @intFromFloat(scaled) };
        }

        /// Returns the value as a float. A large `Int` can lose digits.
        ///
        /// ```zig
        /// // Show a fixed-point temperature to a user.
        /// const Degrees = stdx.math.Fixed(i16, 8);
        /// // A sensor sends the raw number. 5504 steps of 1/256 are 21.5 degrees.
        /// const reading: Degrees = .{ .raw = 5504 };
        /// // Convert only for output. Keep the fixed-point value for calculations.
        /// const shown = reading.toFloat();
        /// std.debug.assert(shown == 21.5);
        /// ```
        pub fn toFloat(
            /// The number to convert.
            fixed: Self,
        ) f64 {
            return @as(f64, @floatFromInt(fixed.raw)) / one;
        }

        /// Adds two numbers. Returns a plus b.
        ///
        /// Errors:
        /// - `error.Overflow`: the result does not fit in the type.
        ///
        /// ```zig
        /// // Find the total of a shopping cart.
        /// const Money = stdx.math.Fixed(i32, 8);
        /// var total: Money = .{ .raw = 0 };
        /// for ([_]f64{ 2.5, 0.75, 4 }) |price| {
        ///     // Each addition reports an overflow, so the total cannot wrap to a wrong value.
        ///     total = try total.add(try .fromFloat(price));
        /// }
        /// std.debug.assert(total.toFloat() == 7.25);
        /// ```
        pub fn add(
            /// The first number.
            a: Self,
            /// The second number.
            b: Self,
        ) error{
            /// The result does not fit in the type.
            Overflow,
        }!Self {
            return .{ .raw = try std.math.add(Int, a.raw, b.raw) };
        }

        /// Subtracts `b` from `a`. Returns a minus b.
        ///
        /// Errors:
        /// - `error.Overflow`: the result does not fit in the type.
        ///
        /// ```zig
        /// // How much change does a customer get?
        /// const Money = stdx.math.Fixed(i32, 8);
        /// const paid: Money = try .fromInt(20);
        /// const cost: Money = try .fromFloat(12.75);
        /// // The order is important: this is `paid - cost`.
        /// const change = try paid.sub(cost);
        /// std.debug.assert(change.toFloat() == 7.25);
        /// ```
        pub fn sub(
            /// The first number.
            a: Self,
            /// The second number.
            b: Self,
        ) error{
            /// The result does not fit in the type.
            Overflow,
        }!Self {
            return .{ .raw = try std.math.sub(Int, a.raw, b.raw) };
        }

        /// Multiplies two numbers. Returns the product.
        ///
        /// Errors:
        /// - `error.Overflow`: the result does not fit in the type.
        ///
        /// ```zig
        /// // Add a tax of 25 percent to a price.
        /// const Money = stdx.math.Fixed(i32, 8);
        /// const price: Money = try .fromInt(10);
        /// const rate: Money = try .fromFloat(1.25);
        /// // The product uses a wider type inside. Only a result that is too large fails.
        /// const with_tax = try price.mul(rate);
        /// std.debug.assert(with_tax.toFloat() == 12.5);
        /// ```
        pub fn mul(
            /// The first number.
            a: Self,
            /// The second number.
            b: Self,
        ) error{
            /// The result does not fit in the type.
            Overflow,
        }!Self {
            return narrow(@divTrunc(@as(Wide, a.raw) * b.raw, one));
        }

        /// Divides `a` by `b`. Returns the quotient.
        ///
        /// Errors:
        /// - `error.DivisionByZero`: `b` is 0.
        /// - `error.Overflow`: the result does not fit in the type.
        ///
        /// ```zig
        /// // Four friends share a bill.
        /// const Money = stdx.math.Fixed(i32, 8);
        /// const bill: Money = try .fromInt(50);
        /// const share = try bill.div(try .fromInt(4));
        /// std.debug.assert(share.toFloat() == 12.5);
        /// // A group of no people gives an error, not a stop of the program.
        /// std.debug.assert(bill.div(try .fromInt(0)) == error.DivisionByZero);
        /// ```
        pub fn div(
            /// The number to divide.
            a: Self,
            /// The divisor.
            b: Self,
        ) DivisionError!Self {
            if (b.raw == 0) return error.DivisionByZero;

            return narrow(@divTrunc(@as(Wide, a.raw) * one, b.raw));
        }

        /// Stores a result of a wider type back in the fixed point number.
        ///
        /// Returns the number.
        ///
        /// Errors:
        /// - `error.Overflow`: the value does not fit in the type.
        fn narrow(
            /// The raw value, with the fraction bits in it.
            wide: Wide,
        ) error{
            /// The result does not fit in the type.
            Overflow,
        }!Self {
            return .{ .raw = std.math.cast(Int, wide) orelse return error.Overflow };
        }
    };
}

/// Returns `base` to the power of `exponent`, modulo `modulus`. It cannot overflow.
///
/// Stops the program if `modulus` is 0.
///
/// ```zig
/// // The last three digits of 7 to the power of 100.
/// // The full number does not fit in any integer type, so reduce at each step.
/// const digits = stdx.math.powMod(7, 100, 1000);
/// std.debug.assert(digits == 1);
/// ```
pub fn powMod(
    /// The number to multiply.
    base: u64,
    /// The number of times.
    exponent: u64,
    /// The result is less than this. It must not be 0.
    modulus: u64,
) u64 {
    debug.assert(modulus != 0, "modulus is 0", .{});

    var result: u64 = 1 % modulus;
    var square = base % modulus;
    var rest = exponent;
    while (rest != 0) : (rest >>= 1) {
        if (rest & 1 == 1) result = mulMod(result, square, modulus);
        square = mulMod(square, square, modulus);
    }

    return result;
}

/// Multiplies two numbers, modulo `modulus`. The product has 128 bits for a short
/// time, so it cannot overflow.
///
/// Returns the remainder, which is less than `modulus`.
fn mulMod(
    /// The first factor.
    a: u64,
    /// The second factor.
    b: u64,
    /// The divisor. It must not be 0.
    modulus: u64,
) u64 {
    return @intCast(std.math.mulWide(u64, a, b) % modulus);
}

/// Finds the number `x` for which `value * x` is 1 modulo `modulus`.
///
/// Returns `x`, or `null` when there is none, because the two numbers have a common
/// factor. Stops the program if `modulus` is not larger than 1.
///
/// ```zig
/// // Modular arithmetic has no `/`. To divide by 3 modulo 11, multiply by the
/// // inverse of 3: the number that gives 1 when you multiply it by 3.
/// const inverse = stdx.math.inverseMod(3, 11).?;
/// std.debug.assert(inverse == 4); // 3 * 4 = 12, and 12 mod 11 is 1
/// // There is no inverse when the two numbers share a factor.
/// std.debug.assert(stdx.math.inverseMod(6, 9) == null);
/// ```
pub fn inverseMod(
    /// The number to invert.
    value: u64,
    /// Must be larger than 1.
    modulus: u64,
) ?u64 {
    debug.assert(modulus > 1, "modulus is {d}, not larger than 1", .{modulus});

    var remainder: [2]i128 = .{ modulus, value % modulus };
    var factor: [2]i128 = .{ 0, 1 };
    while (remainder[1] != 0) {
        const quotient = @divTrunc(remainder[0], remainder[1]);
        // Separate names: an array literal must not read the array that it replaces.
        const next_remainder = remainder[0] - quotient * remainder[1];
        const next_factor = factor[0] - quotient * factor[1];
        remainder[0] = remainder[1];
        remainder[1] = next_remainder;
        factor[0] = factor[1];
        factor[1] = next_factor;
    }
    if (remainder[0] != 1) return null;

    return @intCast(@mod(factor[0], modulus));
}

/// Mixes the bits of two numbers into one number (a Morton code). Positions that
/// are near are often near in the sorted order.
///
/// Returns the code. `x` has the lowest bit.
///
/// ```zig
/// // Give each cell of a 2D grid one index. Cells that are near each other in the
/// // grid mostly have indexes that are near each other, which helps the cache.
/// const index = stdx.math.mortonEncode2(3, 5); // x, y
/// // The bits of x and y take turns: x = 011, y = 101.
/// std.debug.assert(index == 0b100111);
/// ```
pub fn mortonEncode2(
    /// The first coordinate.
    x: u32,
    /// The second coordinate.
    y: u32,
) u64 {
    return spread2(x) | (spread2(y) << 1);
}

/// Reverses `mortonEncode2`. Returns `x` and `y`, in that order.
///
/// ```zig
/// // Get the cell back from its index.
/// const index = stdx.math.mortonEncode2(3, 5);
/// const cell = stdx.math.mortonDecode2(index);
/// std.debug.assert(cell[0] == 3 and cell[1] == 5); // x, then y
/// ```
pub fn mortonDecode2(
    /// A code from `mortonEncode2`.
    code: u64,
) [2]u32 {
    return .{ gather2(code), gather2(code >> 1) };
}

/// Mixes the bits of three coordinates into one number. Returns the code.
///
/// ```zig
/// // Give each cell of a 3D grid, such as a block of voxels, one index.
/// const index = stdx.math.mortonEncode3(1, 0, 1); // x, y, z
/// // One bit for each axis, with x in the lowest place.
/// std.debug.assert(index == 0b101);
/// ```
pub fn mortonEncode3(
    /// The first coordinate.
    x: u21,
    /// The second coordinate.
    y: u21,
    /// The third coordinate.
    z: u21,
) u63 {
    return @intCast(spread3(x) | (spread3(y) << 1) | (spread3(z) << 2));
}

/// Reverses `mortonEncode3`. Returns `x`, `y` and `z`, in that order.
///
/// ```zig
/// // Get the voxel back from its index.
/// const index = stdx.math.mortonEncode3(7, 2, 9);
/// const voxel = stdx.math.mortonDecode3(index);
/// std.debug.assert(voxel[0] == 7 and voxel[1] == 2 and voxel[2] == 9);
/// ```
pub fn mortonDecode3(
    /// A code from `mortonEncode3`.
    code: u63,
) [3]u21 {
    return .{ gather3(code), gather3(code >> 1), gather3(code >> 2) };
}

/// Puts one zero bit after each bit, so `0b111` becomes `0b10101`. The bits of a
/// second number then fit in the gaps, which makes a Morton code.
///
/// Returns the bits with their gaps.
fn spread2(
    /// The number to spread.
    value: u32,
) u64 {
    var x: u64 = value;
    x = (x | (x << 16)) & 0x0000ffff0000ffff;
    x = (x | (x << 8)) & 0x00ff00ff00ff00ff;
    x = (x | (x << 4)) & 0x0f0f0f0f0f0f0f0f;
    x = (x | (x << 2)) & 0x3333333333333333;

    return (x | (x << 1)) & 0x5555555555555555;
}

/// The reverse of `spread2`: it takes each second bit, from the lowest one, and
/// closes the gaps. `0b10101` becomes `0b111`.
///
/// Returns the number.
fn gather2(
    /// A Morton code, moved so that the wanted number starts at bit 0.
    code: u64,
) u32 {
    var x = code & 0x5555555555555555;
    x = (x | (x >> 1)) & 0x3333333333333333;
    x = (x | (x >> 2)) & 0x0f0f0f0f0f0f0f0f;
    x = (x | (x >> 4)) & 0x00ff00ff00ff00ff;
    x = (x | (x >> 8)) & 0x0000ffff0000ffff;

    return @truncate(x | (x >> 16));
}

/// Puts two zero bits after each bit, so `0b11` becomes `0b1001`. The bits of two
/// more numbers then fit in the gaps, for a 3D Morton code.
///
/// Returns the bits with their gaps.
fn spread3(
    /// The number to spread.
    value: u21,
) u64 {
    var x: u64 = value;
    x = (x | (x << 32)) & 0x001f00000000ffff;
    x = (x | (x << 16)) & 0x001f0000ff0000ff;
    x = (x | (x << 8)) & 0x100f00f00f00f00f;
    x = (x | (x << 4)) & 0x10c30c30c30c30c3;

    return (x | (x << 2)) & 0x1249249249249249;
}

/// The reverse of `spread3`: it takes each third bit, from the lowest one, and
/// closes the gaps. `0b1001` becomes `0b11`.
///
/// Returns the number.
fn gather3(
    /// A Morton code, moved so that the wanted number starts at bit 0.
    code: u63,
) u21 {
    var x: u64 = code & 0x1249249249249249;
    x = (x | (x >> 2)) & 0x10c30c30c30c30c3;
    x = (x | (x >> 4)) & 0x100f00f00f00f00f;
    x = (x | (x >> 8)) & 0x001f0000ff0000ff;
    x = (x | (x >> 16)) & 0x001f00000000ffff;

    return @truncate(x | (x >> 32));
}

/// Finds where a function is zero between two points. It halves the range again
/// and again. The function must be continuous.
///
/// Returns a position near the zero.
///
/// Errors:
/// - `error.NoSignChange`: the function has the same sign at `low` and `high`.
///
/// ```zig
/// // Find the square root of 9: the `x` where `x * x - 9` is zero.
/// const curve = struct {
///     // The first argument is your context. Here it is the number to take the
///     // root of. It lets one function serve many problems.
///     fn value(target: f64, x: f64) f64 {
///         return x * x - target;
///     }
/// };
/// // At x = 0 the value is -9, and at x = 10 it is 91. The signs differ, so a zero
/// // is between them. `bisect` halves this range until it is 1e-12 wide.
/// const root = try stdx.math.bisect(@as(f64, 9), curve.value, 0, 10, 1e-12);
/// std.debug.assert(@abs(root - 3) < 1e-9);
/// // From 4 to 10 the value is always positive, so there is nothing to find.
/// const none = stdx.math.bisect(@as(f64, 9), curve.value, 4, 10, 1e-12);
/// std.debug.assert(none == error.NoSignChange);
/// ```
pub fn bisect(
    /// A value that goes to each call of `function`.
    context: anytype,
    /// The function. It takes `context` and a position.
    comptime function: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The position.
        f64,
    ) f64,
    /// The start of the range.
    low: f64,
    /// The end of the range.
    high: f64,
    /// It stops when the range is this small. Use a value of 0 or more.
    tolerance: f64,
) error{
    /// The function has the same sign at `low` and `high`.
    NoSignChange,
}!f64 {
    var start = low;
    var end = high;
    const at_start = function(context, start);
    if (at_start == 0) return start;
    if (function(context, end) == 0) return end;
    if ((at_start > 0) == (function(context, end) > 0)) return error.NoSignChange;

    // 2,100 halvings take the widest `f64` range down to one step.
    for (0..2100) |_| {
        const middle = start / 2 + end / 2;
        const found = function(context, middle);
        if (found == 0 or @abs(end - start) <= tolerance) return middle;
        if ((found > 0) == (at_start > 0)) start = middle else end = middle;
    }

    return start / 2 + end / 2;
}

/// Finds where a function is zero, from a first guess (the method of Newton). It is
/// faster than `bisect`, but a bad guess can fail.
///
/// Returns a position near the zero.
///
/// Errors:
/// - `error.NoConvergence`: no result after 100 steps, or a step is not finite.
///
/// ```zig
/// // Find the square root of 9 with fewer steps than `bisect`.
/// const curve = struct {
///     fn value(target: f64, x: f64) f64 {
///         return x * x - target;
///     }
///     // Newton's method also needs the slope of the curve, its derivative.
///     fn slope(_: f64, x: f64) f64 {
///         return 2 * x;
///     }
/// };
/// // Start with a guess of 1. Each step follows the slope towards zero.
/// const root = try stdx.math.newton(@as(f64, 9), curve.value, curve.slope, 1, 1e-12);
/// std.debug.assert(@abs(root - 3) < 1e-9);
/// ```
pub fn newton(
    /// A value that goes to each call.
    context: anytype,
    /// The function to solve.
    comptime function: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The position.
        f64,
    ) f64,
    /// The slope of `function`.
    comptime derivative: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The position.
        f64,
    ) f64,
    /// Where to start.
    guess: f64,
    /// It stops when a step is this small.
    tolerance: f64,
) error{
    /// No small step came in 100 steps, or a step was not finite.
    NoConvergence,
}!f64 {
    var x = guess;
    for (0..100) |_| {
        const step = function(context, x) / derivative(context, x);
        if (!std.math.isFinite(step)) break;
        x -= step;
        if (@abs(step) <= tolerance) return x;
    }

    return error.NoConvergence;
}

/// Calculates the area below samples that have equal spaces (the trapezoid rule).
///
/// Returns the area, or 0 for fewer than 2 samples.
///
/// ```zig
/// // A meter reads the power of a device each 2 seconds.
/// const watts = [_]f64{ 10, 20, 20, 10 };
/// // The area below the readings is the energy. It joins them with straight lines.
/// const joules = stdx.math.integrateSamples(&watts, 2);
/// std.debug.assert(joules == 100); // 30 + 40 + 30
/// ```
pub fn integrateSamples(
    /// The values, in order.
    samples: []const f64,
    /// The space between two samples, such as seconds.
    step: f64,
) f64 {
    if (samples.len < 2) return 0;

    var total: CompensatedSum(f64) = .{ .sum = (samples[0] + samples[samples.len - 1]) / 2 };
    for (samples[1 .. samples.len - 1]) |sample| total.add(sample);

    return total.total() * step;
}

/// Calculates the area below a function (the rule of Simpson).
///
/// Returns the area. More intervals give a smaller error. Stops the program if
/// `interval_count` is 0 or odd.
///
/// ```zig
/// // The area below `x * x` from 0 to 3. The exact answer is 9.
/// const curve = struct {
///     // The context is not necessary here, so the function ignores it.
///     fn value(_: void, x: f64) f64 {
///         return x * x;
///     }
/// };
/// // More intervals give a better result. Simpson's rule is exact for this curve.
/// const area = stdx.math.integrate({}, curve.value, 0, 3, 2);
/// std.debug.assert(@abs(area - 9) < 1e-12);
/// ```
pub fn integrate(
    /// A value that goes to each call.
    context: anytype,
    /// The function.
    comptime function: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The position.
        f64,
    ) f64,
    /// The start of the range.
    low: f64,
    /// The end of the range.
    high: f64,
    /// The number of parts. It must be even and not 0.
    interval_count: usize,
) f64 {
    debug.assert(interval_count > 0 and interval_count % 2 == 0, "interval_count is {d}, not even and above 0", .{interval_count});

    const step = (high - low) / @as(f64, @floatFromInt(interval_count));
    var total: CompensatedSum(f64) = .{ .sum = function(context, low) + function(context, high) };
    for (1..interval_count) |index| {
        const weight: f64 = if (index % 2 == 1) 4 else 2;
        total.add(weight * function(context, low + step * @as(f64, @floatFromInt(index))));
    }

    return total.total() * step / 3;
}

/// Changes samples to frequencies, in place (a fast Fourier transform). Item `k` of
/// the result is for `k` cycles in the whole input.
///
/// The result replaces the samples.
///
/// Errors:
/// - `error.InvalidLength`: the length is 0 or not a power of two.
///
/// ```zig
/// // Which frequency is in a signal?
/// const Complex = std.math.Complex(f64);
/// // 8 samples of a wave that makes 2 full cycles. The length is a power of two.
/// var signal: [8]Complex = undefined;
/// for (&signal, [_]f64{ 1, 0, -1, 0, 1, 0, -1, 0 }) |*sample, value| {
///     sample.* = .init(value, 0);
/// }
/// try stdx.math.fft(&signal);
/// // Item k tells how much of the signal makes k cycles. Item 2 is large.
/// std.debug.assert(@abs(signal[2].magnitude() - 4) < 1e-9);
/// std.debug.assert(signal[1].magnitude() < 1e-9);
/// ```
pub fn fft(
    /// The samples. The function changes them.
    samples: []Complex,
) error{
    /// The number of samples is 0 or not a power of two.
    InvalidLength,
}!void {
    if (samples.len == 0 or !std.math.isPowerOfTwo(samples.len)) {
        return error.InvalidLength;
    }
    reorder(samples);

    var half: usize = 1;
    while (half < samples.len) : (half *= 2) {
        const angle = -std.math.pi / @as(f64, @floatFromInt(half));

        for (0..half) |offset| {
            const turn = angle * @as(f64, @floatFromInt(offset));
            const twiddle: Complex = .init(@cos(turn), @sin(turn));

            var index = offset;
            while (index < samples.len) : (index += 2 * half) {
                const even = samples[index];
                const odd = samples[index + half].mul(twiddle);
                samples[index] = even.add(odd);
                samples[index + half] = even.sub(odd);
            }
        }
    }
}

/// Changes frequencies back to samples, in place. It reverses `fft`.
///
/// Errors:
/// - `error.InvalidLength`: the length is 0 or not a power of two.
///
/// ```zig
/// // Change a signal to frequencies and back.
/// const Complex = std.math.Complex(f64);
/// var data = [_]Complex{ .init(1, 0), .init(2, 0), .init(3, 0), .init(4, 0) };
/// try stdx.math.fft(&data);
/// // Item 0 is now the sum of the samples. You can change frequencies here.
/// std.debug.assert(data[0].re == 10);
/// try stdx.math.inverseFft(&data);
/// // The samples are back, with a small rounding error.
/// std.debug.assert(@abs(data[1].re - 2) < 1e-12);
/// ```
pub fn inverseFft(
    /// The frequencies. The function changes them.
    samples: []Complex,
) error{
    /// The number of samples is 0 or not a power of two.
    InvalidLength,
}!void {
    // Before the first change, so that an error leaves the input as it was. `fft`
    // then cannot fail.
    if (samples.len == 0 or !std.math.isPowerOfTwo(samples.len)) return error.InvalidLength;
    for (samples) |*sample| sample.im = -sample.im;
    try fft(samples);

    const len: f64 = @floatFromInt(samples.len);
    for (samples) |*sample| sample.* = .init(sample.re / len, -sample.im / len);
}

/// Puts each item at the index that has its bits in the reverse order, the first
/// step of `fft`. With 8 items, the item at index 1 (`001`) moves to 4 (`100`).
///
/// Changes the slice in place.
fn reorder(
    /// The items to reorder. The length is a power of two.
    samples: []Complex,
) void {
    var reversed: usize = 0;
    for (1..samples.len) |index| {
        var bit = samples.len >> 1;
        while (reversed & bit != 0) : (bit >>= 1) reversed ^= bit;
        reversed |= bit;

        if (index < reversed) std.mem.swap(Complex, &samples[index], &samples[reversed]);
    }
}
