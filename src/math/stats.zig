//! Statistics for tracing and performance work. See math.md.
//!
//! Each type has a fixed size and never allocates. No type has a lock.

const std = @import("std");

/// The count, range, mean and spread of a stream of finite values.
pub const Summary = struct {
    count: u64 = 0,
    /// `inf` while `count` is 0.
    min: f64 = std.math.inf(f64),
    /// `-inf` while `count` is 0.
    max: f64 = -std.math.inf(f64),
    mean: f64 = 0,
    /// The sum of the squares of the distances from the mean (Welford).
    squares: f64 = 0,

    pub fn add(summary: *Summary, value: f64) void {
        std.debug.assert(std.math.isFinite(value));

        summary.count += 1;
        summary.min = @min(summary.min, value);
        summary.max = @max(summary.max, value);

        const before = value - summary.mean;
        summary.mean += before / asFloat(summary.count);
        summary.squares += before * (value - summary.mean);
    }

    /// Adds all the values of `other`, for example from a different thread.
    pub fn merge(summary: *Summary, other: Summary) void {
        if (other.count == 0) return;

        const left = asFloat(summary.count);
        const right = asFloat(other.count);
        const gap = other.mean - summary.mean;

        summary.count += other.count;
        summary.min = @min(summary.min, other.min);
        summary.max = @max(summary.max, other.max);
        summary.mean += gap * right / (left + right);
        summary.squares += other.squares + gap * gap * left * right / (left + right);
    }

    /// The sample variance. Null for fewer than 2 values.
    pub fn variance(summary: Summary) ?f64 {
        if (summary.count < 2) return null;

        return summary.squares / asFloat(summary.count - 1);
    }

    /// The sample standard deviation. Null for fewer than 2 values.
    pub fn deviation(summary: Summary) ?f64 {
        return @sqrt(summary.variance() orelse return null);
    }
};

/// Counts whole numbers in buckets, to find percentiles such as p99.
///
/// Each power of two has `2^precision_bits` buckets. Thus a percentile is never
/// too low, and at most 1 part in `2^precision_bits` too high.
pub fn Histogram(comptime precision_bits: u6) type {
    comptime std.debug.assert(precision_bits >= 1 and precision_bits <= 16);

    return struct {
        const Self = @This();
        const steps = 1 << precision_bits;

        pub const bucket_count = (65 - @as(usize, precision_bits)) * steps;

        buckets: [bucket_count]u64 = @splat(0),
        count: u64 = 0,
        sum: u128 = 0,
        /// The largest `u64` while `count` is 0.
        min: u64 = std.math.maxInt(u64),
        max: u64 = 0,

        pub fn add(histogram: *Self, value: u64) void {
            histogram.buckets[bucketIndex(value)] += 1;
            histogram.count += 1;
            histogram.sum += value;
            histogram.min = @min(histogram.min, value);
            histogram.max = @max(histogram.max, value);
        }

        pub fn merge(histogram: *Self, other: *const Self) void {
            for (&histogram.buckets, other.buckets) |*bucket, more| bucket.* += more;
            histogram.count += other.count;
            histogram.sum += other.sum;
            histogram.min = @min(histogram.min, other.min);
            histogram.max = @max(histogram.max, other.max);
        }

        /// The value that `percent` (0 to 100) of the values do not exceed.
        /// Null when empty.
        pub fn percentile(histogram: *const Self, percent: f64) ?u64 {
            std.debug.assert(percent >= 0 and percent <= 100);
            if (histogram.count == 0) return null;

            const wanted: u64 = @ceil(asFloat(histogram.count) * percent / 100);
            const rank = std.math.clamp(wanted, 1, histogram.count);

            var seen: u64 = 0;
            for (histogram.buckets, 0..) |bucket, index| {
                seen += bucket;
                if (seen >= rank) return std.math.clamp(upperBound(index), histogram.min, histogram.max);
            }

            unreachable; // The buckets add up to `count`, and `rank` is not larger.
        }

        pub fn mean(histogram: *const Self) ?f64 {
            if (histogram.count == 0) return null;

            const sum: f64 = @floatFromInt(histogram.sum);

            return sum / asFloat(histogram.count);
        }

        /// Small values have one bucket each. A larger value keeps its highest
        /// `precision_bits + 1` bits.
        fn bucketIndex(value: u64) usize {
            if (value < 2 * steps) return @intCast(value);

            const shift = std.math.log2_int(u64, value) - precision_bits;

            return @as(usize, shift) * steps + @as(usize, @intCast(value >> shift));
        }

        /// The largest value that goes into the bucket.
        fn upperBound(index: usize) u64 {
            if (index < 2 * steps) return index;

            const shift: u6 = @intCast(index / steps - 1);
            const top: u64 = index - @as(usize, shift) * steps;

            return (top << shift) | ((@as(u64, 1) << shift) - 1);
        }
    };
}

/// A moving average in which recent values count more.
pub const MovingAverage = struct {
    /// More than 0, at most 1. A larger weight follows new values faster.
    weight: f64,
    /// Null until the first value.
    value: ?f64 = null,

    pub fn add(average: *MovingAverage, sample: f64) void {
        std.debug.assert(average.weight > 0 and average.weight <= 1);

        const old = average.value orelse sample;
        average.value = old + average.weight * (sample - old);
    }
};

/// Counts the events in the last `slot_count` periods of `slot_ns` each.
///
/// The caller gives the time, from a clock that does not go back. The newest
/// period is not complete, so `perSecond` can be a little low.
pub fn RateCounter(comptime slot_count: usize) type {
    comptime std.debug.assert(slot_count > 0);

    return struct {
        const Self = @This();

        slot_ns: u64,
        slots: [slot_count]u64 = @splat(0),
        /// The number of the newest period.
        newest: u64 = 0,

        pub fn add(counter: *Self, now_ns: u64, events: u64) void {
            counter.advance(now_ns);
            counter.slots[counter.newest % slot_count] += events;
        }

        /// The events in the window that ends at `now_ns`.
        pub fn total(counter: *Self, now_ns: u64) u64 {
            counter.advance(now_ns);

            var result: u64 = 0;
            for (counter.slots) |slot| result += slot;

            return result;
        }

        pub fn perSecond(counter: *Self, now_ns: u64) f64 {
            const window_ns = asFloat(counter.slot_ns) * slot_count;

            return asFloat(counter.total(now_ns)) * std.time.ns_per_s / window_ns;
        }

        /// Empties the periods that the window moved past.
        fn advance(counter: *Self, now_ns: u64) void {
            const now = now_ns / counter.slot_ns;
            if (now <= counter.newest) return;

            for (0..@min(now - counter.newest, slot_count)) |step| {
                counter.slots[(counter.newest + 1 + step) % slot_count] = 0;
            }
            counter.newest = now;
        }
    };
}

pub const Extreme = enum { smallest, largest };

/// The smallest or largest of the last `window` values. Each `add` takes
/// constant time on average.
pub fn SlidingExtreme(comptime T: type, comptime window: usize, comptime kind: Extreme) type {
    comptime std.debug.assert(window > 0);

    return struct {
        const Self = @This();
        const Entry = struct { value: T, number: u64 };

        /// The values that can still become the result, best first.
        entries: [window]Entry = undefined,
        head: usize = 0,
        len: usize = 0,
        added: u64 = 0,

        pub fn add(sliding: *Self, value: T) void {
            if (sliding.len > 0 and sliding.entries[sliding.head].number + window <= sliding.added) {
                sliding.head = (sliding.head + 1) % window;
                sliding.len -= 1;
            }
            // A value that is not better than the new one can never win.
            while (sliding.len > 0 and !better(sliding.at(sliding.len - 1).value, value)) {
                sliding.len -= 1;
            }
            sliding.len += 1;
            sliding.at(sliding.len - 1).* = .{ .value = value, .number = sliding.added };
            sliding.added += 1;
        }

        /// Null before the first value.
        pub fn get(sliding: *const Self) ?T {
            if (sliding.len == 0) return null;

            return sliding.entries[sliding.head].value;
        }

        fn at(sliding: *Self, offset: usize) *Entry {
            return &sliding.entries[(sliding.head + offset) % window];
        }

        fn better(a: T, b: T) bool {
            return switch (kind) {
                .smallest => a < b,
                .largest => a > b,
            };
        }
    };
}

/// A sample of at most `capacity` items from a stream of unknown length. Each
/// item of the stream has the same chance to be in it.
pub fn Reservoir(comptime T: type, comptime capacity: usize) type {
    comptime std.debug.assert(capacity > 0);

    return struct {
        const Self = @This();

        buffer: [capacity]T = undefined,
        /// The number of items in the stream so far.
        seen: u64 = 0,

        pub fn add(reservoir: *Self, random: std.Random, item: T) void {
            reservoir.seen += 1;
            if (reservoir.seen <= capacity) {
                reservoir.buffer[@intCast(reservoir.seen - 1)] = item;
                return;
            }

            const place = random.uintLessThan(u64, reservoir.seen);
            if (place < capacity) reservoir.buffer[@intCast(place)] = item;
        }

        pub fn items(reservoir: *const Self) []const T {
            return reservoir.buffer[0..@intCast(@min(reservoir.seen, capacity))];
        }
    };
}

/// The items that occur most often (Space-Saving).
///
/// A count is never too low, and at most `excess` too high. An item that occurs
/// more than `total / capacity` times is always in the table.
pub fn TopK(comptime Key: type, comptime capacity: usize) type {
    comptime std.debug.assert(capacity > 0);

    return struct {
        const Self = @This();

        pub const Entry = struct { key: Key, count: u64, excess: u64 };

        buffer: [capacity]Entry = undefined,
        len: usize = 0,

        /// The time is linear in `capacity`.
        pub fn add(top: *Self, key: Key) void {
            var least: usize = 0;
            for (top.buffer[0..top.len], 0..) |*entry, index| {
                if (std.meta.eql(entry.key, key)) {
                    entry.count += 1;
                    return;
                }
                if (entry.count < top.buffer[least].count) least = index;
            }

            if (top.len < capacity) {
                top.buffer[top.len] = .{ .key = key, .count = 1, .excess = 0 };
                top.len += 1;
                return;
            }
            const old = top.buffer[least].count;
            top.buffer[least] = .{ .key = key, .count = old + 1, .excess = old };
        }

        /// Sorts by count, largest first. The result is valid until the next `add`.
        pub fn sorted(top: *Self) []const Entry {
            const entries = top.buffer[0..top.len];
            std.mem.sort(Entry, entries, {}, moreOften);

            return entries;
        }

        fn moreOften(_: void, a: Entry, b: Entry) bool {
            return a.count > b.count;
        }
    };
}

/// The number of different items, approximately (HyperLogLog). It uses
/// `2^precision` bytes, and the usual error is `1.04 / sqrt(2^precision)`.
pub fn HyperLogLog(comptime precision: u5) type {
    comptime std.debug.assert(precision >= 7 and precision <= 18);

    return struct {
        const Self = @This();
        const register_count = 1 << precision;

        registers: [register_count]u8 = @splat(0),

        pub fn add(log: *Self, bytes: []const u8) void {
            log.addHash(std.hash.Wyhash.hash(0, bytes));
        }

        /// `hash` must have random bits, as from `std.hash.Wyhash`.
        pub fn addHash(log: *Self, hash: u64) void {
            const index: usize = @intCast(hash >> (64 - @as(u7, precision)));
            const rank: u8 = @min(@clz(hash << precision), 64 - @as(u8, precision)) + 1;

            log.registers[index] = @max(log.registers[index], rank);
        }

        pub fn merge(log: *Self, other: *const Self) void {
            for (&log.registers, other.registers) |*mine, theirs| mine.* = @max(mine.*, theirs);
        }

        pub fn estimate(log: *const Self) f64 {
            var inverse: f64 = 0;
            var empty: usize = 0;
            for (log.registers) |rank| {
                inverse += std.math.pow(f64, 2, -@as(f64, @floatFromInt(rank)));
                empty += @intFromBool(rank == 0);
            }

            const size: f64 = register_count;
            const raw = 0.7213 / (1 + 1.079 / size) * size * size / inverse;
            // The raw value is too high for small counts.
            if (raw > 2.5 * size or empty == 0) return raw;

            return size * @log(size / asFloat(empty));
        }
    };
}

/// How often each item occurs, approximately, in a fixed size (count-min).
/// A count is never too low.
pub fn CountMin(comptime width: usize, comptime depth: usize) type {
    comptime std.debug.assert(width > 0 and depth > 0);

    return struct {
        const Self = @This();

        rows: [depth][width]u64 = @splat(@splat(0)),

        pub fn add(sketch: *Self, bytes: []const u8, times: u64) void {
            for (&sketch.rows, 0..) |*row, seed| {
                const cell = &row[std.hash.Wyhash.hash(seed, bytes) % width];
                cell.* +|= times;
            }
        }

        pub fn count(sketch: *const Self, bytes: []const u8) u64 {
            var result: u64 = std.math.maxInt(u64);
            for (&sketch.rows, 0..) |*row, seed| {
                result = @min(result, row[std.hash.Wyhash.hash(seed, bytes) % width]);
            }

            return result;
        }

        pub fn merge(sketch: *Self, other: *const Self) void {
            for (&sketch.rows, &other.rows) |*mine, *theirs| {
                for (mine, theirs) |*cell, more| cell.* +|= more;
            }
        }
    };
}

/// The straight line that is nearest to a stream of points (least squares). In a
/// benchmark, `x` is the item count and the slope is the time for each item.
pub const LinearFit = struct {
    count: u64 = 0,
    mean_x: f64 = 0,
    mean_y: f64 = 0,
    squares_x: f64 = 0,
    products: f64 = 0,

    pub fn add(fit: *LinearFit, x: f64, y: f64) void {
        fit.count += 1;

        const before = x - fit.mean_x;
        fit.mean_x += before / asFloat(fit.count);
        fit.mean_y += (y - fit.mean_y) / asFloat(fit.count);
        fit.squares_x += before * (x - fit.mean_x);
        fit.products += before * (y - fit.mean_y);
    }

    /// Null until there are two different values of `x`.
    pub fn slope(fit: LinearFit) ?f64 {
        if (fit.squares_x == 0) return null;

        return fit.products / fit.squares_x;
    }

    /// The value of `y` where `x` is 0.
    pub fn intercept(fit: LinearFit) ?f64 {
        return fit.mean_y - (fit.slope() orelse return null) * fit.mean_x;
    }
};

fn asFloat(value: anytype) f64 {
    return @floatFromInt(value);
}
