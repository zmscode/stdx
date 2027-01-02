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
//! // Report how long requests take, one request at a time.
//! var latency: stdx.math.Summary = .{};
//! // Each time is in milliseconds. The summary does not keep the values.
//! for ([_]f64{ 12, 18, 15 }) |ms| latency.add(ms);
//! // Read the fields at any time.
//! std.debug.assert(latency.count == 3);
//! std.debug.assert(latency.mean == 15);
//! std.debug.assert(latency.max == 18);
//! ```
//!
//! Limits: no type allocates, and no type has a lock. Give each thread its own
//! value, then use `merge` where the type has it.

const std = @import("std");
const debug = @import("../debug/debug.zig");

// docs:context var top: stdx.math.TopK(u16, 2) = undefined;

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

    /// Adds one value. Stops the program if `value` is not finite.
    ///
    /// ```zig
    /// // Find the average size of uploaded files, without a list of the sizes.
    /// var sizes: stdx.math.Summary = .{};
    /// // Add each size in KiB when the upload ends.
    /// sizes.add(40);
    /// sizes.add(100);
    /// sizes.add(10);
    /// // The range and the mean are ready after each step.
    /// std.debug.assert(sizes.min == 10 and sizes.max == 100);
    /// std.debug.assert(sizes.mean == 50);
    /// ```
    pub fn add(
        /// The summary to change.
        summary: *Summary,
        /// The value. It must be finite.
        value: f64,
    ) void {
        debug.assert(std.math.isFinite(value), "value is {d}, not finite", .{value});

        summary.count += 1;
        summary.min = @min(summary.min, value);
        summary.max = @max(summary.max, value);

        const before = value - summary.mean;
        summary.mean += before / asFloat(summary.count);
        summary.squares += before * (value - summary.mean);
    }

    /// Adds all the values of another summary, for example from a different thread.
    ///
    /// ```zig
    /// // Two threads measure queries. Each thread has its own summary.
    /// var first: stdx.math.Summary = .{};
    /// var second: stdx.math.Summary = .{};
    /// first.add(2);
    /// second.add(4);
    /// second.add(9);
    /// // After the threads stop, merge the second summary into the first.
    /// first.merge(second);
    /// // The result is the same as for one summary with all the values.
    /// std.debug.assert(first.count == 3 and first.mean == 5);
    /// ```
    pub fn merge(
        /// The summary to change.
        summary: *Summary,
        /// The summary to add. It does not change.
        other: Summary,
    ) void {
        if (other.count == 0) return;
        // With huge values, the general formula multiplies infinity by zero here.
        if (summary.count == 0) {
            summary.* = other;

            return;
        }

        const left = asFloat(summary.count);
        const right = asFloat(other.count);
        const gap = other.mean - summary.mean;

        summary.count += other.count;
        summary.min = @min(summary.min, other.min);
        summary.max = @max(summary.max, other.max);
        summary.mean += gap * right / (left + right);
        summary.squares += other.squares + gap * gap * left * right / (left + right);
    }

    /// Calculates the sample variance: how far the values are from the mean.
    ///
    /// Returns the variance, or `null` for fewer than 2 values.
    ///
    /// ```zig
    /// // Compare how steady two disks are. A larger variance shows less steady times.
    /// var steady: stdx.math.Summary = .{};
    /// var erratic: stdx.math.Summary = .{};
    /// for ([_]f64{ 9, 10, 11 }) |ms| steady.add(ms);
    /// for ([_]f64{ 1, 10, 19 }) |ms| erratic.add(ms);
    /// // Both means are 10, but the spreads are different.
    /// std.debug.assert(steady.variance().? == 1);
    /// std.debug.assert(erratic.variance().? == 81);
    /// // One value has no spread, so the result is `null`.
    /// var single: stdx.math.Summary = .{};
    /// single.add(10);
    /// std.debug.assert(single.variance() == null);
    /// ```
    pub fn variance(
        /// The summary to read.
        summary: Summary,
    ) ?f64 {
        if (summary.count < 2) return null;

        return summary.squares / asFloat(summary.count - 1);
    }

    /// Calculates the sample standard deviation, the square root of the variance. It
    /// has the same unit as the values.
    ///
    /// Returns the deviation, or `null` for fewer than 2 values.
    ///
    /// ```zig
    /// // Find a time limit that is well above the usual response time.
    /// var response: stdx.math.Summary = .{};
    /// for ([_]f64{ 20, 30, 40 }) |ms| response.add(ms);
    /// // The deviation is in milliseconds, so you can add it to the mean.
    /// const limit = response.mean + 3 * response.deviation().?;
    /// std.debug.assert(limit == 60);
    /// ```
    pub fn deviation(
        /// The summary to read.
        summary: Summary,
    ) ?f64 {
        return @sqrt(summary.variance() orelse return null);
    }
};

/// Makes a type that counts whole numbers in buckets, to find percentiles. A
/// percentile p99 is the value that 99 % of the values do not exceed.
///
/// Returns the type. A percentile is never too low, and at most 1 part in
/// `2^precision_bits` too high. 5 bits use about 15 KiB. The compiler stops if
/// `precision_bits` is not from 1 to 16.
///
/// ```zig
/// var latency: stdx.math.Histogram(5) = .{};
/// for (1..11) |value| latency.add(value);
/// // latency.percentile(50).? is 5
/// ```
pub fn Histogram(
    /// From 1 to 16. More bits give a smaller error and use more memory.
    comptime precision_bits: u6,
) type {
    comptime std.debug.assert(precision_bits >= 1 and precision_bits <= 16);

    return struct {
        const Self = @This();
        /// The number of buckets for each power of 2, which sets the largest error.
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

        /// Adds one value.
        ///
        /// ```zig
        /// // Record the time of each database call, to find slow calls later.
        /// var calls: stdx.math.Histogram(5) = .{};
        /// // Each time is in microseconds. The memory use does not grow.
        /// calls.add(40);
        /// calls.add(55);
        /// calls.add(9_000);
        /// // The count, the sum and the range are exact.
        /// std.debug.assert(calls.count == 3);
        /// std.debug.assert(calls.sum == 9_095 and calls.max == 9_000);
        /// ```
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

        /// Adds all the values of another histogram.
        ///
        /// ```zig
        /// // Each worker thread has its own histogram, so it needs no lock.
        /// var worker_a: stdx.math.Histogram(5) = .{};
        /// var worker_b: stdx.math.Histogram(5) = .{};
        /// worker_a.add(3);
        /// worker_b.add(8);
        /// worker_b.add(21);
        /// // To report on all workers, merge them into an empty histogram.
        /// var total: stdx.math.Histogram(5) = .{};
        /// total.merge(&worker_a);
        /// total.merge(&worker_b);
        /// std.debug.assert(total.count == 3 and total.max == 21);
        /// ```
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

        /// Finds the value that `percent` of the values do not exceed.
        ///
        /// Returns that value, or `null` when there are no values. Stops the program if
        /// `percent` is not from 0 to 100.
        ///
        /// ```zig
        /// // Find the time that 99 % of requests do not exceed.
        /// var times: stdx.math.Histogram(7) = .{};
        /// // There is no answer before the first value.
        /// std.debug.assert(times.percentile(99) == null);
        /// // Add 100 times, from 1 ms to 100 ms.
        /// for (1..101) |ms| times.add(ms);
        /// // 99 of the 100 values are 99 or less.
        /// std.debug.assert(times.percentile(99).? == 99);
        /// ```
        pub fn percentile(
            /// The histogram to read.
            histogram: *const Self,
            /// From 0 to 100, such as 99.
            percent: f64,
        ) ?u64 {
            debug.assert(percent >= 0 and percent <= 100, "percent is {d}, not 0 to 100", .{percent});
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

        /// Returns the mean, or `null` when there are no values. It comes from the exact sum,
        /// not from the buckets.
        ///
        /// ```zig
        /// // Find the average size of the messages on a connection.
        /// var sizes: stdx.math.Histogram(5) = .{};
        /// // There is no mean before the first message.
        /// std.debug.assert(sizes.mean() == null);
        /// sizes.add(100);
        /// sizes.add(1_001);
        /// // The mean comes from the sum, so the buckets add no error.
        /// std.debug.assert(sizes.mean().? == 550.5);
        /// ```
        pub fn mean(
            /// The histogram to read.
            histogram: *const Self,
        ) ?f64 {
            if (histogram.count == 0) return null;

            const sum: f64 = @floatFromInt(histogram.sum);

            return sum / asFloat(histogram.count);
        }

        /// Finds the bucket of a value. Small values have one bucket each. A larger value
        /// keeps only its highest `precision_bits + 1` bits, so the buckets get wider as
        /// the values grow.
        ///
        /// Returns the index of the bucket.
        fn bucketIndex(
            /// The value that the histogram records.
            value: u64,
        ) usize {
            if (value < 2 * steps) return @intCast(value);

            const shift = std.math.log2_int(u64, value) - precision_bits;

            return @as(usize, shift) * steps + @as(usize, @intCast(value >> shift));
        }

        /// The reverse of `bucketIndex`: the largest value that goes into a bucket. A
        /// percentile reports this number.
        ///
        /// Returns the value.
        fn upperBound(
            /// The index of the bucket.
            index: usize,
        ) u64 {
            if (index < 2 * steps) return index;

            const shift: u6 = @intCast(index / steps - 1);
            const top: u64 = index - @as(usize, shift) * steps;

            return (top << shift) | ((@as(u64, 1) << shift) - 1);
        }
    };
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

    /// Adds one sample. Stops the program if `weight` is not above 0 and at most 1.
    ///
    /// ```zig
    /// // Smooth the readings of a temperature sensor.
    /// var temperature: stdx.math.MovingAverage = .{ .weight = 0.25 };
    /// // The first reading sets the average.
    /// temperature.add(20);
    /// std.debug.assert(temperature.value.? == 20);
    /// // A later reading moves the average a quarter of the way to the reading.
    /// temperature.add(28);
    /// std.debug.assert(temperature.value.? == 22);
    /// ```
    pub fn add(
        /// The average to change.
        average: *MovingAverage,
        /// The new value.
        sample: f64,
    ) void {
        debug.assert(average.weight > 0 and average.weight <= 1, "weight is {d}, not above 0 and at most 1", .{average.weight});

        const old = average.value orelse sample;
        average.value = old + average.weight * (sample - old);
    }
};

/// Makes a type that counts the events in the last `slot_count` periods. The
/// caller gives the time, from a clock that does not go back.
///
/// Returns the type. The compiler stops if `slot_count` is 0. `add`, `total` and
/// `perSecond` divide by `slot_ns`, so a `slot_ns` of 0 is not permitted.
///
/// ```zig
/// var requests: stdx.math.RateCounter(10) = .{ .slot_ns = std.time.ns_per_s };
/// requests.add(0, 50);
/// // 50 events in a window of 10 seconds.
/// // requests.perSecond(0) is 5
/// ```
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

        /// Counts events at a given time.
        ///
        /// ```zig
        /// // Count the bytes that a server sends, in a window of 4 seconds.
        /// var sent: stdx.math.RateCounter(4) = .{ .slot_ns = std.time.ns_per_s };
        /// // Give the time of each event and the number of events.
        /// sent.add(0, 500);
        /// sent.add(1 * std.time.ns_per_s, 300);
        /// std.debug.assert(sent.total(1 * std.time.ns_per_s) == 800);
        /// // At second 4, the period of the first event is out of the window.
        /// sent.add(4 * std.time.ns_per_s, 100);
        /// std.debug.assert(sent.total(4 * std.time.ns_per_s) == 400);
        /// ```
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

        /// Returns the number of events in the window that ends at `now_ns`. It also
        /// removes the old periods.
        ///
        /// ```zig
        /// // Block a user who fails to log in too often in one minute.
        /// var failures: stdx.math.RateCounter(6) = .{ .slot_ns = 10 * std.time.ns_per_s };
        /// failures.add(0, 3);
        /// failures.add(30 * std.time.ns_per_s, 2);
        /// // Ask with the current time, so that old failures do not count.
        /// std.debug.assert(failures.total(30 * std.time.ns_per_s) == 5);
        /// std.debug.assert(failures.total(60 * std.time.ns_per_s) == 2);
        /// ```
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

        /// Returns the events each second in the window. The newest period is not
        /// complete, so the result can be a little low.
        ///
        /// ```zig
        /// // Show the load of a server in requests for each second.
        /// var requests: stdx.math.RateCounter(10) = .{ .slot_ns = std.time.ns_per_s };
        /// // 200 requests arrive in the first second.
        /// requests.add(0, 200);
        /// // The window is 10 seconds, so the rate is 200 / 10.
        /// std.debug.assert(requests.perSecond(0) == 20);
        /// ```
        pub fn perSecond(
            /// The counter to read and update.
            counter: *Self,
            /// The current time in nanoseconds.
            now_ns: u64,
        ) f64 {
            const window_ns = asFloat(counter.slot_ns) * slot_count;

            return asFloat(counter.total(now_ns)) * std.time.ns_per_s / window_ns;
        }

        /// Empties the periods that the window moved past, so that old events do not count
        /// in the rate. It does nothing when the time is still in the newest period.
        ///
        /// Changes the counter in place.
        fn advance(
            /// The counter to update.
            counter: *Self,
            /// The time now, in nanoseconds.
            now_ns: u64,
        ) void {
            const now = now_ns / counter.slot_ns;
            if (now <= counter.newest) return;

            for (0..@min(now - counter.newest, slot_count)) |step| {
                counter.slots[(counter.newest + 1 + step) % slot_count] = 0;
            }
            counter.newest = now;
        }
    };
}

/// Which value `SlidingExtreme` keeps.
///
/// ```zig
/// // Track the lowest price of the last 60 trades.
/// var low: stdx.math.SlidingExtreme(u32, 60, .smallest) = .{};
/// low.add(105);
/// low.add(98);
/// low.add(110);
/// std.debug.assert(low.get().? == 98);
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
/// Returns the type. The compiler stops if `window` is 0.
///
/// ```zig
/// var worst: stdx.math.SlidingExtreme(u32, 2, .largest) = .{};
/// worst.add(9);
/// worst.add(3);
/// // worst.get().? is 9
/// worst.add(1); // 9 leaves the window
/// // worst.get().? is 3
/// ```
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
        /// A value that can still become the result, with its position in the order
        /// of the `add` calls.
        const Entry = struct { value: T, number: u64 };

        /// Internal. The values that can still become the result, best first.
        entries: [window]Entry = undefined,
        /// Internal. The index of the best entry.
        head: usize = 0,
        /// Internal. The number of entries.
        len: usize = 0,
        /// The number of values so far.
        added: u64 = 0,

        /// Adds the next value.
        ///
        /// ```zig
        /// // Keep the peak memory use of the last 3 samples.
        /// var peak: stdx.math.SlidingExtreme(u32, 3, .largest) = .{};
        /// // Add each sample in MiB.
        /// for ([_]u32{ 900, 200, 300 }) |mib| peak.add(mib);
        /// std.debug.assert(peak.get().? == 900);
        /// // The next sample pushes 900 out of the window.
        /// peak.add(250);
        /// std.debug.assert(peak.get().? == 300);
        /// ```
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

        /// Returns the smallest or largest value in the window, or `null` before the
        /// first value.
        ///
        /// ```zig
        /// // Find the weakest signal of the last 5 readings.
        /// var weakest: stdx.math.SlidingExtreme(i8, 5, .smallest) = .{};
        /// // There is no result before the first reading.
        /// std.debug.assert(weakest.get() == null);
        /// weakest.add(-60);
        /// weakest.add(-85);
        /// weakest.add(-70);
        /// // The window does not have to be full.
        /// std.debug.assert(weakest.get().? == -85);
        /// ```
        pub fn get(
            /// The window to read.
            sliding: *const Self,
        ) ?T {
            if (sliding.len == 0) return null;

            return sliding.entries[sliding.head].value;
        }

        /// Finds an entry of the queue, which is a ring in a fixed array.
        ///
        /// Returns a pointer to the entry.
        fn at(
            /// The window.
            sliding: *Self,
            /// The place in the queue. 0 is the oldest entry that is kept.
            offset: usize,
        ) *Entry {
            return &sliding.entries[(sliding.head + offset) % window];
        }

        /// Tells if a new value takes the place of an older one. It means "smaller" or
        /// "larger", as the `kind` of the window says.
        ///
        /// Returns `true` when `a` wins over `b`.
        fn better(
            /// The first value.
            a: T,
            /// The second value.
            b: T,
        ) bool {
            return switch (kind) {
                .smallest => a < b,
                .largest => a > b,
            };
        }
    };
}

/// Makes a type that keeps a fair sample of a stream of unknown length. Each item
/// of the stream has the same chance to be in the sample.
///
/// Returns the type. The compiler stops if `capacity` is 0.
///
/// ```zig
/// var prng: std.Random.DefaultPrng = .init(1);
/// var sample: stdx.math.Reservoir(u32, 3) = .{};
/// for (0..100) |item| sample.add(prng.random(), @intCast(item));
/// // sample.items().len is 3
/// ```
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

        /// Offers one item of the stream to the sample.
        ///
        /// ```zig
        /// // Keep 100 request identifiers for a later check, from a stream of any length.
        /// var prng: std.Random.DefaultPrng = .init(1);
        /// var sample: stdx.math.Reservoir(u64, 100) = .{};
        /// // Offer each identifier one time. The sample decides whether to keep it.
        /// for (0..10_000) |id| sample.add(prng.random(), id);
        /// // The sample stays at its size, and it knows the length of the stream.
        /// std.debug.assert(sample.items().len == 100);
        /// std.debug.assert(sample.seen == 10_000);
        /// ```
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

        /// Returns the items of the sample. The slice points into `reservoir` and
        /// changes with the next `add`.
        ///
        /// ```zig
        /// // Read the sample when the stream is shorter than the sample.
        /// var prng: std.Random.DefaultPrng = .init(1);
        /// var sample: stdx.math.Reservoir(u8, 8) = .{};
        /// for ("abc") |byte| sample.add(prng.random(), byte);
        /// // The result has only the items that arrived, in their order.
        /// std.debug.assert(std.mem.eql(u8, sample.items(), "abc"));
        /// ```
        pub fn items(
            /// The sample to read.
            reservoir: *const Self,
        ) []const T {
            return reservoir.buffer[0..@intCast(@min(reservoir.seen, capacity))];
        }
    };
}

/// Makes a type that keeps the items that occur most often (Space-Saving). An item
/// that occurs more than `total / capacity` times is always in the table.
///
/// Returns the type. The compiler stops if `capacity` is 0.
///
/// ```zig
/// var top: stdx.math.TopK(u16, 2) = .{};
/// for ([_]u16{ 200, 404, 200, 200 }) |status| top.add(status);
/// // top.sorted()[0].key is 200
/// ```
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
        ///     // `count` is never too low, and at most `excess` too high.
        ///     std.log.info("{d}: {d}, {d}", .{ entry.key, entry.count, entry.excess });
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

        /// Counts one item. The time is linear in `capacity`.
        ///
        /// ```zig
        /// // Show each frequent error code with the limits of its true count.
        /// var errors: stdx.math.TopK(u16, 2) = .{};
        /// for ([_]u16{ 500, 500, 500, 404, 403 }) |code| errors.add(code);
        /// // The table is full, so 403 takes the place of 404.
        /// const second = errors.sorted()[1];
        /// std.debug.assert(second.key == 403);
        /// // The true count is from `count - excess` to `count`.
        /// std.debug.assert(second.count == 2 and second.excess == 1);
        /// ```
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

        /// Sorts the table by count, largest first.
        ///
        /// Returns the entries. The slice points into `top` and changes with the next `add`.
        ///
        /// ```zig
        /// // Find the client that sends the most requests.
        /// var clients: stdx.math.TopK(u32, 16) = .{};
        /// // Add the identifier of the client for each request.
        /// for ([_]u32{ 7, 3, 9, 3, 3, 7 }) |client| clients.add(client);
        /// // Each add is one step of a count.
        /// const busiest = clients.sorted()[0];
        /// std.debug.assert(busiest.key == 3 and busiest.count == 3);
        /// ```
        pub fn sorted(
            /// The table. The method changes its order.
            top: *Self,
        ) []const Entry {
            const entries = top.buffer[0..top.len];
            std.mem.sort(Entry, entries, {}, moreOften);

            return entries;
        }

        /// The sort order of the entries: the most frequent one comes first.
        ///
        /// Returns `true` when `a` goes before `b`.
        fn moreOften(
            /// Not used. The sort function passes it.
            _: void,
            /// The first entry.
            a: Entry,
            /// The second entry.
            b: Entry,
        ) bool {
            return a.count > b.count;
        }
    };
}

/// Makes a type that estimates the number of different items (HyperLogLog). It
/// uses `2^precision` bytes, and the usual error is `1.04 / sqrt(2^precision)`.
///
/// Returns the type. The compiler stops if `precision` is not from 7 to 18.
///
/// ```zig
/// var users: stdx.math.HyperLogLog(12) = .{};
/// users.add("ana");
/// users.add("ben");
/// users.add("ana");
/// // users.estimate() is about 2
/// ```
pub fn HyperLogLog(
    /// From 7 to 18. 12 uses 4 KiB and has an error of about 1.6 %.
    comptime precision: u5,
) type {
    comptime std.debug.assert(precision >= 7 and precision <= 18);

    return struct {
        const Self = @This();
        /// The number of registers, `2^precision`. Each register uses 1 byte.
        const register_count = 1 << precision;

        /// Internal. The largest rank that each register saw.
        registers: [register_count]u8 = @splat(0),

        /// Adds one item. An item that occurs again does not change the result.
        ///
        /// ```zig
        /// // List the most used words of a text, in order.
        /// var words: stdx.math.TopK(u8, 8) = .{};
        /// // A number stands for each word here.
        /// for ([_]u8{ 1, 2, 3, 2, 3, 3 }) |word| words.add(word);
        /// // Sort the table, then read it from the start.
        /// const ranked = words.sorted();
        /// std.debug.assert(ranked.len == 3);
        /// std.debug.assert(ranked[0].key == 3 and ranked[2].key == 1);
        /// ```
        pub fn add(
            /// The estimator to change.
            log: *Self,
            /// The item.
            bytes: []const u8,
        ) void {
            log.addHash(std.hash.Wyhash.hash(0, bytes));
        }

        /// Adds one item from its hash.
        ///
        /// ```zig
        /// // Count the different visitors of a site, without a list of them.
        /// var visitors: stdx.math.HyperLogLog(12) = .{};
        /// // Add the address of each visit. A second visit changes nothing.
        /// visitors.add("10.0.0.1");
        /// visitors.add("10.0.0.2");
        /// visitors.add("10.0.0.1");
        /// // The result is an estimate, so round it for a report.
        /// std.debug.assert(@round(visitors.estimate()) == 2);
        /// ```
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

        /// Adds all the items of another estimator.
        ///
        /// ```zig
        /// // Count different pairs of user and page. Hash the two parts together.
        /// var pairs: stdx.math.HyperLogLog(12) = .{};
        /// var hasher: std.hash.Wyhash = .init(0);
        /// hasher.update("user-7");
        /// hasher.update("/home");
        /// // Give the hash to the estimator. It does not hash the value again.
        /// pairs.addHash(hasher.final());
        /// std.debug.assert(@round(pairs.estimate()) == 1);
        /// ```
        pub fn merge(
            /// The estimator to change.
            log: *Self,
            /// The estimator to add. It does not change.
            other: *const Self,
        ) void {
            for (&log.registers, other.registers) |*mine, theirs| mine.* = @max(mine.*, theirs);
        }

        /// Returns the estimated number of different items.
        ///
        /// ```zig
        /// // Count the different visitors of two days together.
        /// var monday: stdx.math.HyperLogLog(12) = .{};
        /// var tuesday: stdx.math.HyperLogLog(12) = .{};
        /// monday.add("ana");
        /// monday.add("ben");
        /// tuesday.add("ben");
        /// tuesday.add("eva");
        /// // A visitor who came on both days counts one time.
        /// monday.merge(&tuesday);
        /// std.debug.assert(@round(monday.estimate()) == 3);
        /// ```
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
    };
}

/// Makes a type that counts how often each item occurs, approximately, in a fixed
/// size (count-min sketch). A count is never too low.
///
/// Returns the type. The compiler stops if `width` or `depth` is 0.
///
/// ```zig
/// var hits: stdx.math.CountMin(256, 4) = .{};
/// hits.add("/home", 3);
/// // true: hits.count("/home") >= 3
/// ```
pub fn CountMin(
    /// The cells in each row. It must not be 0. More cells give fewer errors.
    comptime width: usize,
    /// The number of rows. It must not be 0. More rows make a large error less likely.
    comptime depth: usize,
) type {
    comptime std.debug.assert(width > 0 and depth > 0);

    return struct {
        const Self = @This();

        /// The counters.
        rows: [depth][width]u64 = @splat(@splat(0)),

        /// Counts an item. A counter stops at the largest `u64`.
        ///
        /// ```zig
        /// // Count the downloads of each file, without a map that grows.
        /// var downloads: stdx.math.CountMin(1024, 4) = .{};
        /// // Give the name of the item and how often it occurred.
        /// downloads.add("setup.exe", 1);
        /// downloads.add("setup.exe", 5);
        /// downloads.add("notes.txt", 2);
        /// // Other items can make a count too high, but never too low.
        /// std.debug.assert(downloads.count("setup.exe") >= 6);
        /// ```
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

        /// Returns how often the item occurred. It can be too high, but not too low.
        ///
        /// ```zig
        /// // Refuse a client that already sent too many requests.
        /// var sent: stdx.math.CountMin(1024, 4) = .{};
        /// sent.add("client-9", 120);
        /// // The count can be too high, so set the limit with a margin.
        /// const refuse = sent.count("client-9") > 100;
        /// std.debug.assert(refuse);
        /// // An empty sketch gives 0 for each item.
        /// const empty: stdx.math.CountMin(64, 2) = .{};
        /// std.debug.assert(empty.count("client-9") == 0);
        /// ```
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

        /// Adds all the counts of another sketch.
        ///
        /// ```zig
        /// // Two servers count requests for each path. Each has its own sketch.
        /// var east: stdx.math.CountMin(1024, 4) = .{};
        /// var west: stdx.math.CountMin(1024, 4) = .{};
        /// east.add("/search", 30);
        /// west.add("/search", 12);
        /// // Merge the sketches. Their width and depth must be the same.
        /// east.merge(&west);
        /// std.debug.assert(east.count("/search") >= 42);
        /// ```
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
    };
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

    /// Adds one point.
    ///
    /// ```zig
    /// // Find how the time of a copy grows with the size of the data.
    /// var copy: stdx.math.LinearFit = .{};
    /// // Give one point for each measurement: size in MiB, then time in ms.
    /// copy.add(1, 3);
    /// copy.add(2, 5);
    /// copy.add(4, 9);
    /// // The line keeps only the running totals, not the points.
    /// std.debug.assert(copy.count == 3);
    /// std.debug.assert(@abs(copy.slope().? - 2) < 1e-9);
    /// ```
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

    /// Returns how much `y` grows when `x` grows by 1, or `null` until there are two
    /// different values of `x`.
    ///
    /// ```zig
    /// // Find the time for each item from the times of two batch sizes.
    /// var batch: stdx.math.LinearFit = .{};
    /// batch.add(100, 250);
    /// // One size is not sufficient to give a line.
    /// std.debug.assert(batch.slope() == null);
    /// batch.add(300, 650);
    /// // Each item adds 2 time units.
    /// std.debug.assert(batch.slope().? == 2);
    /// ```
    pub fn slope(
        /// The line to read.
        fit: LinearFit,
    ) ?f64 {
        if (fit.squares_x == 0) return null;

        return fit.products / fit.squares_x;
    }

    /// Returns the value of `y` where `x` is 0, or `null` when `slope` is `null`.
    ///
    /// ```zig
    /// // Split the time of a job into a fixed cost and a cost for each file.
    /// var job: stdx.math.LinearFit = .{};
    /// // Each point is a file count and a time in ms.
    /// job.add(10, 70);
    /// job.add(20, 90);
    /// // The time for 0 files is the fixed cost of the job.
    /// std.debug.assert(job.intercept().? == 50);
    /// std.debug.assert(job.slope().? == 2);
    /// ```
    pub fn intercept(
        /// The line to read.
        fit: LinearFit,
    ) ?f64 {
        return fit.mean_y - (fit.slope() orelse return null) * fit.mean_x;
    }
};

/// Changes a whole number into a float, for the sums of the statistics. A very
/// large number loses some precision.
///
/// Returns the float.
fn asFloat(
    /// A whole number.
    value: anytype,
) f64 {
    return @floatFromInt(value);
}
