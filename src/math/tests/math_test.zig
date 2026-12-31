const std = @import("std");
const math = @import("../math.zig");
const testingx = @import("../../testing/testing.zig");
const testing = std.testing;
const Complex = std.math.Complex(f64);

test "Summary finds the range, mean and spread, and merges" {
    var all: math.Summary = .{};
    var left: math.Summary = .{};
    var right: math.Summary = .{};
    try testing.expectEqual(null, all.variance());

    for ([_]f64{ 2, 4, 4, 4, 5, 5, 7, 9 }, 0..) |value, index| {
        all.add(value);
        if (index < 3) left.add(value) else right.add(value);
    }
    left.merge(right);
    left.merge(.{});

    try testing.expectEqual(2, all.min);
    try testing.expectEqual(9, all.max);
    try testing.expectApproxEqAbs(5, all.mean, 1e-12);
    try testing.expectApproxEqAbs(32.0 / 7.0, all.variance().?, 1e-12);
    try testing.expectEqual(8, left.count);
    try testing.expectApproxEqAbs(all.variance().?, left.variance().?, 1e-12);
}

test "Histogram percentiles are exact for small values" {
    var histogram: math.Histogram(7) = .{};
    try testing.expectEqual(null, histogram.percentile(50));

    for (1..101) |value| histogram.add(value);

    try testing.expectEqual(1, histogram.percentile(0));
    try testing.expectEqual(50, histogram.percentile(50));
    try testing.expectEqual(99, histogram.percentile(99));
    try testing.expectApproxEqAbs(50.5, histogram.mean().?, 1e-12);
}

test "Histogram keeps the error limit for all of u64" {
    try testingx.check({}, checkErrorLimit, .{});
}

fn checkErrorLimit(_: void, gen: *testingx.Gen) !void {
    const value = gen.value(u64) >> gen.value(u6);
    var histogram: math.Histogram(5) = .{};
    var other: math.Histogram(5) = .{};
    histogram.add(value);
    other.add(std.math.maxInt(u64));
    histogram.merge(&other);
    const found = histogram.percentile(50).?;

    try testing.expect(found >= value and found - value <= value / 32);
}

test "MovingAverage and RateCounter" {
    var average: math.MovingAverage = .{ .weight = 0.5 };
    average.add(10);
    average.add(20);
    try testing.expectEqual(15, average.value.?);

    var rate: math.RateCounter(4) = .{ .slot_ns = std.time.ns_per_s };
    rate.add(0, 8);
    rate.add(std.time.ns_per_s, 4);
    try testing.expectEqual(3, rate.perSecond(3 * std.time.ns_per_s));
    try testing.expectEqual(4, rate.total(4 * std.time.ns_per_s));
    try testing.expectEqual(0, rate.total(1000 * std.time.ns_per_s));
}

test "SlidingExtreme agrees with a full search" {
    try testingx.check({}, checkSlidingExtreme, .{ .runs = 100 });
}

fn checkSlidingExtreme(_: void, gen: *testingx.Gen) !void {
    var values: [500]u8 = undefined;
    var smallest: math.SlidingExtreme(u8, 7, .smallest) = .{};
    var largest: math.SlidingExtreme(u8, 7, .largest) = .{};
    try testing.expectEqual(null, smallest.get());

    for (&values, 0..) |*value, index| {
        if (!gen.more()) break;

        value.* = gen.intRangeAtMost(u8, 0, 19);
        smallest.add(value.*);
        largest.add(value.*);
        const window = values[index -| 6 .. index + 1];

        try testing.expectEqual(std.mem.min(u8, window), smallest.get().?);
        try testing.expectEqual(std.mem.max(u8, window), largest.get().?);
    }
}

test "Reservoir gives each item the same chance" {
    var prng: std.Random.DefaultPrng = .init(3);
    var chosen: [10]u32 = @splat(0);

    for (0..10_000) |_| {
        var reservoir: math.Reservoir(usize, 2) = .{};
        for (0..chosen.len) |item| reservoir.add(prng.random(), item);
        for (reservoir.items()) |item| chosen[item] += 1;
    }

    for (chosen) |count| try testing.expect(count > 1800 and count < 2200);
}

test "TopK keeps the frequent items" {
    var top: math.TopK(u32, 3) = .{};
    for (0..100) |index| {
        top.add(1);
        if (index % 2 == 0) top.add(2);
        top.add(@intCast(100 + index));
    }

    const entries = top.sorted();
    try testing.expectEqual(1, entries[0].key);
    try testing.expect(entries[0].count >= 100 and entries[0].count - entries[0].excess <= 100);
}

test "HyperLogLog and CountMin estimate a large stream" {
    var left: math.HyperLogLog(12) = .{};
    var right: math.HyperLogLog(12) = .{};
    var sketch: math.CountMin(1024, 4) = .{};
    try testing.expectEqual(0, left.estimate());

    for (0..50_000) |index| {
        const item: u64 = index;
        const bytes = std.mem.asBytes(&item);
        if (index % 2 == 0) left.add(bytes) else right.add(bytes);
        if (index < 100) sketch.add(bytes, index);
    }
    left.merge(&right);
    try testing.expectApproxEqRel(50_000, left.estimate(), 0.05);

    const item: u64 = 99;
    var copy = sketch;
    copy.merge(&sketch);
    try testing.expectEqual(99, sketch.count(std.mem.asBytes(&item)));
    try testing.expectEqual(198, copy.count(std.mem.asBytes(&item)));
}

test "LinearFit finds a line" {
    var fit: math.LinearFit = .{};
    fit.add(1, 5);
    try testing.expectEqual(null, fit.slope());

    fit.add(2, 7);
    fit.add(5, 13);
    try testing.expectApproxEqAbs(2, fit.slope().?, 1e-12);
    try testing.expectApproxEqAbs(3, fit.intercept().?, 1e-12);
}

test "mulDiv" {
    const max = std.math.maxInt(u64);

    try testing.expectEqual(max, try math.mulDiv(u64, max, max, max, .down));
    try testing.expectEqual(3, try math.mulDiv(u64, 7, 1, 2, .down));
    try testing.expectEqual(4, try math.mulDiv(u64, 7, 1, 2, .up));
    try testing.expectEqual(4, try math.mulDiv(u64, 7, 1, 2, .nearest));
    try testing.expectEqual(2, try math.mulDiv(u64, 7, 1, 3, .nearest));
    try testing.expectError(error.Overflow, math.mulDiv(u64, max, 2, 1, .down));
    try testing.expectError(error.DivisionByZero, math.mulDiv(u64, 1, 1, 0, .down));
}

test "select agrees with a sort" {
    try testingx.check({}, checkSelect, .{});
}

fn checkSelect(_: void, gen: *testingx.Gen) !void {
    var items: [200]u16 = undefined;
    var len: usize = 0;
    while (len < items.len and gen.more()) : (len += 1) items[len] = gen.intRangeAtMost(u16, 0, 29);
    var sorted = items;
    std.mem.sort(u16, sorted[0..len], {}, std.sort.asc(u16));
    // A rank of `len` is past the end.
    const rank = gen.index(len + 1);
    const expected: ?u16 = if (rank < len) sorted[rank] else null;

    try testing.expectEqual(expected, math.select(u16, items[0..len], rank));
}

test "prefixSums and Fenwick give the same range sums" {
    const values = [_]i64{ 3, -1, 4, 1, -5, 9, 2 };
    var sums: [values.len + 1]i64 = undefined;
    var buffer: [values.len]i64 = undefined;
    try math.prefixSums(i64, &values, &sums);
    const fenwick: math.Fenwick(i64) = .init(&buffer);
    for (values, 0..) |value, index| fenwick.add(index, value);

    for (0..values.len + 1) |start| {
        for (start..values.len + 1) |end| {
            try testing.expectEqual(sums[end] - sums[start], fenwick.range(start, end));
        }
    }
    var small: [3]u8 = undefined;
    try testing.expectError(error.Overflow, math.prefixSums(u8, &.{ 200, 100 }, &small));
}

test "reduce, CompensatedSum and the ranges" {
    try testing.expectEqual(0, math.reduce(0, 10));
    try testing.expectEqual(9, math.reduce(std.math.maxInt(u64), 10));

    var sum: math.CompensatedSum(f64) = .{};
    for ([_]f64{ 1, 1e100, 1, -1e100 }) |value| sum.add(value);
    try testing.expectEqual(2, sum.total());

    try testing.expectEqual(0.5, math.inverseLerp(f64, 10, 20, 15));
    try testing.expectEqual(50, math.remap(f64, 5, .{ 0, 10 }, .{ 0, 100 }));
    try testing.expectEqual(0, math.smoothstep(f64, 0, 1, -3));
    try testing.expectEqual(0.5, math.smoothstep(f64, 0, 1, 0.5));
}

test "Fixed" {
    const Q = math.Fixed(i32, 16);
    const a: Q = try .fromFloat(1.5);
    const b: Q = try .fromInt(-4);

    try testing.expectEqual(-2.5, (try a.add(b)).toFloat());
    try testing.expectEqual(5.5, (try a.sub(b)).toFloat());
    try testing.expectEqual(-6, (try a.mul(b)).toFloat());
    try testing.expectEqual(-0.375, (try a.div(b)).toFloat());
    try testing.expectError(error.DivisionByZero, a.div(try .fromInt(0)));
    try testing.expectError(error.Overflow, Q.fromInt(40_000));
    try testing.expectError(error.Overflow, Q.fromFloat(std.math.nan(f64)));
}

test "powMod, inverseMod and isPrime" {
    try testing.expectEqual(24, math.powMod(2, 10, 1000));
    try testing.expectEqual(0, math.powMod(2, 10, 1));
    try testing.expectEqual(4, math.inverseMod(3, 11).?);
    try testing.expectEqual(null, math.inverseMod(6, 9));

    for (0..2000) |value| {
        var divisors: usize = 0;
        for (1..value + 1) |divisor| divisors += @intFromBool(value % divisor == 0);
        try testing.expectEqual(divisors == 2, math.isPrime(value));
    }
    try testing.expect(math.isPrime(18_446_744_073_709_551_557)); // the largest u64 prime
    try testing.expect(!math.isPrime(3_215_031_751)); // passes the bases 2, 3, 5 and 7

    // Each passes a part of the Baillie-PSW test: the base 2 round, then the Lucas
    // test. The last one is the square of the largest `u32` prime.
    const liars = [_]u64{
        2047,       3277,                       4033,                      8321,
        989,        3239,                       5777,                      10877,
        75_077,     1_194_649,                  3_825_123_056_546_413_051, 341_550_071_728_321,
        12_327_121, 18_446_744_030_759_878_681,
    };
    for (liars) |value| try testing.expect(!math.isPrime(value));
}

test "Morton codes" {
    var prng: std.Random.DefaultPrng = .init(5);
    const random = prng.random();

    try testing.expectEqual(0b1001, math.mortonEncode2(1, 2));
    try testing.expectEqual(0b10111, math.mortonEncode3(1, 3, 1));
    for (0..1000) |_| {
        const flat = [2]u32{ random.int(u32), random.int(u32) };
        const deep = [3]u21{ random.int(u21), random.int(u21), random.int(u21) };

        try testing.expectEqual(flat, math.mortonDecode2(math.mortonEncode2(flat[0], flat[1])));
        try testing.expectEqual(deep, math.mortonDecode3(math.mortonEncode3(deep[0], deep[1], deep[2])));
    }
}

fn parabola(offset: f64, x: f64) f64 {
    return x * x - offset;
}

fn slope(_: f64, x: f64) f64 {
    return 2 * x;
}

test "roots and integrals" {
    const root = std.math.sqrt2;

    try testing.expectApproxEqAbs(root, try math.bisect(@as(f64, 2), parabola, 0, 2, 1e-12), 1e-9);
    try testing.expectApproxEqAbs(root, try math.newton(@as(f64, 2), parabola, slope, 1, 1e-12), 1e-9);
    try testing.expectError(error.NoSignChange, math.bisect(@as(f64, 2), parabola, 2, 3, 1e-12));
    try testing.expectError(error.NoConvergence, math.newton(@as(f64, -1), parabola, slope, 1, 1e-12));
    try testing.expectApproxEqAbs(9, math.integrate(@as(f64, 0), parabola, 0, 3, 2), 1e-12);
    try testing.expectEqual(6, math.integrateSamples(&.{ 1, 3, 5 }, 1));
}

test "fft finds a frequency and inverseFft reverses it" {
    var samples: [16]Complex = undefined;
    for (&samples, 0..) |*sample, index| {
        const turn = 2 * std.math.pi * 3 * @as(f64, @floatFromInt(index)) / 16;
        sample.* = .init(@cos(turn), 0);
    }
    const original = samples;

    try math.fft(&samples);
    for (samples, 0..) |sample, index| {
        const wanted: f64 = if (index == 3 or index == 13) 8 else 0;
        try testing.expectApproxEqAbs(wanted, sample.magnitude(), 1e-9);
    }
    try math.inverseFft(&samples);
    for (samples, original) |sample, before| {
        try testing.expectApproxEqAbs(before.re, sample.re, 1e-12);
    }

    try testing.expectError(error.InvalidLength, math.fft(samples[0..3]));
    try testing.expectError(error.InvalidLength, math.fft(samples[0..0]));
}

test "Matrix" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    const wide: math.Matrix(f64, 2, 3) = .fromRows(.{ .{ 1, 0, 2 }, .{ 0, 1, 3 } });

    const product = a.mul(wide);
    try testing.expectEqual(@Vector(3, f64){ 1, 2, 8 }, product.data[0]);
    try testing.expectEqual(@Vector(3, f64){ 3, 4, 18 }, product.data[1]);
    try testing.expectEqual(@Vector(2, f64){ 5, 11 }, a.apply(.{ 1, 2 }));
    try testing.expectEqual(@Vector(2, f64){ 1, 3 }, a.transpose().data[0]);
    try testing.expectEqual(-2, a.determinant());
    try testing.expectEqual(a.scale(2), a.add(a));
    try testing.expectEqual(Mat2.zero, a.sub(a));

    const round = a.mul(a.inverse().?);
    for (round.data, Mat2.identity().data) |row, wanted| {
        try testing.expect(math.length(row - wanted) < 1e-12);
    }
    const singular: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 2, 4 } });
    try testing.expectEqual(null, singular.inverse());
    try testing.expectEqual(0, singular.determinant());
}

test "vectors and Quaternion" {
    const Vec3 = @Vector(3, f64);
    const Q = math.Quaternion(f64);
    const x: Vec3 = .{ 1, 0, 0 };
    const y: Vec3 = .{ 0, 1, 0 };

    try testing.expectEqual(Vec3{ 0, 0, 1 }, math.cross(f64, x, y));
    try testing.expectEqual(5, math.length(Vec3{ 3, 4, 0 }));
    try testing.expectEqual(null, math.normalise(Vec3{ 0, 0, 0 }));

    const quarter: Q = .fromAxisAngle(.{ 0, 0, 2 }, std.math.pi / 2.0);
    try testing.expect(math.length(quarter.rotate(x) - y) < 1e-12);
    try testing.expect(math.length(quarter.mul(quarter).rotate(x) + x) < 1e-12);
    try testing.expect(math.length(quarter.conjugate().rotate(y) - x) < 1e-12);
    try testing.expect(math.length(Q.identity.rotate(x) - x) < 1e-12);
}

test "Geometry edges follow the y direction" {
    const screen = math.Geometry(f32, .{});
    const world = math.Geometry(f32, .{ .y_direction = .up });
    const a = screen.rect(1, 2, 10, 20);
    const b = world.rect(1, 2, 10, 20);

    try testing.expectEqual(2, a.top());
    try testing.expectEqual(22, a.bottom());
    try testing.expectEqual(22, b.top());
    try testing.expectEqual(2, b.bottom());
    try testing.expectEqual(screen.Point{ .x = 1, .y = 2 }, a.topLeft());
    try testing.expectEqual(screen.Point{ .x = 11, .y = 22 }, a.bottomRight());
    try testing.expectEqual(world.Point{ .x = 1, .y = 22 }, b.topLeft());
    try testing.expect(screen.Rect != world.Rect);
}

test "Geometry edges option decides if a border is inside" {
    const open = math.Geometry(i32, .{});
    const closed = math.Geometry(i32, .{ .edges = .closed });

    try testing.expect(open.rect(0, 0, 10, 10).contains(.{ .x = 0, .y = 9 }));
    try testing.expect(!open.rect(0, 0, 10, 10).contains(.{ .x = 10, .y = 5 }));
    try testing.expect(closed.rect(0, 0, 10, 10).contains(.{ .x = 10, .y = 10 }));

    try testing.expectEqual(null, open.rect(0, 0, 10, 10).intersection(open.rect(10, 0, 5, 5)));
    try testing.expect(closed.rect(0, 0, 10, 10).intersects(closed.rect(10, 0, 5, 5)));
    try testing.expect(!closed.rect(0, 0, 10, 10).intersects(closed.rect(11, 0, 5, 5)));
}

test "Geometry intersection, union, inset and centre" {
    const ui = math.Geometry(i32, .{});
    const a = ui.rect(0, 0, 10, 10);
    const b = ui.rect(5, 6, 10, 10);

    try testing.expectEqual(ui.rect(5, 6, 5, 4), a.intersection(b).?);
    try testing.expectEqual(ui.rect(0, 0, 15, 16), a.unionWith(b));
    try testing.expectEqual(a, a.unionWith(ui.rect(50, 50, 0, 0)));
    try testing.expectEqual(a, ui.rect(50, 50, 0, 0).unionWith(a));
    try testing.expectEqual(ui.rect(2, 2, 6, 6), a.inset(2));
    try testing.expectEqual(ui.rect(-1, -1, 12, 12), a.inset(-1));
    try testing.expectEqual(ui.rect(5, 5, 0, 0), a.inset(20));
    try testing.expectEqual(ui.rect(3, -1, 10, 10), a.offset(3, -1));
    try testing.expectEqual(ui.Point{ .x = 2, .y = 2 }, ui.rect(0, 0, 5, 5).centre());
    try testing.expectEqual(a, ui.Rect.fromCentre(a.centre(), a.size));
    try testing.expectEqual(100, a.size.area());
}

test "Geometry negative_size and tolerance options" {
    const ui = math.Geometry(f64, .{ .negative_size = .normalise, .tolerance = 0.01 });

    try testing.expectEqual(ui.rect(2, 3, 8, 7), ui.rect(10, 10, -8, -7));
    try testing.expect(ui.rect(0, 0, 1, 1).eql(ui.rect(0.005, 0, 1, 0.995)));
    try testing.expect(!ui.rect(0, 0, 1, 1).eql(ui.rect(0.02, 0, 1, 1)));
}

test "mulDiv example" {
    try std.testing.expectEqual(33, try math.mulDiv(u64, 100, 1, 3, .down));
    try std.testing.expectEqual(34, try math.mulDiv(u64, 100, 1, 3, .up));
}

test "select example" {
    var latencies = [_]u32{ 30, 10, 50, 20, 40 };
    try std.testing.expectEqual(30, math.select(u32, &latencies, 2).?); // the median
    try std.testing.expectEqual(null, math.select(u32, &latencies, 5));
}

test "prefixSums example" {
    var sums: [4]u32 = undefined;
    try math.prefixSums(u32, &.{ 5, 1, 4 }, &sums);
    try std.testing.expectEqual(5, sums[3] - sums[1]);
}

test "Fenwick.init example" {
    var buffer: [3]i64 = undefined;
    const tree: math.Fenwick(i64) = .init(&buffer);
    try std.testing.expectEqual(0, tree.prefix(3));
}

test "Fenwick.add example" {
    var buffer: [3]i64 = undefined;
    const tree: math.Fenwick(i64) = .init(&buffer);
    tree.add(1, 7);
    tree.add(1, -2);
    try std.testing.expectEqual(5, tree.range(1, 2));
}

test "Fenwick.prefix example" {
    var buffer: [3]u32 = undefined;
    const tree: math.Fenwick(u32) = .init(&buffer);
    tree.add(0, 4);
    tree.add(2, 1);
    try std.testing.expectEqual(4, tree.prefix(2));
}

test "Fenwick.range example" {
    var buffer: [3]u32 = undefined;
    const tree: math.Fenwick(u32) = .init(&buffer);
    tree.add(1, 3);
    tree.add(2, 4);
    try std.testing.expectEqual(7, tree.range(1, 3));
}

test "Fenwick example" {
    var buffer: [4]u32 = undefined;
    const scores: math.Fenwick(u32) = .init(&buffer);
    scores.add(2, 10);
    try std.testing.expectEqual(10, scores.prefix(4));
}

test "reduce example" {
    const hash = std.hash.Wyhash.hash(0, "user-42");
    try std.testing.expect(math.reduce(hash, 16) < 16);
}

test "CompensatedSum.add example" {
    var sum: math.CompensatedSum(f32) = .{};
    sum.add(0.5);
    try std.testing.expectEqual(0.5, sum.total());
}

test "CompensatedSum.total example" {
    var sum: math.CompensatedSum(f64) = .{};
    sum.add(2);
    sum.add(3);
    try std.testing.expectEqual(5, sum.total());
}

test "CompensatedSum example" {
    var sum: math.CompensatedSum(f64) = .{};
    for ([_]f64{ 1, 1e100, 1, -1e100 }) |value| sum.add(value);
    try std.testing.expectEqual(2, sum.total());
}

test "inverseLerp example" {
    try std.testing.expectEqual(0.25, math.inverseLerp(f32, 0, 8, 2));
}

test "remap example" {
    // A sensor value from 0 to 1023 as volts from 0 to 5.
    try std.testing.expectApproxEqAbs(2.5, math.remap(f64, 511.5, .{ 0, 1023 }, .{ 0, 5 }), 1e-9);
}

test "smoothstep example" {
    try std.testing.expectEqual(0.5, math.smoothstep(f32, 0, 10, 5));
    try std.testing.expectEqual(1, math.smoothstep(f32, 0, 10, 99));
}

test "Fixed.fromInt example" {
    const Q = math.Fixed(i16, 8);
    try std.testing.expectEqual(3 * 256, (try Q.fromInt(3)).raw);
    try std.testing.expectError(error.Overflow, Q.fromInt(200));
}

test "Fixed.fromFloat example" {
    const Q = math.Fixed(i16, 8);
    try std.testing.expectEqual(384, (try Q.fromFloat(1.5)).raw);
}

test "Fixed.toFloat example" {
    const Q = math.Fixed(i16, 8);
    const half: Q = .{ .raw = 128 };
    try std.testing.expectEqual(0.5, half.toFloat());
}

test "Fixed.add example" {
    const Q = math.Fixed(i32, 8);
    const left: Q = try .fromFloat(1.5);
    const right: Q = try .fromFloat(2);
    try std.testing.expectEqual(3.5, (try left.add(right)).toFloat());
}

test "Fixed.sub example" {
    const Q = math.Fixed(i32, 8);
    const left: Q = try .fromFloat(5);
    const right: Q = try .fromFloat(2);
    try std.testing.expectEqual(3, (try left.sub(right)).toFloat());
}

test "Fixed.mul example" {
    const Q = math.Fixed(i32, 8);
    const left: Q = try .fromFloat(1.5);
    const right: Q = try .fromFloat(4);
    try std.testing.expectEqual(6, (try left.mul(right)).toFloat());
}

test "Fixed.div example" {
    const Q = math.Fixed(i32, 8);
    const three: Q = try .fromInt(3);
    const two: Q = try .fromInt(2);
    try std.testing.expectEqual(1.5, (try three.div(two)).toFloat());
}

test "Fixed example" {
    const Money = math.Fixed(i64, 16);
    const price: Money = try .fromFloat(2.5);
    const total = try price.mul(try .fromInt(3));
    try std.testing.expectEqual(7.5, total.toFloat());
}

test "powMod example" {
    try std.testing.expectEqual(445, math.powMod(4, 13, 497));
}

test "inverseMod example" {
    try std.testing.expectEqual(5, math.inverseMod(3, 7).?); // 3 * 5 = 15 = 1 (mod 7)
    try std.testing.expectEqual(null, math.inverseMod(2, 4));
}

test "isPrime example" {
    try std.testing.expect(math.isPrime(97));
    try std.testing.expect(!math.isPrime(91));
}

test "mortonEncode2 example" {
    try std.testing.expectEqual(0b0110, math.mortonEncode2(0b10, 0b01));
}

test "mortonDecode2 example" {
    try std.testing.expectEqual([2]u32{ 2, 1 }, math.mortonDecode2(0b0110));
}

test "mortonEncode3 example" {
    try std.testing.expectEqual(0b111, math.mortonEncode3(1, 1, 1));
}

test "mortonDecode3 example" {
    try std.testing.expectEqual([3]u21{ 1, 0, 1 }, math.mortonDecode3(0b101));
}

test "bisect example" {
    const f = struct {
        fn square(target: f64, x: f64) f64 {
            return x * x - target;
        }
    }.square;
    try std.testing.expectApproxEqAbs(3, try math.bisect(@as(f64, 9), f, 0, 10, 1e-12), 1e-9);
}

test "newton example" {
    const f = struct {
        fn value(target: f64, x: f64) f64 {
            return x * x - target;
        }
        fn slope(_: f64, x: f64) f64 {
            return 2 * x;
        }
    };
    try std.testing.expectApproxEqAbs(3, try math.newton(@as(f64, 9), f.value, f.slope, 1, 1e-12), 1e-9);
}

test "integrateSamples example" {
    // Power in watts each second gives energy in joules.
    try std.testing.expectEqual(30, math.integrateSamples(&.{ 10, 10, 10, 10 }, 1));
}

test "integrate example" {
    const f = struct {
        fn line(_: void, x: f64) f64 {
            return 2 * x;
        }
    }.line;
    try std.testing.expectApproxEqAbs(9, math.integrate({}, f, 0, 3, 10), 1e-12);
}

test "fft example" {
    var signal: [4]Complex = @splat(.init(1, 0));
    try math.fft(&signal);
    // A constant signal has only the frequency 0.
    try std.testing.expectEqual(4, signal[0].re);
    try std.testing.expectEqual(0, signal[1].re);
}

test "inverseFft example" {
    var data = [_]Complex{ .init(4, 0), .init(0, 0) };
    try math.inverseFft(&data);
    try std.testing.expectEqual(2, data[0].re);
    try std.testing.expectEqual(2, data[1].re);
}

test "Summary.add example" {
    var summary: math.Summary = .{};
    summary.add(2);
    summary.add(6);
    try std.testing.expectEqual(4, summary.mean);
}

test "Summary.merge example" {
    var all: math.Summary = .{};
    var part: math.Summary = .{};
    part.add(1);
    part.add(3);
    all.merge(part);
    try std.testing.expectEqual(2, all.count);
}

test "Summary.variance example" {
    var summary: math.Summary = .{};
    try std.testing.expectEqual(null, summary.variance());
    summary.add(1);
    summary.add(3);
    try std.testing.expectEqual(2, summary.variance().?);
}

test "Summary.deviation example" {
    var summary: math.Summary = .{};
    for ([_]f64{ 2, 4, 6 }) |value| summary.add(value);
    try std.testing.expectEqual(2, summary.deviation().?);
}

test "Histogram.add example" {
    var histogram: math.Histogram(5) = .{};
    histogram.add(7);
    try std.testing.expectEqual(1, histogram.count);
}

test "Histogram.merge example" {
    var all: math.Histogram(5) = .{};
    var part: math.Histogram(5) = .{};
    part.add(9);
    all.merge(&part);
    try std.testing.expectEqual(9, all.max);
}

test "Histogram.percentile example" {
    var histogram: math.Histogram(7) = .{};
    try std.testing.expectEqual(null, histogram.percentile(99));
    for (1..101) |value| histogram.add(value);
    try std.testing.expectEqual(99, histogram.percentile(99).?);
}

test "Histogram.mean example" {
    var histogram: math.Histogram(5) = .{};
    histogram.add(1);
    histogram.add(2);
    try std.testing.expectEqual(1.5, histogram.mean().?);
}

test "Histogram example" {
    var latency: math.Histogram(5) = .{};
    for (1..11) |value| latency.add(value);
    try std.testing.expectEqual(5, latency.percentile(50).?);
}

test "MovingAverage.add example" {
    var average: math.MovingAverage = .{ .weight = 0.5 };
    average.add(4);
    average.add(8);
    try std.testing.expectEqual(6, average.value.?);
}

test "RateCounter.add example" {
    var counter: math.RateCounter(4) = .{ .slot_ns = 100 };
    counter.add(0, 2);
    counter.add(150, 3);
    try std.testing.expectEqual(5, counter.total(150));
}

test "RateCounter.total example" {
    var counter: math.RateCounter(2) = .{ .slot_ns = 100 };
    counter.add(0, 9);
    try std.testing.expectEqual(9, counter.total(100));
    try std.testing.expectEqual(0, counter.total(200));
}

test "RateCounter.perSecond example" {
    var counter: math.RateCounter(2) = .{ .slot_ns = std.time.ns_per_s };
    counter.add(0, 6);
    try std.testing.expectEqual(3, counter.perSecond(0));
}

test "RateCounter example" {
    var requests: math.RateCounter(10) = .{ .slot_ns = std.time.ns_per_s };
    requests.add(0, 50);
    // 50 events in a window of 10 seconds.
    try std.testing.expectEqual(5, requests.perSecond(0));
}

test "SlidingExtreme.add example" {
    var least: math.SlidingExtreme(u8, 3, .smallest) = .{};
    least.add(5);
    least.add(2);
    try std.testing.expectEqual(2, least.get().?);
}

test "SlidingExtreme.get example" {
    var least: math.SlidingExtreme(u8, 3, .smallest) = .{};
    try std.testing.expectEqual(null, least.get());
    least.add(4);
    try std.testing.expectEqual(4, least.get().?);
}

test "SlidingExtreme example" {
    var worst: math.SlidingExtreme(u32, 2, .largest) = .{};
    worst.add(9);
    worst.add(3);
    try std.testing.expectEqual(9, worst.get().?);
    worst.add(1); // 9 leaves the window
    try std.testing.expectEqual(3, worst.get().?);
}

test "Reservoir.add example" {
    var prng: std.Random.DefaultPrng = .init(1);
    var sample: math.Reservoir(u8, 2) = .{};
    sample.add(prng.random(), 7);
    try std.testing.expectEqual(7, sample.items()[0]);
}

test "Reservoir.items example" {
    const sample: math.Reservoir(u8, 2) = .{};
    try std.testing.expectEqual(0, sample.items().len);
}

test "Reservoir example" {
    var prng: std.Random.DefaultPrng = .init(1);
    var sample: math.Reservoir(u32, 3) = .{};
    for (0..100) |item| sample.add(prng.random(), @intCast(item));
    try std.testing.expectEqual(3, sample.items().len);
}

test "TopK.add example" {
    var top: math.TopK(u8, 2) = .{};
    top.add('a');
    top.add('a');
    try std.testing.expectEqual(2, top.sorted()[0].count);
}

test "TopK.sorted example" {
    var top: math.TopK(u8, 4) = .{};
    for ("abbccc") |byte| top.add(byte);
    try std.testing.expectEqual('c', top.sorted()[0].key);
}

test "TopK example" {
    var top: math.TopK(u16, 2) = .{};
    for ([_]u16{ 200, 404, 200, 200 }) |status| top.add(status);
    try std.testing.expectEqual(200, top.sorted()[0].key);
}

test "HyperLogLog.add example" {
    var log: math.HyperLogLog(8) = .{};
    log.add("a");
    try std.testing.expect(log.estimate() > 0);
}

test "HyperLogLog.addHash example" {
    var log: math.HyperLogLog(8) = .{};
    log.addHash(std.hash.Wyhash.hash(0, "a"));
    try std.testing.expect(log.estimate() > 0);
}

test "HyperLogLog.merge example" {
    var all: math.HyperLogLog(8) = .{};
    var part: math.HyperLogLog(8) = .{};
    part.add("a");
    all.merge(&part);
    try std.testing.expectEqual(part.estimate(), all.estimate());
}

test "HyperLogLog.estimate example" {
    const log: math.HyperLogLog(8) = .{};
    try std.testing.expectEqual(0, log.estimate());
}

test "HyperLogLog example" {
    var users: math.HyperLogLog(12) = .{};
    users.add("ana");
    users.add("ben");
    users.add("ana");
    try std.testing.expectApproxEqAbs(2, users.estimate(), 0.1);
}

test "CountMin.add example" {
    var sketch: math.CountMin(64, 2) = .{};
    sketch.add("x", 2);
    try std.testing.expectEqual(2, sketch.count("x"));
}

test "CountMin.count example" {
    const sketch: math.CountMin(64, 2) = .{};
    try std.testing.expectEqual(0, sketch.count("never"));
}

test "CountMin.merge example" {
    var all: math.CountMin(64, 2) = .{};
    var part: math.CountMin(64, 2) = .{};
    part.add("x", 1);
    all.merge(&part);
    try std.testing.expectEqual(1, all.count("x"));
}

test "CountMin example" {
    var hits: math.CountMin(256, 4) = .{};
    hits.add("/home", 3);
    try std.testing.expect(hits.count("/home") >= 3);
}

test "LinearFit.add example" {
    var fit: math.LinearFit = .{};
    fit.add(1, 2);
    try std.testing.expectEqual(1, fit.count);
}

test "LinearFit.slope example" {
    var fit: math.LinearFit = .{};
    fit.add(0, 1);
    try std.testing.expectEqual(null, fit.slope());
    fit.add(2, 7);
    try std.testing.expectEqual(3, fit.slope().?);
}

test "LinearFit.intercept example" {
    var fit: math.LinearFit = .{};
    fit.add(1, 4);
    fit.add(2, 7);
    try std.testing.expectEqual(1, fit.intercept().?);
}

test "Matrix.fromRows example" {
    const m: math.Matrix(f32, 1, 2) = .fromRows(.{.{ 7, 8 }});
    try std.testing.expectEqual(@Vector(2, f32){ 7, 8 }, m.data[0]);
}

test "Matrix.identity example" {
    const one: math.Matrix(f32, 2, 2) = .identity();
    try std.testing.expectEqual(@Vector(2, f32){ 5, 6 }, one.apply(.{ 5, 6 }));
}

test "Matrix.add example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    try std.testing.expectEqual(@Vector(2, f64){ 2, 4 }, a.add(a).data[0]);
}

test "Matrix.sub example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    try std.testing.expectEqual(Mat2.zero, a.sub(a));
}

test "Matrix.scale example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    try std.testing.expectEqual(@Vector(2, f64){ 10, 20 }, a.scale(10).data[0]);
}

test "Matrix.mul example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    try std.testing.expectEqual(@Vector(2, f64){ 7, 10 }, a.mul(a).data[0]);
}

test "Matrix.apply example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    try std.testing.expectEqual(@Vector(2, f64){ 5, 11 }, a.apply(.{ 1, 2 }));
}

test "Matrix.transpose example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    try std.testing.expectEqual(@Vector(2, f64){ 1, 3 }, a.transpose().data[0]);
}

test "Matrix.determinant example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    try std.testing.expectEqual(-2, a.determinant());
}

test "Matrix.inverse example" {
    const Mat2 = math.Matrix(f64, 2, 2);
    const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
    const back = a.inverse().?.apply(a.apply(.{ 1, 1 }));
    try std.testing.expectApproxEqAbs(1, back[0], 1e-12);
}

test "Matrix example" {
    const Mat2x3 = math.Matrix(f32, 2, 3);
    const m: Mat2x3 = .fromRows(.{ .{ 1, 2, 3 }, .{ 4, 5, 6 } });
    try std.testing.expectEqual(@Vector(2, f32){ 6, 15 }, m.apply(.{ 1, 1, 1 }));
}

test "dot example" {
    const a: @Vector(3, f32) = .{ 1, 2, 3 };
    try std.testing.expectEqual(14, math.dot(a, a));
}

test "cross example" {
    const z = math.cross(f32, .{ 1, 0, 0 }, .{ 0, 1, 0 });
    try std.testing.expectEqual(@Vector(3, f32){ 0, 0, 1 }, z);
}

test "length example" {
    try std.testing.expectEqual(5, math.length(@Vector(2, f32){ 3, 4 }));
}

test "normalise example" {
    const up = math.normalise(@Vector(2, f32){ 0, 9 }).?;
    try std.testing.expectEqual(@Vector(2, f32){ 0, 1 }, up);
    try std.testing.expectEqual(null, math.normalise(@Vector(2, f32){ 0, 0 }));
}

test "Quaternion.fromAxisAngle example" {
    const none: math.Quaternion(f32) = .fromAxisAngle(.{ 0, 1, 0 }, 0);
    try std.testing.expectEqual(1, none.w);
}

test "Quaternion.mul example" {
    const Q = math.Quaternion(f64);
    const half: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi / 2.0);
    const full = half.mul(half);
    try std.testing.expectApproxEqAbs(-1, full.rotate(.{ 1, 0, 0 })[0], 1e-12);
}

test "Quaternion.conjugate example" {
    const Q = math.Quaternion(f64);
    const turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, 1);
    const back = turn.conjugate().rotate(turn.rotate(.{ 1, 0, 0 }));
    try std.testing.expectApproxEqAbs(1, back[0], 1e-12);
}

test "Quaternion.rotate example" {
    const same = math.Quaternion(f32).identity.rotate(.{ 1, 2, 3 });
    try std.testing.expectEqual(@Vector(3, f32){ 1, 2, 3 }, same);
}

test "Quaternion example" {
    const Q = math.Quaternion(f64);
    const turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi);
    try std.testing.expectApproxEqAbs(-1, turn.rotate(.{ 1, 0, 0 })[0], 1e-12);
}

test "Geometry.Point.offset example" {
    const ui = math.Geometry(i32, .{});
    const p: ui.Point = .{ .x = 1, .y = 1 };
    try std.testing.expectEqual(ui.Point{ .x = 3, .y = 0 }, p.offset(2, -1));
}

test "Geometry.Point.eql example" {
    const ui = math.Geometry(i32, .{});
    const p: ui.Point = .{ .x = 1, .y = 2 };
    try std.testing.expect(p.eql(p));
}

test "Geometry.Size.area example" {
    const ui = math.Geometry(i32, .{});
    const size: ui.Size = .{ .width = 4, .height = 5 };
    try std.testing.expectEqual(20, size.area());
}

test "Geometry.Size.isEmpty example" {
    const ui = math.Geometry(i32, .{});
    const size: ui.Size = .{ .width = 0, .height = 5 };
    try std.testing.expect(size.isEmpty());
}

test "Geometry.Size.eql example" {
    const ui = math.Geometry(i32, .{});
    const size: ui.Size = .{ .width = 1, .height = 1 };
    try std.testing.expect(size.eql(size));
}

test "Geometry.Rect.init example" {
    const ui = math.Geometry(i32, .{});
    const r: ui.Rect = .init(1, 2, 3, 4);
    try std.testing.expectEqual(4, r.right());
}

test "Geometry.Rect.fromCorners example" {
    const ui = math.Geometry(i32, .{});
    const r: ui.Rect = .fromCorners(.{ .x = 5, .y = 5 }, .{ .x = 1, .y = 2 });
    try std.testing.expectEqual(ui.rect(1, 2, 4, 3), r);
}

test "Geometry.Rect.fromCentre example" {
    const ui = math.Geometry(i32, .{});
    const r: ui.Rect = .fromCentre(.{ .x = 5, .y = 5 }, .{ .width = 4, .height = 2 });
    try std.testing.expectEqual(ui.rect(3, 4, 4, 2), r);
}

test "Geometry.Rect.left example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(1, ui.rect(1, 2, 3, 4).left());
}

test "Geometry.Rect.right example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(4, ui.rect(1, 2, 3, 4).right());
}

test "Geometry.Rect.top example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(2, ui.rect(1, 2, 3, 4).top());
}

test "Geometry.Rect.bottom example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(6, ui.rect(1, 2, 3, 4).bottom());
}

test "Geometry.Rect.topLeft example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(ui.Point{ .x = 1, .y = 2 }, ui.rect(1, 2, 3, 4).topLeft());
}

test "Geometry.Rect.bottomRight example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(ui.Point{ .x = 4, .y = 6 }, ui.rect(1, 2, 3, 4).bottomRight());
}

test "Geometry.Rect.centre example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(ui.Point{ .x = 2, .y = 2 }, ui.rect(0, 0, 5, 5).centre());
}

test "Geometry.Rect.offset example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(ui.rect(5, 0, 2, 2), ui.rect(0, 0, 2, 2).offset(5, 0));
}

test "Geometry.Rect.inset example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(ui.rect(2, 2, 6, 6), ui.rect(0, 0, 10, 10).inset(2));
}

test "Geometry.Rect.contains example" {
    const ui = math.Geometry(i32, .{});
    const r = ui.rect(0, 0, 10, 10);
    try std.testing.expect(r.contains(.{ .x = 0, .y = 0 }));
    try std.testing.expect(!r.contains(.{ .x = 10, .y = 0 }));
}

test "Geometry.Rect.intersection example" {
    const ui = math.Geometry(i32, .{});
    const both = ui.rect(0, 0, 4, 4).intersection(ui.rect(2, 2, 4, 4));
    try std.testing.expectEqual(ui.rect(2, 2, 2, 2), both.?);
}

test "Geometry.Rect.intersects example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expect(!ui.rect(0, 0, 2, 2).intersects(ui.rect(2, 0, 2, 2)));
}

test "Geometry.Rect.unionWith example" {
    const ui = math.Geometry(i32, .{});
    const all = ui.rect(0, 0, 1, 1).unionWith(ui.rect(3, 3, 1, 1));
    try std.testing.expectEqual(ui.rect(0, 0, 4, 4), all);
}

test "Geometry.Rect.eql example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expect(ui.rect(1, 1, 1, 1).eql(ui.rect(1, 1, 1, 1)));
}

test "Geometry.rect example" {
    const ui = math.Geometry(i32, .{});
    try std.testing.expectEqual(12, ui.rect(0, 0, 3, 4).size.area());
}

test "Geometry example" {
    const grid = math.Geometry(i16, .{});
    try std.testing.expectEqual(6, grid.rect(0, 0, 2, 3).size.area());
}

test "inverseFft leaves the input as it was for a bad length" {
    var samples = [_]Complex{ .init(1, 1), .init(2, 2), .init(3, 3) };
    const before = samples;

    try testing.expectError(error.InvalidLength, math.inverseFft(&samples));
    try testing.expectEqualSlices(Complex, &before, &samples);
}

test "inverse is null when rounding hides that there is none" {
    const Mat3 = math.Matrix(f64, 3, 3);
    const flat: Mat3 = .fromRows(.{ .{ 1, 2, 3 }, .{ 4, 5, 6 }, .{ 7, 8, 9 } });
    try testing.expectEqual(null, flat.inverse());

    // A small value and a large move are not rounding errors.
    const tiny: Mat3 = .fromRows(.{ .{ 1e-20, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } });
    try testing.expect(tiny.inverse() != null);
    const Moved = math.Matrix(f32, 3, 3);
    const moved: Moved = .fromRows(.{ .{ 1, 0, 1e7 }, .{ 0, 1, 1e7 }, .{ 0, 0, 1 } });
    try testing.expect(moved.inverse() != null);
}

test "merge into an empty Summary keeps a huge value finite" {
    var total: math.Summary = .{};
    var part: math.Summary = .{};
    part.add(1e200);
    total.merge(part);
    total.add(1e200);

    try testing.expectEqual(0, total.variance().?);
}

test "fromCentre treats a negative size as init does" {
    const ui = math.Geometry(i32, .{ .negative_size = .normalise });
    const flipped: ui.Rect = .fromCentre(.{ .x = 0, .y = 0 }, .{ .width = -5, .height = -4 });
    const plain: ui.Rect = .fromCentre(.{ .x = 0, .y = 0 }, .{ .width = 5, .height = 4 });

    try testing.expect(flipped.eql(plain));
}

test "a point at infinity equals itself" {
    const ui = math.Geometry(f64, .{});
    const far: ui.Point = .{ .x = std.math.inf(f64), .y = -std.math.inf(f64) };

    try testing.expect(far.eql(far));
    try testing.expect(!far.eql(.{ .x = 0, .y = 0 }));
}
