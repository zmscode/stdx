//! Calculations, statistics, matrices and geometry that `std` does not have.
//!
//! Use it for work that needs more than `std.math`, such as percentiles of a
//! latency, a sum that loses less precision, or a rectangle on a screen.
//!
//! The main declarations:
//! - Statistics: `Summary` and `Histogram` for measurements. `RateCounter`,
//!   `TopK`, `HyperLogLog` and `CountMin` for streams.
//! - Calculations: `mulDiv`, `select`, `Fenwick`, `Fixed`, `isPrime`, `fft`.
//! - Graphics: `Matrix`, `Quaternion` and `Geometry`.
//!
//! ```zig
//! var latency: stdx.math.Histogram(5) = .{};
//! latency.add(1200); // nanoseconds
//! const p99 = latency.percentile(99);
//!
//! const percent = try stdx.math.mulDiv(u64, done, 100, total, .down);
//! ```
//!
//! Limits:
//! - No function allocates, and no type has a lock. With many threads, give each
//!   thread its own value and then merge them.
//! - For `clamp`, `lerp`, `sqrt` and sorting, use `std`.
//! - There is no span timer for tracing. It can fit `stdx.time` better.

const std = @import("std");
const assert = std.debug.assert;
const Complex = std.math.Complex(f64);

const stats = @import("stats.zig");
const linear = @import("linear.zig");
const geometry = @import("geometry.zig");

pub const Summary = stats.Summary;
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

pub const Geometry = geometry.Geometry;
pub const GeometryOptions = geometry.Options;

pub const Matrix = linear.Matrix;
pub const Quaternion = linear.Quaternion;
pub const dot = linear.dot;
pub const cross = linear.cross;
pub const length = linear.length;
pub const normalize = linear.normalize;

/// How `mulDiv` rounds a result that is not a whole number.
///
/// ```zig
/// const pages = try stdx.math.mulDiv(u64, bytes, 1, 4096, .up);
/// ```
pub const Rounding = enum {
    /// Toward zero.
    down,
    /// Away from zero.
    up,
    /// To the nearer whole number. A half goes up.
    nearest,
};

/// The errors of a division.
///
/// ```zig
/// const share = stdx.math.mulDiv(u64, a, b, c, .down) catch |err| switch (err) {
///     error.Overflow => std.math.maxInt(u64),
///     error.DivisionByZero => 0,
/// };
/// ```
pub const DivisionError = error{
    /// The result does not fit in the type.
    Overflow,
    /// The divisor is 0.
    DivisionByZero,
};

/// Calculates `value * numerator / denominator` for unsigned numbers. The product
/// in the middle cannot overflow.
///
/// Returns the quotient, rounded as `rounding` tells.
///
/// Errors:
/// - `error.DivisionByZero`: `denominator` is 0.
/// - `error.Overflow`: the result does not fit in `T`.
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

test mulDiv {
    try std.testing.expectEqual(33, try mulDiv(u64, 100, 1, 3, .down));
    try std.testing.expectEqual(34, try mulDiv(u64, 100, 1, 3, .up));
}

/// Finds the value that would be at `rank` after a sort, without a full sort
/// (quickselect). The usual time is linear, and it is never quadratic.
///
/// Returns that value. It also changes the order of `items`.
pub fn select(
    /// A type that `<` can compare.
    comptime T: type,
    /// The values. They must not contain NaN, because NaN has no order.
    items: []T,
    /// 0 for the smallest value. It must be less than `items.len`.
    rank: usize,
) T {
    assert(rank < items.len);

    var random: std.Random.DefaultPrng = .init(items.len);
    var start: usize = 0;
    var end: usize = items.len;

    for (0..2 * (std.math.log2(items.len) + 1)) |_| {
        const pivot = items[random.random().intRangeLessThan(usize, start, end)];
        const equal = partition(T, items[start..end], pivot);

        if (rank < start + equal.start) {
            end = start + equal.start;
        } else if (rank >= start + equal.end) {
            start += equal.end;
        } else {
            return pivot;
        }
    }
    std.mem.sort(T, items[start..end], {}, std.sort.asc(T));

    return items[rank];
}

test select {
    var latencies = [_]u32{ 30, 10, 50, 20, 40 };
    try std.testing.expectEqual(30, select(u32, &latencies, 2)); // the median
}

/// Puts the items below the pivot first and those above it last. Returns the
/// range of the items that are equal to it.
fn partition(comptime T: type, items: []T, pivot: T) struct { start: usize, end: usize } {
    var low: usize = 0;
    var index: usize = 0;
    var high: usize = items.len;

    while (index < high) {
        if (items[index] < pivot) {
            std.mem.swap(T, &items[low], &items[index]);
            low += 1;
            index += 1;
        } else if (items[index] > pivot) {
            high -= 1;
            std.mem.swap(T, &items[high], &items[index]);
        } else {
            index += 1;
        }
    }

    return .{ .start = low, .end = high };
}

/// Fills `sums[i]` with the sum of the first `i` values. Then the sum of
/// `values[a..b]` is `sums[b] - sums[a]`, with no loop.
///
/// Returns nothing. The result is in `sums`.
///
/// Errors:
/// - `error.Overflow`: a sum of whole numbers does not fit in `T`.
pub fn prefixSums(
    /// A whole number or float type.
    comptime T: type,
    /// The values to add.
    values: []const T,
    /// Receives the sums. It must be one longer than `values`. The caller owns it.
    sums: []T,
) error{Overflow}!void {
    assert(sums.len == values.len + 1);

    sums[0] = 0;
    for (values, sums[0..values.len], sums[1..]) |value, before, *after| {
        after.* = switch (@typeInfo(T)) {
            .float => before + value,
            // lint:allow switch_else: all other types are whole numbers here.
            else => try std.math.add(T, before, value),
        };
    }
}

test prefixSums {
    var sums: [4]u32 = undefined;
    try prefixSums(u32, &.{ 5, 1, 4 }, &sums);
    try std.testing.expectEqual(5, sums[3] - sums[1]);
}

/// Makes a type for sums of ranges of values that change (a Fenwick tree). Each
/// change and each sum takes logarithmic time.
///
/// Returns the type. The sums must fit in `T`.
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
        pub fn init(
            /// Memory of the caller, one item for each value.
            buffer: []T,
        ) Self {
            @memset(buffer, 0);

            return .{ .tree = buffer };
        }

        test init {
            var buffer: [3]i64 = undefined;
            const tree: Fenwick(i64) = .init(&buffer);
            try std.testing.expectEqual(0, tree.prefix(3));
        }

        /// Adds `delta` to one value. Returns nothing.
        pub fn add(
            /// The tree. The method writes to its buffer.
            fenwick: Self,
            /// The value to change. It must be less than the number of values.
            index: usize,
            /// The amount to add. It can be negative for a signed `T`.
            delta: T,
        ) void {
            assert(index < fenwick.tree.len);

            var at = index + 1;
            while (at <= fenwick.tree.len) : (at += at & (~at +% 1)) fenwick.tree[at - 1] += delta;
        }

        test add {
            var buffer: [3]i64 = undefined;
            const tree: Fenwick(i64) = .init(&buffer);
            tree.add(1, 7);
            tree.add(1, -2);
            try std.testing.expectEqual(5, tree.range(1, 2));
        }

        /// Returns the sum of the values before `end`.
        pub fn prefix(
            /// The tree.
            fenwick: Self,
            /// The number of values to add, from the start. At most the number of values.
            end: usize,
        ) T {
            assert(end <= fenwick.tree.len);

            var result: T = 0;
            var at = end;
            while (at > 0) : (at &= at - 1) result += fenwick.tree[at - 1];

            return result;
        }

        test prefix {
            var buffer: [3]u32 = undefined;
            const tree: Fenwick(u32) = .init(&buffer);
            tree.add(0, 4);
            tree.add(2, 1);
            try std.testing.expectEqual(4, tree.prefix(2));
        }

        /// Returns the sum of the values from `start` up to, but not including, `end`.
        pub fn range(
            /// The tree.
            fenwick: Self,
            /// The first index. It must not be larger than `end`.
            start: usize,
            /// The index after the last one.
            end: usize,
        ) T {
            assert(start <= end);

            return fenwick.prefix(end) - fenwick.prefix(start);
        }

        test range {
            var buffer: [3]u32 = undefined;
            const tree: Fenwick(u32) = .init(&buffer);
            tree.add(1, 3);
            tree.add(2, 4);
            try std.testing.expectEqual(7, tree.range(1, 3));
        }
    };
}

test Fenwick {
    var buffer: [4]u32 = undefined;
    const scores: Fenwick(u32) = .init(&buffer);
    scores.add(2, 10);
    try std.testing.expectEqual(10, scores.prefix(4));
}

/// Maps a hash to an index with a multiplication, which is faster than a division.
/// It uses the high bits of the hash, so the hash must have random high bits.
///
/// Returns a number from 0 to `len - 1`, or 0 when `len` is 0.
pub fn reduce(
    /// A hash value, as from `std.hash.Wyhash`.
    hash: u64,
    /// The number of possible results, such as the number of shards.
    len: u64,
) u64 {
    return @intCast(std.math.mulWide(u64, hash, len) >> 64);
}

test reduce {
    const hash = std.hash.Wyhash.hash(0, "user-42");
    try std.testing.expect(reduce(hash, 16) < 16);
}

/// Makes a float sum that keeps the digits that each addition loses (the method
/// of Neumaier). Use it for long totals.
///
/// Returns the type.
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

        /// Adds one value. Returns nothing.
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

        test add {
            var sum: CompensatedSum(f32) = .{};
            sum.add(0.5);
            try std.testing.expectEqual(0.5, sum.total());
        }

        /// Returns the sum, with the lost digits added back.
        pub fn total(
            /// The sum to read.
            compensated: Self,
        ) T {
            return compensated.sum + compensated.lost;
        }

        test total {
            var sum: CompensatedSum(f64) = .{};
            sum.add(2);
            sum.add(3);
            try std.testing.expectEqual(5, sum.total());
        }
    };
}

test CompensatedSum {
    var sum: CompensatedSum(f64) = .{};
    for ([_]f64{ 1, 1e100, 1, -1e100 }) |value| sum.add(value);
    try std.testing.expectEqual(2, sum.total());
}

/// Finds where `x` is between two numbers. It is the reverse of `std.math.lerp`.
///
/// Returns 0 at `start` and 1 at `end`. Outside the range, the result is below 0
/// or above 1.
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
    assert(start != end);

    return (x - start) / (end - start);
}

test inverseLerp {
    try std.testing.expectEqual(0.25, inverseLerp(f32, 0, 8, 2));
}

/// Moves a number from one range to another range.
///
/// Returns the number in the range `to` that is at the same place as `x` in
/// `from`. It does not limit the result to the range.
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

test remap {
    // A sensor value from 0 to 1023 as volts from 0 to 5.
    try std.testing.expectApproxEqAbs(2.5, remap(f64, 511.5, .{ 0, 1023 }, .{ 0, 5 }), 1e-9);
}

/// Gives a smooth change from 0 to 1, for example for an animation.
///
/// Returns 0 up to `start`, 1 from `end`, and a smooth curve between them.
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

test smoothstep {
    try std.testing.expectEqual(0.5, smoothstep(f32, 0, 10, 5));
    try std.testing.expectEqual(1, smoothstep(f32, 0, 10, 99));
}

/// Makes a fixed-point number type: a whole number in which some low bits are a
/// fraction. The same input gives the same result on each target.
///
/// Returns the type. `mul` and `div` round toward zero.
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
        pub fn fromInt(
            /// The whole number.
            value: Int,
        ) error{Overflow}!Self {
            return narrow(@as(Wide, value) * one);
        }

        test fromInt {
            const Q = Fixed(i16, 8);
            try std.testing.expectEqual(3 * 256, (try Q.fromInt(3)).raw);
            try std.testing.expectError(error.Overflow, Q.fromInt(200));
        }

        /// Converts a float, rounded to the nearest step.
        ///
        /// Returns the fixed-point number.
        ///
        /// Errors:
        /// - `error.Overflow`: `value` is out of range, or NaN.
        pub fn fromFloat(
            /// The float.
            value: f64,
        ) error{Overflow}!Self {
            const scaled = @round(value * one);
            const limit = std.math.pow(f64, 2, info.bits - 1);
            // NaN fails both comparisons.
            if (!(scaled >= -limit and scaled < limit)) return error.Overflow;

            return .{ .raw = @intFromFloat(scaled) };
        }

        test fromFloat {
            const Q = Fixed(i16, 8);
            try std.testing.expectEqual(384, (try Q.fromFloat(1.5)).raw);
        }

        /// Returns the value as a float. A large `Int` can lose digits.
        pub fn toFloat(
            /// The number to convert.
            fixed: Self,
        ) f64 {
            return @as(f64, @floatFromInt(fixed.raw)) / one;
        }

        test toFloat {
            const Q = Fixed(i16, 8);
            const half: Q = .{ .raw = 128 };
            try std.testing.expectEqual(0.5, half.toFloat());
        }

        /// Adds two numbers. Returns a plus b.
        ///
        /// Errors:
        /// - `error.Overflow`: the result does not fit in the type.
        pub fn add(
            /// The first number.
            a: Self,
            /// The second number.
            b: Self,
        ) error{Overflow}!Self {
            return .{ .raw = try std.math.add(Int, a.raw, b.raw) };
        }

        test add {
            const Q = Fixed(i32, 8);
            const left: Q = try .fromFloat(1.5);
            const right: Q = try .fromFloat(2);
            try std.testing.expectEqual(3.5, (try left.add(right)).toFloat());
        }

        /// Subtracts `b` from `a`. Returns a minus b.
        ///
        /// Errors:
        /// - `error.Overflow`: the result does not fit in the type.
        pub fn sub(
            /// The first number.
            a: Self,
            /// The second number.
            b: Self,
        ) error{Overflow}!Self {
            return .{ .raw = try std.math.sub(Int, a.raw, b.raw) };
        }

        test sub {
            const Q = Fixed(i32, 8);
            const left: Q = try .fromFloat(5);
            const right: Q = try .fromFloat(2);
            try std.testing.expectEqual(3, (try left.sub(right)).toFloat());
        }

        /// Multiplies two numbers. Returns the product.
        ///
        /// Errors:
        /// - `error.Overflow`: the result does not fit in the type.
        pub fn mul(
            /// The first number.
            a: Self,
            /// The second number.
            b: Self,
        ) error{Overflow}!Self {
            return narrow(@divTrunc(@as(Wide, a.raw) * b.raw, one));
        }

        test mul {
            const Q = Fixed(i32, 8);
            const left: Q = try .fromFloat(1.5);
            const right: Q = try .fromFloat(4);
            try std.testing.expectEqual(6, (try left.mul(right)).toFloat());
        }

        /// Divides `a` by `b`. Returns the quotient.
        ///
        /// Errors:
        /// - `error.DivisionByZero`: `b` is 0.
        /// - `error.Overflow`: the result does not fit in the type.
        pub fn div(
            /// The number to divide.
            a: Self,
            /// The divisor.
            b: Self,
        ) DivisionError!Self {
            if (b.raw == 0) return error.DivisionByZero;

            return narrow(@divTrunc(@as(Wide, a.raw) * one, b.raw));
        }

        test div {
            const Q = Fixed(i32, 8);
            const three: Q = try .fromInt(3);
            const two: Q = try .fromInt(2);
            try std.testing.expectEqual(1.5, (try three.div(two)).toFloat());
        }

        fn narrow(wide: Wide) error{Overflow}!Self {
            return .{ .raw = std.math.cast(Int, wide) orelse return error.Overflow };
        }
    };
}

test Fixed {
    const Money = Fixed(i64, 16);
    const price: Money = try .fromFloat(2.5);
    const total = try price.mul(try .fromInt(3));
    try std.testing.expectEqual(7.5, total.toFloat());
}

/// Returns `base` to the power of `exponent`, modulo `modulus`. It cannot overflow.
pub fn powMod(
    /// The number to multiply.
    base: u64,
    /// The number of times.
    exponent: u64,
    /// The result is less than this. It must not be 0.
    modulus: u64,
) u64 {
    assert(modulus != 0);

    var result: u64 = 1 % modulus;
    var square = base % modulus;
    var rest = exponent;
    while (rest != 0) : (rest >>= 1) {
        if (rest & 1 == 1) result = mulMod(result, square, modulus);
        square = mulMod(square, square, modulus);
    }

    return result;
}

test powMod {
    try std.testing.expectEqual(445, powMod(4, 13, 497));
}

fn mulMod(a: u64, b: u64, modulus: u64) u64 {
    return @intCast(std.math.mulWide(u64, a, b) % modulus);
}

/// Finds the number `x` for which `value * x` is 1 modulo `modulus`.
///
/// Returns `x`, or `null` when there is none, because the two numbers have a common
/// factor.
pub fn inverseMod(
    /// The number to invert.
    value: u64,
    /// Must be larger than 1.
    modulus: u64,
) ?u64 {
    assert(modulus > 1);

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

test inverseMod {
    try std.testing.expectEqual(5, inverseMod(3, 7).?); // 3 * 5 = 15 = 1 (mod 7)
    try std.testing.expectEqual(null, inverseMod(2, 4));
}

/// Tests if a number is a prime number. The result is correct for each `u64`
/// (Miller-Rabin with fixed bases).
///
/// Returns `true` for a prime number, and `false` for 0, 1 and all other numbers.
pub fn isPrime(
    /// The number to test.
    value: u64,
) bool {
    const bases = [_]u64{ 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 };
    if (value < 2) return false;
    for (bases) |base| {
        if (value % base == 0) return value == base;
    }

    const twos: u6 = @intCast(@ctz(value - 1));
    const odd = (value - 1) >> twos;
    for (bases) |base| {
        if (!isStrongProbablePrime(value, base, odd, twos)) return false;
    }

    return true;
}

test isPrime {
    try std.testing.expect(isPrime(97));
    try std.testing.expect(!isPrime(91));
}

fn isStrongProbablePrime(value: u64, base: u64, odd: u64, twos: u6) bool {
    var x = powMod(base, odd, value);
    if (x == 1 or x == value - 1) return true;

    for (1..twos) |_| {
        x = mulMod(x, x, value);
        if (x == value - 1) return true;
    }

    return false;
}

/// Mixes the bits of two numbers into one number (a Morton code). Positions that
/// are near are often near in the sorted order.
///
/// Returns the code. `x` has the lowest bit.
pub fn mortonEncode2(
    /// The first coordinate.
    x: u32,
    /// The second coordinate.
    y: u32,
) u64 {
    return spread2(x) | (spread2(y) << 1);
}

test mortonEncode2 {
    try std.testing.expectEqual(0b0110, mortonEncode2(0b10, 0b01));
}

/// Reverses `mortonEncode2`. Returns `x` and `y`, in that order.
pub fn mortonDecode2(
    /// A code from `mortonEncode2`.
    code: u64,
) [2]u32 {
    return .{ gather2(code), gather2(code >> 1) };
}

test mortonDecode2 {
    try std.testing.expectEqual([2]u32{ 2, 1 }, mortonDecode2(0b0110));
}

/// Mixes the bits of three coordinates into one number. Returns the code.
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

test mortonEncode3 {
    try std.testing.expectEqual(0b111, mortonEncode3(1, 1, 1));
}

/// Reverses `mortonEncode3`. Returns `x`, `y` and `z`, in that order.
pub fn mortonDecode3(
    /// A code from `mortonEncode3`.
    code: u63,
) [3]u21 {
    return .{ gather3(code), gather3(code >> 1), gather3(code >> 2) };
}

test mortonDecode3 {
    try std.testing.expectEqual([3]u21{ 1, 0, 1 }, mortonDecode3(0b101));
}

/// Puts one zero bit after each bit.
fn spread2(value: u32) u64 {
    var x: u64 = value;
    x = (x | (x << 16)) & 0x0000ffff0000ffff;
    x = (x | (x << 8)) & 0x00ff00ff00ff00ff;
    x = (x | (x << 4)) & 0x0f0f0f0f0f0f0f0f;
    x = (x | (x << 2)) & 0x3333333333333333;

    return (x | (x << 1)) & 0x5555555555555555;
}

fn gather2(code: u64) u32 {
    var x = code & 0x5555555555555555;
    x = (x | (x >> 1)) & 0x3333333333333333;
    x = (x | (x >> 2)) & 0x0f0f0f0f0f0f0f0f;
    x = (x | (x >> 4)) & 0x00ff00ff00ff00ff;
    x = (x | (x >> 8)) & 0x0000ffff0000ffff;

    return @truncate(x | (x >> 16));
}

/// Puts two zero bits after each bit.
fn spread3(value: u21) u64 {
    var x: u64 = value;
    x = (x | (x << 32)) & 0x001f00000000ffff;
    x = (x | (x << 16)) & 0x001f0000ff0000ff;
    x = (x | (x << 8)) & 0x100f00f00f00f00f;
    x = (x | (x << 4)) & 0x10c30c30c30c30c3;

    return (x | (x << 2)) & 0x1249249249249249;
}

fn gather3(code: u63) u21 {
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
pub fn bisect(
    /// A value that goes to each call of `function`.
    context: anytype,
    /// The function. It takes `context` and a position.
    comptime function: fn (@TypeOf(context), f64) f64,
    /// The start of the range.
    low: f64,
    /// The end of the range.
    high: f64,
    /// It stops when the range is this small. Use a value of 0 or more.
    tolerance: f64,
) error{NoSignChange}!f64 {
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

test bisect {
    const f = struct {
        fn square(target: f64, x: f64) f64 {
            return x * x - target;
        }
    }.square;
    try std.testing.expectApproxEqAbs(3, try bisect(@as(f64, 9), f, 0, 10, 1e-12), 1e-9);
}

/// Finds where a function is zero, from a first guess (the method of Newton). It is
/// faster than `bisect`, but a bad guess can fail.
///
/// Returns a position near the zero.
///
/// Errors:
/// - `error.NoConvergence`: no result after 100 steps, or a step is not finite.
pub fn newton(
    /// A value that goes to each call.
    context: anytype,
    /// The function to solve.
    comptime function: fn (@TypeOf(context), f64) f64,
    /// The slope of `function`.
    comptime derivative: fn (@TypeOf(context), f64) f64,
    /// Where to start.
    guess: f64,
    /// It stops when a step is this small.
    tolerance: f64,
) error{NoConvergence}!f64 {
    var x = guess;
    for (0..100) |_| {
        const step = function(context, x) / derivative(context, x);
        if (!std.math.isFinite(step)) break;
        x -= step;
        if (@abs(step) <= tolerance) return x;
    }

    return error.NoConvergence;
}

test newton {
    const f = struct {
        fn value(target: f64, x: f64) f64 {
            return x * x - target;
        }
        fn slope(_: f64, x: f64) f64 {
            return 2 * x;
        }
    };
    try std.testing.expectApproxEqAbs(3, try newton(@as(f64, 9), f.value, f.slope, 1, 1e-12), 1e-9);
}

/// Calculates the area below samples that have equal spaces (the trapezoid rule).
///
/// Returns the area, or 0 for fewer than 2 samples.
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

test integrateSamples {
    // Power in watts each second gives energy in joules.
    try std.testing.expectEqual(30, integrateSamples(&.{ 10, 10, 10, 10 }, 1));
}

/// Calculates the area below a function (the rule of Simpson).
///
/// Returns the area. More intervals give a smaller error.
pub fn integrate(
    /// A value that goes to each call.
    context: anytype,
    /// The function.
    comptime function: fn (@TypeOf(context), f64) f64,
    /// The start of the range.
    low: f64,
    /// The end of the range.
    high: f64,
    /// The number of parts. It must be even and not 0.
    interval_count: usize,
) f64 {
    assert(interval_count > 0 and interval_count % 2 == 0);

    const step = (high - low) / @as(f64, @floatFromInt(interval_count));
    var total: CompensatedSum(f64) = .{ .sum = function(context, low) + function(context, high) };
    for (1..interval_count) |index| {
        const weight: f64 = if (index % 2 == 1) 4 else 2;
        total.add(weight * function(context, low + step * @as(f64, @floatFromInt(index))));
    }

    return total.total() * step / 3;
}

test integrate {
    const f = struct {
        fn line(_: void, x: f64) f64 {
            return 2 * x;
        }
    }.line;
    try std.testing.expectApproxEqAbs(9, integrate({}, f, 0, 3, 10), 1e-12);
}

/// Changes samples to frequencies, in place (a fast Fourier transform). Item `k` of
/// the result is for `k` cycles in the whole input.
///
/// Returns nothing. The result replaces the samples.
///
/// Errors:
/// - `error.InvalidLength`: the length is 0 or not a power of two.
pub fn fft(
    /// The samples. The function changes them.
    samples: []Complex,
) error{InvalidLength}!void {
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

test fft {
    var signal: [4]Complex = @splat(.init(1, 0));
    try fft(&signal);
    // A constant signal has only the frequency 0.
    try std.testing.expectEqual(4, signal[0].re);
    try std.testing.expectEqual(0, signal[1].re);
}

/// Changes frequencies back to samples, in place. It reverses `fft`.
///
/// Returns nothing.
///
/// Errors:
/// - `error.InvalidLength`: the length is 0 or not a power of two.
pub fn inverseFft(
    /// The frequencies. The function changes them.
    samples: []Complex,
) error{InvalidLength}!void {
    for (samples) |*sample| sample.im = -sample.im;
    try fft(samples);

    const len: f64 = @floatFromInt(samples.len);
    for (samples) |*sample| sample.* = .init(sample.re / len, -sample.im / len);
}

test inverseFft {
    var data = [_]Complex{ .init(4, 0), .init(0, 0) };
    try inverseFft(&data);
    try std.testing.expectEqual(2, data[0].re);
    try std.testing.expectEqual(2, data[1].re);
}

/// Puts each item at the index that has its bits in the reverse order.
fn reorder(samples: []Complex) void {
    var reversed: usize = 0;
    for (1..samples.len) |index| {
        var bit = samples.len >> 1;
        while (reversed & bit != 0) : (bit >>= 1) reversed ^= bit;
        reversed |= bit;

        if (index < reversed) std.mem.swap(Complex, &samples[index], &samples[reversed]);
    }
}

// An example inside a type runs only if a test names the type.
test {
    _ = Fenwick(u32);
    _ = CompensatedSum(f64);
    _ = Fixed(i32, 8);
    _ = stats;
    _ = linear;
    _ = geometry;
}
