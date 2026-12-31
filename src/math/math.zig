//! Calculations that `std` does not have. See math.md.
//!
//! The statistics are in `stats.zig`, and the matrices are in `linear.zig`.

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

pub const Rounding = enum { down, up, nearest };

pub const DivisionError = error{ Overflow, DivisionByZero };

/// `value * numerator / denominator` for unsigned numbers. The product cannot
/// overflow. `error.Overflow` means that the result does not fit in `T`.
/// `.nearest` rounds a half up.
pub fn mulDiv(
    comptime T: type,
    value: T,
    numerator: T,
    denominator: T,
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

/// The value that is at `rank` after a sort, where 0 is the smallest. It changes
/// the order of `items`, which must not contain NaN.
///
/// The usual time is linear. Bad pivots make it sort, so it is never quadratic.
pub fn select(comptime T: type, items: []T, rank: usize) T {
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

/// Fills `sums[i]` with the sum of the first `i` values. `sums` is one longer
/// than `values`. Then the sum of `values[a..b]` is `sums[b] - sums[a]`.
pub fn prefixSums(comptime T: type, values: []const T, sums: []T) error{Overflow}!void {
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

/// Sums of ranges, for values that change. Each operation takes logarithmic time.
/// The caller owns the buffer, and the sums must fit in `T`.
pub fn Fenwick(comptime T: type) type {
    return struct {
        const Self = @This();

        tree: []T,

        /// All values start at 0.
        pub fn init(buffer: []T) Self {
            @memset(buffer, 0);

            return .{ .tree = buffer };
        }

        pub fn add(fenwick: Self, index: usize, delta: T) void {
            assert(index < fenwick.tree.len);

            var at = index + 1;
            while (at <= fenwick.tree.len) : (at += at & (~at +% 1)) fenwick.tree[at - 1] += delta;
        }

        /// The sum of the values before `end`.
        pub fn prefix(fenwick: Self, end: usize) T {
            assert(end <= fenwick.tree.len);

            var result: T = 0;
            var at = end;
            while (at > 0) : (at &= at - 1) result += fenwick.tree[at - 1];

            return result;
        }

        pub fn range(fenwick: Self, start: usize, end: usize) T {
            assert(start <= end);

            return fenwick.prefix(end) - fenwick.prefix(start);
        }
    };
}

/// Maps a random `hash` to `0..len` with a multiplication in place of a
/// division. It uses the high bits of the hash.
pub fn reduce(hash: u64, len: u64) u64 {
    return @intCast(std.math.mulWide(u64, hash, len) >> 64);
}

/// A float sum that keeps the digits that each addition loses (Neumaier).
pub fn CompensatedSum(comptime T: type) type {
    return struct {
        const Self = @This();

        sum: T = 0,
        lost: T = 0,

        pub fn add(compensated: *Self, value: T) void {
            const next = compensated.sum + value;
            compensated.lost += if (@abs(compensated.sum) >= @abs(value))
                (compensated.sum - next) + value
            else
                (value - next) + compensated.sum;
            compensated.sum = next;
        }

        pub fn total(compensated: Self) T {
            return compensated.sum + compensated.lost;
        }
    };
}

/// Where `x` is between `start` and `end`: 0 at `start` and 1 at `end`. The
/// reverse of `std.math.lerp`. `start` and `end` must be different.
pub fn inverseLerp(comptime T: type, start: T, end: T, x: T) T {
    assert(start != end);

    return (x - start) / (end - start);
}

/// Moves `x` from one range to another, as 5 in 0..10 to 50 in 0..100.
pub fn remap(comptime T: type, x: T, from: [2]T, to: [2]T) T {
    return std.math.lerp(to[0], to[1], inverseLerp(T, from[0], from[1], x));
}

/// 0 up to `start`, 1 from `end`, and a smooth curve between them.
pub fn smoothstep(comptime T: type, start: T, end: T, x: T) T {
    const t = std.math.clamp(inverseLerp(T, start, end, x), 0, 1);

    return t * t * (3 - 2 * t);
}

/// A number with `fraction_bits` bits after the point, in a whole number of type
/// `Int`. `mul` and `div` round toward zero.
pub fn Fixed(comptime Int: type, comptime fraction_bits: u7) type {
    const info = @typeInfo(Int).int;
    comptime assert(info.signedness == .signed and fraction_bits < info.bits - 1);
    const Wide = @Int(.signed, info.bits * 2);
    const one: comptime_int = 1 << fraction_bits;

    return struct {
        const Self = @This();

        raw: Int,

        pub fn fromInt(value: Int) error{Overflow}!Self {
            return narrow(@as(Wide, value) * one);
        }

        pub fn fromFloat(value: f64) error{Overflow}!Self {
            const scaled = @round(value * one);
            const limit = std.math.pow(f64, 2, info.bits - 1);
            // NaN fails both comparisons.
            if (!(scaled >= -limit and scaled < limit)) return error.Overflow;

            return .{ .raw = @intFromFloat(scaled) };
        }

        pub fn toFloat(fixed: Self) f64 {
            return @as(f64, @floatFromInt(fixed.raw)) / one;
        }

        pub fn add(a: Self, b: Self) error{Overflow}!Self {
            return .{ .raw = try std.math.add(Int, a.raw, b.raw) };
        }

        pub fn sub(a: Self, b: Self) error{Overflow}!Self {
            return .{ .raw = try std.math.sub(Int, a.raw, b.raw) };
        }

        pub fn mul(a: Self, b: Self) error{Overflow}!Self {
            return narrow(@divTrunc(@as(Wide, a.raw) * b.raw, one));
        }

        pub fn div(a: Self, b: Self) DivisionError!Self {
            if (b.raw == 0) return error.DivisionByZero;

            return narrow(@divTrunc(@as(Wide, a.raw) * one, b.raw));
        }

        fn narrow(wide: Wide) error{Overflow}!Self {
            return .{ .raw = std.math.cast(Int, wide) orelse return error.Overflow };
        }
    };
}

/// `base` to the power of `exponent`, modulo `modulus`, which is not 0.
pub fn powMod(base: u64, exponent: u64, modulus: u64) u64 {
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

fn mulMod(a: u64, b: u64, modulus: u64) u64 {
    return @intCast(std.math.mulWide(u64, a, b) % modulus);
}

/// The `x` for which `value * x` is 1 modulo `modulus`. Null when there is none,
/// because the two numbers have a common factor.
pub fn inverseMod(value: u64, modulus: u64) ?u64 {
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

/// Correct for each `u64`: Miller-Rabin with a set of bases that has no false
/// result below 2^64.
pub fn isPrime(value: u64) bool {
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

fn isStrongProbablePrime(value: u64, base: u64, odd: u64, twos: u6) bool {
    var x = powMod(base, odd, value);
    if (x == 1 or x == value - 1) return true;

    for (1..twos) |_| {
        x = mulMod(x, x, value);
        if (x == value - 1) return true;
    }

    return false;
}

/// Mixes the bits of `x` and `y` into one number, so that near positions are
/// often near in the sorted order. `x` has the lowest bit.
pub fn mortonEncode2(x: u32, y: u32) u64 {
    return spread2(x) | (spread2(y) << 1);
}

pub fn mortonDecode2(code: u64) [2]u32 {
    return .{ gather2(code), gather2(code >> 1) };
}

pub fn mortonEncode3(x: u21, y: u21, z: u21) u63 {
    return @intCast(spread3(x) | (spread3(y) << 1) | (spread3(z) << 2));
}

pub fn mortonDecode3(code: u63) [3]u21 {
    return .{ gather3(code), gather3(code >> 1), gather3(code >> 2) };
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

/// Finds where `function` is zero between `low` and `high`. The function must be
/// continuous, and its signs at the two ends must be different.
pub fn bisect(
    context: anytype,
    comptime function: fn (@TypeOf(context), f64) f64,
    low: f64,
    high: f64,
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

/// Finds where `function` is zero, from a first guess. It is faster than
/// `bisect`, but a bad guess can fail.
pub fn newton(
    context: anytype,
    comptime function: fn (@TypeOf(context), f64) f64,
    comptime derivative: fn (@TypeOf(context), f64) f64,
    guess: f64,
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

/// The area below samples that are `step` apart (trapezoid rule).
pub fn integrateSamples(samples: []const f64, step: f64) f64 {
    if (samples.len < 2) return 0;

    var total: CompensatedSum(f64) = .{ .sum = (samples[0] + samples[samples.len - 1]) / 2 };
    for (samples[1 .. samples.len - 1]) |sample| total.add(sample);

    return total.total() * step;
}

/// The area below `function` from `low` to `high` (Simpson's rule). More
/// intervals give a smaller error. The count must be even and not 0.
pub fn integrate(
    context: anytype,
    comptime function: fn (@TypeOf(context), f64) f64,
    low: f64,
    high: f64,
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

/// Changes samples to frequencies, in place. The length must be a power of two.
/// Item `k` of the result is for `k` cycles in the whole input.
pub fn fft(samples: []Complex) error{InvalidLength}!void {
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

/// The reverse of `fft`.
pub fn inverseFft(samples: []Complex) error{InvalidLength}!void {
    for (samples) |*sample| sample.im = -sample.im;
    try fft(samples);

    const len: f64 = @floatFromInt(samples.len);
    for (samples) |*sample| sample.* = .init(sample.re / len, -sample.im / len);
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
