//! Statistics for measurements and streams of data.
//!
//! Use it to find how long work takes, how often something occurs, or what occurs
//! most. Each type takes one value at a time.
//!
//! The main declarations:
//! - `Summary`: count, range, mean and spread.
//! - `Histogram`: percentiles such as p99.
//! - `MovingAverage` and `RateCounter`: the current level or rate.
//! - `SlidingExtreme`, `Reservoir`, `TopK`: a window, a sample, the frequent items.
//! - `HyperLogLog` and `CountMin`: approximate counts in a small memory.
//! - `LinearFit`: the line through a set of points.
//!
//! ```zig
//! var summary: stdx.math.Summary = .{};
//! summary.add(12.5);
//! summary.add(13.5);
//! const mean = summary.mean; // 13
//! ```
//!
//! Limits: no type allocates, and no type has a lock. Give each thread its own
//! value, then use `merge` where the type has it.

const std = @import("std");

/// The count, range, mean and spread of a stream of finite numbers.
///
/// ```zig
/// var latency: stdx.math.Summary = .{};
/// latency.add(3);
/// latency.add(5);
/// // latency.mean is 4, latency.max is 5
/// ```
pub const Summary = struct {
    /// The number of values.
    count: u64 = 0,
    /// The smallest value. `inf` while `count` is 0.
    min: f64 = std.math.inf(f64),
    /// The largest value. `-inf` while `count` is 0.
    max: f64 = -std.math.inf(f64),
    /// The sum of the values divided by `count`. 0 while `count` is 0.
    mean: f64 = 0,
    /// The sum of the squares of the distances from the mean. `variance` uses it.
    squares: f64 = 0,

    /// Adds one value. Returns nothing.
    pub fn add(
        /// The summary to change.
        summary: *Summary,
        /// The value. It must be finite, or the program stops.
        value: f64,
    ) void {
        std.debug.assert(std.math.isFinite(value));

        summary.count += 1;
        summary.min = @min(summary.min, value);
        summary.max = @max(summary.max, value);

        const before = value - summary.mean;
        summary.mean += before / asFloat(summary.count);
        summary.squares += before * (value - summary.mean);
    }

    test add {
        var summary: Summary = .{};
        summary.add(2);
        summary.add(6);
        try std.testing.expectEqual(4, summary.mean);
    }

    /// Adds all the values of another summary, for example from a different thread.
    /// Returns nothing.
    pub fn merge(
        /// The summary to change.
        summary: *Summary,
        /// The summary to add. It does not change.
        other: Summary,
    ) void {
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

    test merge {
        var all: Summary = .{};
        var part: Summary = .{};
        part.add(1);
        part.add(3);
        all.merge(part);
        try std.testing.expectEqual(2, all.count);
    }

    /// Calculates the sample variance: how far the values are from the mean.
    ///
    /// Returns the variance, or `null` for fewer than 2 values.
    pub fn variance(
        /// The summary to read.
        summary: Summary,
    ) ?f64 {
        if (summary.count < 2) return null;

        return summary.squares / asFloat(summary.count - 1);
    }

    test variance {
        var summary: Summary = .{};
        try std.testing.expectEqual(null, summary.variance());
        summary.add(1);
        summary.add(3);
        try std.testing.expectEqual(2, summary.variance().?);
    }

    /// Calculates the sample standard deviation, the square root of the variance. It
    /// has the same unit as the values.
    ///
    /// Returns the deviation, or `null` for fewer than 2 values.
    pub fn deviation(
        /// The summary to read.
        summary: Summary,
    ) ?f64 {
        return @sqrt(summary.variance() orelse return null);
    }

    test deviation {
        var summary: Summary = .{};
        for ([_]f64{ 2, 4, 6 }) |value| summary.add(value);
        try std.testing.expectEqual(2, summary.deviation().?);
    }
};

/// Makes a type that counts whole numbers in buckets, to find percentiles. A
/// percentile p99 is the value that 99 % of the values do not exceed.
///
/// Returns the type. A percentile is never too low, and at most 1 part in
/// `2^precision_bits` too high. 5 bits use about 15 KiB.
pub fn Histogram(
    /// From 1 to 16. More bits give a smaller error and use more memory.
    comptime precision_bits: u6,
) type {
    comptime std.debug.assert(precision_bits >= 1 and precision_bits <= 16);

    return struct {
        const Self = @This();
        const steps = 1 << precision_bits;

        /// The number of buckets.
        pub const bucket_count = (65 - @as(usize, precision_bits)) * steps;

        /// The number of values in each bucket.
        buckets: [bucket_count]u64 = @splat(0),
        /// The number of values.
        count: u64 = 0,
        /// The sum of the values.
        sum: u128 = 0,
        /// The smallest value. The largest `u64` while `count` is 0.
        min: u64 = std.math.maxInt(u64),
        /// The largest value. 0 while `count` is 0.
        max: u64 = 0,

        /// Adds one value. Returns nothing.
        pub fn add(
            /// The histogram to change.
            histogram: *Self,
            /// Any `u64`, such as a time in nanoseconds.
            value: u64,
        ) void {
            histogram.buckets[bucketIndex(value)] += 1;
            histogram.count += 1;
            histogram.sum += value;
            histogram.min = @min(histogram.min, value);
            histogram.max = @max(histogram.max, value);
        }

        test add {
            var histogram: Histogram(5) = .{};
            histogram.add(7);
            try std.testing.expectEqual(1, histogram.count);
        }

        /// Adds all the values of another histogram. Returns nothing.
        pub fn merge(
            /// The histogram to change.
            histogram: *Self,
            /// The histogram to add. It does not change.
            other: *const Self,
        ) void {
            for (&histogram.buckets, other.buckets) |*bucket, more| bucket.* += more;
            histogram.count += other.count;
            histogram.sum += other.sum;
            histogram.min = @min(histogram.min, other.min);
            histogram.max = @max(histogram.max, other.max);
        }

        test merge {
            var all: Histogram(5) = .{};
            var part: Histogram(5) = .{};
            part.add(9);
            all.merge(&part);
            try std.testing.expectEqual(9, all.max);
        }

        /// Finds the value that `percent` of the values do not exceed.
        ///
        /// Returns that value, or `null` when there are no values.
        pub fn percentile(
            /// The histogram to read.
            histogram: *const Self,
            /// From 0 to 100, such as 99. Other values stop the program.
            percent: f64,
        ) ?u64 {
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

        test percentile {
            var histogram: Histogram(7) = .{};
            try std.testing.expectEqual(null, histogram.percentile(99));
            for (1..101) |value| histogram.add(value);
            try std.testing.expectEqual(99, histogram.percentile(99).?);
        }

        /// Returns the exact mean, or `null` when there are no values.
        pub fn mean(
            /// The histogram to read.
            histogram: *const Self,
        ) ?f64 {
            if (histogram.count == 0) return null;

            const sum: f64 = @floatFromInt(histogram.sum);

            return sum / asFloat(histogram.count);
        }

        test mean {
            var histogram: Histogram(5) = .{};
            histogram.add(1);
            histogram.add(2);
            try std.testing.expectEqual(1.5, histogram.mean().?);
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

test Histogram {
    var latency: Histogram(5) = .{};
    for (1..11) |value| latency.add(value);
    try std.testing.expectEqual(5, latency.percentile(50).?);
}

/// A moving average in which recent values count more than old values.
///
/// ```zig
/// var load: stdx.math.MovingAverage = .{ .weight = 0.1 };
/// load.add(0.8);
/// // load.value is 0.8
/// ```
pub const MovingAverage = struct {
    /// More than 0, at most 1. A larger weight follows new values faster.
    weight: f64,
    /// The average. `null` until the first value.
    value: ?f64 = null,

    /// Adds one sample. Returns nothing.
    pub fn add(
        /// The average to change.
        average: *MovingAverage,
        /// The new value.
        sample: f64,
    ) void {
        std.debug.assert(average.weight > 0 and average.weight <= 1);

        const old = average.value orelse sample;
        average.value = old + average.weight * (sample - old);
    }

    test add {
        var average: MovingAverage = .{ .weight = 0.5 };
        average.add(4);
        average.add(8);
        try std.testing.expectEqual(6, average.value.?);
    }
};

/// Makes a type that counts the events in the last `slot_count` periods. The
/// caller gives the time, from a clock that does not go back.
///
/// Returns the type.
pub fn RateCounter(
    /// The number of periods in the window. It must not be 0.
    comptime slot_count: usize,
) type {
    comptime std.debug.assert(slot_count > 0);

    return struct {
        const Self = @This();

        /// The length of one period in nanoseconds. It must not be 0.
        slot_ns: u64,
        /// The events of each period.
        slots: [slot_count]u64 = @splat(0),
        /// The number of the newest period.
        newest: u64 = 0,

        /// Counts events at a given time. Returns nothing.
        pub fn add(
            /// The counter to change.
            counter: *Self,
            /// The time of the events in nanoseconds.
            now_ns: u64,
            /// The number of events.
            events: u64,
        ) void {
            counter.advance(now_ns);
            counter.slots[counter.newest % slot_count] += events;
        }

        test add {
            var counter: RateCounter(4) = .{ .slot_ns = 100 };
            counter.add(0, 2);
            counter.add(150, 3);
            try std.testing.expectEqual(5, counter.total(150));
        }

        /// Returns the number of events in the window that ends at `now_ns`. It also
        /// removes the old periods.
        pub fn total(
            /// The counter to read and update.
            counter: *Self,
            /// The current time in nanoseconds.
            now_ns: u64,
        ) u64 {
            counter.advance(now_ns);

            var result: u64 = 0;
            for (counter.slots) |slot| result += slot;

            return result;
        }

        test total {
            var counter: RateCounter(2) = .{ .slot_ns = 100 };
            counter.add(0, 9);
            try std.testing.expectEqual(9, counter.total(100));
            try std.testing.expectEqual(0, counter.total(200));
        }

        /// Returns the events each second in the window. The newest period is not
        /// complete, so the result can be a little low.
        pub fn perSecond(
            /// The counter to read and update.
            counter: *Self,
            /// The current time in nanoseconds.
            now_ns: u64,
        ) f64 {
            const window_ns = asFloat(counter.slot_ns) * slot_count;

            return asFloat(counter.total(now_ns)) * std.time.ns_per_s / window_ns;
        }

        test perSecond {
            var counter: RateCounter(2) = .{ .slot_ns = std.time.ns_per_s };
            counter.add(0, 6);
            try std.testing.expectEqual(3, counter.perSecond(0));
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

test RateCounter {
    var requests: RateCounter(10) = .{ .slot_ns = std.time.ns_per_s };
    requests.add(0, 50);
    // 50 events in a window of 10 seconds.
    try std.testing.expectEqual(5, requests.perSecond(0));
}

/// Which value `SlidingExtreme` keeps.
///
/// ```zig
/// var worst: stdx.math.SlidingExtreme(u64, 100, .largest) = .{};
/// ```
pub const Extreme = enum {
    /// Keep the smallest value.
    smallest,
    /// Keep the largest value.
    largest,
};

/// Makes a type that finds the smallest or largest of the last values. Each `add`
/// takes constant time on average.
///
/// Returns the type.
pub fn SlidingExtreme(
    /// A type that `<` can compare.
    comptime T: type,
    /// The number of last values to look at. It must not be 0.
    comptime window: usize,
    /// `.smallest` or `.largest`.
    comptime kind: Extreme,
) type {
    comptime std.debug.assert(window > 0);

    return struct {
        const Self = @This();
        const Entry = struct { value: T, number: u64 };

        /// Internal. The values that can still become the result, best first.
        entries: [window]Entry = undefined,
        /// Internal. The index of the best entry.
        head: usize = 0,
        /// Internal. The number of entries.
        len: usize = 0,
        /// The number of values so far.
        added: u64 = 0,

        /// Adds the next value. Returns nothing.
        pub fn add(
            /// The window to change.
            sliding: *Self,
            /// The new value.
            value: T,
        ) void {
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

        test add {
            var least: SlidingExtreme(u8, 3, .smallest) = .{};
            least.add(5);
            least.add(2);
            try std.testing.expectEqual(2, least.get().?);
        }

        /// Returns the smallest or largest value in the window, or `null` before the
        /// first value.
        pub fn get(
            /// The window to read.
            sliding: *const Self,
        ) ?T {
            if (sliding.len == 0) return null;

            return sliding.entries[sliding.head].value;
        }

        test get {
            var least: SlidingExtreme(u8, 3, .smallest) = .{};
            try std.testing.expectEqual(null, least.get());
            least.add(4);
            try std.testing.expectEqual(4, least.get().?);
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

test SlidingExtreme {
    var worst: SlidingExtreme(u32, 2, .largest) = .{};
    worst.add(9);
    worst.add(3);
    try std.testing.expectEqual(9, worst.get().?);
    worst.add(1); // 9 leaves the window
    try std.testing.expectEqual(3, worst.get().?);
}

/// Makes a type that keeps a fair sample of a stream of unknown length. Each item
/// of the stream has the same chance to be in the sample.
///
/// Returns the type.
pub fn Reservoir(
    /// The type of an item.
    comptime T: type,
    /// The size of the sample. It must not be 0.
    comptime capacity: usize,
) type {
    comptime std.debug.assert(capacity > 0);

    return struct {
        const Self = @This();

        /// The sample. Use `items` to read it.
        buffer: [capacity]T = undefined,
        /// The number of items in the stream so far.
        seen: u64 = 0,

        /// Offers one item of the stream to the sample. Returns nothing.
        pub fn add(
            /// The sample to change.
            reservoir: *Self,
            /// The source of random numbers.
            random: std.Random,
            /// The next item of the stream.
            item: T,
        ) void {
            reservoir.seen += 1;
            if (reservoir.seen <= capacity) {
                reservoir.buffer[@intCast(reservoir.seen - 1)] = item;
                return;
            }

            const place = random.uintLessThan(u64, reservoir.seen);
            if (place < capacity) reservoir.buffer[@intCast(place)] = item;
        }

        test add {
            var prng: std.Random.DefaultPrng = .init(1);
            var sample: Reservoir(u8, 2) = .{};
            sample.add(prng.random(), 7);
            try std.testing.expectEqual(7, sample.items()[0]);
        }

        /// Returns the items of the sample. The slice points into `reservoir` and
        /// changes with the next `add`.
        pub fn items(
            /// The sample to read.
            reservoir: *const Self,
        ) []const T {
            return reservoir.buffer[0..@intCast(@min(reservoir.seen, capacity))];
        }

        test items {
            const sample: Reservoir(u8, 2) = .{};
            try std.testing.expectEqual(0, sample.items().len);
        }
    };
}

test Reservoir {
    var prng: std.Random.DefaultPrng = .init(1);
    var sample: Reservoir(u32, 3) = .{};
    for (0..100) |item| sample.add(prng.random(), @intCast(item));
    try std.testing.expectEqual(3, sample.items().len);
}

/// Makes a type that keeps the items that occur most often (Space-Saving). An item
/// that occurs more than `total / capacity` times is always in the table.
///
/// Returns the type.
pub fn TopK(
    /// The type of an item. `std.meta.eql` compares two items.
    comptime Key: type,
    /// The number of places in the table. It must not be 0.
    comptime capacity: usize,
) type {
    comptime std.debug.assert(capacity > 0);

    return struct {
        const Self = @This();

        /// One item of the table.
        ///
        /// ```zig
        /// for (top.sorted()) |entry| {
        ///     // entry.count is never too low, and at most entry.excess too high.
        /// }
        /// ```
        pub const Entry = struct {
            /// The item.
            key: Key,
            /// How often it occurs. Never too low.
            count: u64,
            /// The largest possible error of `count`.
            excess: u64,
        };

        /// The table. Use `sorted` to read it.
        buffer: [capacity]Entry = undefined,
        /// The number of used places.
        len: usize = 0,

        /// Counts one item. The time is linear in `capacity`. Returns nothing.
        pub fn add(
            /// The table to change.
            top: *Self,
            /// The item that occurred.
            key: Key,
        ) void {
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

        test add {
            var top: TopK(u8, 2) = .{};
            top.add('a');
            top.add('a');
            try std.testing.expectEqual(2, top.sorted()[0].count);
        }

        /// Sorts the table by count, largest first.
        ///
        /// Returns the entries. The slice points into `top` and changes with the next `add`.
        pub fn sorted(
            /// The table. The method changes its order.
            top: *Self,
        ) []const Entry {
            const entries = top.buffer[0..top.len];
            std.mem.sort(Entry, entries, {}, moreOften);

            return entries;
        }

        test sorted {
            var top: TopK(u8, 4) = .{};
            for ("abbccc") |byte| top.add(byte);
            try std.testing.expectEqual('c', top.sorted()[0].key);
        }

        fn moreOften(_: void, a: Entry, b: Entry) bool {
            return a.count > b.count;
        }
    };
}

test TopK {
    var top: TopK(u16, 2) = .{};
    for ([_]u16{ 200, 404, 200, 200 }) |status| top.add(status);
    try std.testing.expectEqual(200, top.sorted()[0].key);
}

/// Makes a type that estimates the number of different items (HyperLogLog). It
/// uses `2^precision` bytes, and the usual error is `1.04 / sqrt(2^precision)`.
///
/// Returns the type.
pub fn HyperLogLog(
    /// From 7 to 18. 12 uses 4 KiB and has an error of about 1.6 %.
    comptime precision: u5,
) type {
    comptime std.debug.assert(precision >= 7 and precision <= 18);

    return struct {
        const Self = @This();
        const register_count = 1 << precision;

        /// Internal. The largest rank that each register saw.
        registers: [register_count]u8 = @splat(0),

        /// Adds one item. An item that occurs again does not change the result.
        /// Returns nothing.
        pub fn add(
            /// The estimator to change.
            log: *Self,
            /// The item.
            bytes: []const u8,
        ) void {
            log.addHash(std.hash.Wyhash.hash(0, bytes));
        }

        test add {
            var log: HyperLogLog(8) = .{};
            log.add("a");
            try std.testing.expect(log.estimate() > 0);
        }

        /// Adds one item from its hash. Returns nothing.
        pub fn addHash(
            /// The estimator to change.
            log: *Self,
            /// A hash with random bits, as from `std.hash.Wyhash`.
            hash: u64,
        ) void {
            const index: usize = @intCast(hash >> (64 - @as(u7, precision)));
            const rank: u8 = @min(@clz(hash << precision), 64 - @as(u8, precision)) + 1;

            log.registers[index] = @max(log.registers[index], rank);
        }

        test addHash {
            var log: HyperLogLog(8) = .{};
            log.addHash(std.hash.Wyhash.hash(0, "a"));
            try std.testing.expect(log.estimate() > 0);
        }

        /// Adds all the items of another estimator. Returns nothing.
        pub fn merge(
            /// The estimator to change.
            log: *Self,
            /// The estimator to add. It does not change.
            other: *const Self,
        ) void {
            for (&log.registers, other.registers) |*mine, theirs| mine.* = @max(mine.*, theirs);
        }

        test merge {
            var all: HyperLogLog(8) = .{};
            var part: HyperLogLog(8) = .{};
            part.add("a");
            all.merge(&part);
            try std.testing.expectEqual(part.estimate(), all.estimate());
        }

        /// Returns the estimated number of different items.
        pub fn estimate(
            /// The estimator to read.
            log: *const Self,
        ) f64 {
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

        test estimate {
            const log: HyperLogLog(8) = .{};
            try std.testing.expectEqual(0, log.estimate());
        }
    };
}

test HyperLogLog {
    var users: HyperLogLog(12) = .{};
    users.add("ana");
    users.add("ben");
    users.add("ana");
    try std.testing.expectApproxEqAbs(2, users.estimate(), 0.1);
}

/// Makes a type that counts how often each item occurs, approximately, in a fixed
/// size (count-min sketch). A count is never too low.
///
/// Returns the type.
pub fn CountMin(
    /// The cells in each row. More cells give fewer errors.
    comptime width: usize,
    /// The number of rows. More rows make a large error less likely.
    comptime depth: usize,
) type {
    comptime std.debug.assert(width > 0 and depth > 0);

    return struct {
        const Self = @This();

        /// The counters.
        rows: [depth][width]u64 = @splat(@splat(0)),

        /// Counts an item. A counter stops at the largest `u64`. Returns nothing.
        pub fn add(
            /// The sketch to change.
            sketch: *Self,
            /// The item.
            bytes: []const u8,
            /// How often it occurred.
            times: u64,
        ) void {
            for (&sketch.rows, 0..) |*row, seed| {
                const cell = &row[std.hash.Wyhash.hash(seed, bytes) % width];
                cell.* +|= times;
            }
        }

        test add {
            var sketch: CountMin(64, 2) = .{};
            sketch.add("x", 2);
            try std.testing.expectEqual(2, sketch.count("x"));
        }

        /// Returns how often the item occurred. It can be too high, but not too low.
        pub fn count(
            /// The sketch to read.
            sketch: *const Self,
            /// The item.
            bytes: []const u8,
        ) u64 {
            var result: u64 = std.math.maxInt(u64);
            for (&sketch.rows, 0..) |*row, seed| {
                result = @min(result, row[std.hash.Wyhash.hash(seed, bytes) % width]);
            }

            return result;
        }

        test count {
            const sketch: CountMin(64, 2) = .{};
            try std.testing.expectEqual(0, sketch.count("never"));
        }

        /// Adds all the counts of another sketch. Returns nothing.
        pub fn merge(
            /// The sketch to change.
            sketch: *Self,
            /// The sketch to add. It does not change.
            other: *const Self,
        ) void {
            for (&sketch.rows, &other.rows) |*mine, *theirs| {
                for (mine, theirs) |*cell, more| cell.* +|= more;
            }
        }

        test merge {
            var all: CountMin(64, 2) = .{};
            var part: CountMin(64, 2) = .{};
            part.add("x", 1);
            all.merge(&part);
            try std.testing.expectEqual(1, all.count("x"));
        }
    };
}

test CountMin {
    var hits: CountMin(256, 4) = .{};
    hits.add("/home", 3);
    try std.testing.expect(hits.count("/home") >= 3);
}

/// The straight line that is nearest to a stream of points (least squares). In a
/// benchmark, `x` is the item count and the slope is the time for each item.
///
/// ```zig
/// var fit: stdx.math.LinearFit = .{};
/// fit.add(10, 25);
/// fit.add(20, 45);
/// // fit.slope() is 2
/// ```
pub const LinearFit = struct {
    /// The number of points.
    count: u64 = 0,
    /// The mean of `x`.
    mean_x: f64 = 0,
    /// The mean of `y`.
    mean_y: f64 = 0,
    /// The sum of the squares of the distances of `x` from its mean.
    squares_x: f64 = 0,
    /// The sum of the products of the distances of `x` and `y`.
    products: f64 = 0,

    /// Adds one point. Returns nothing.
    pub fn add(
        /// The line to change.
        fit: *LinearFit,
        /// The input, such as an item count.
        x: f64,
        /// The result, such as a time.
        y: f64,
    ) void {
        fit.count += 1;

        const before = x - fit.mean_x;
        fit.mean_x += before / asFloat(fit.count);
        fit.mean_y += (y - fit.mean_y) / asFloat(fit.count);
        fit.squares_x += before * (x - fit.mean_x);
        fit.products += before * (y - fit.mean_y);
    }

    test add {
        var fit: LinearFit = .{};
        fit.add(1, 2);
        try std.testing.expectEqual(1, fit.count);
    }

    /// Returns how much `y` grows when `x` grows by 1, or `null` until there are two
    /// different values of `x`.
    pub fn slope(
        /// The line to read.
        fit: LinearFit,
    ) ?f64 {
        if (fit.squares_x == 0) return null;

        return fit.products / fit.squares_x;
    }

    test slope {
        var fit: LinearFit = .{};
        fit.add(0, 1);
        try std.testing.expectEqual(null, fit.slope());
        fit.add(2, 7);
        try std.testing.expectEqual(3, fit.slope().?);
    }

    /// Returns the value of `y` where `x` is 0, or `null` when `slope` is `null`.
    pub fn intercept(
        /// The line to read.
        fit: LinearFit,
    ) ?f64 {
        return fit.mean_y - (fit.slope() orelse return null) * fit.mean_x;
    }

    test intercept {
        var fit: LinearFit = .{};
        fit.add(1, 4);
        fit.add(2, 7);
        try std.testing.expectEqual(1, fit.intercept().?);
    }
};

fn asFloat(value: anytype) f64 {
    return @floatFromInt(value);
}

// An example inside a type runs only if a test names the type.
test {
    _ = Summary;
    _ = Histogram(5);
    _ = MovingAverage;
    _ = RateCounter(2);
    _ = SlidingExtreme(u8, 3, .smallest);
    _ = Reservoir(u8, 2);
    _ = TopK(u8, 2);
    _ = HyperLogLog(8);
    _ = CountMin(64, 2);
    _ = LinearFit;
}
