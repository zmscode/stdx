const std = @import("std");
const math = @import("math.zig");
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
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();

    for (0..2000) |_| {
        const value = random.int(u64) >> random.int(u6);
        var histogram: math.Histogram(5) = .{};
        var other: math.Histogram(5) = .{};
        histogram.add(value);
        other.add(std.math.maxInt(u64));
        histogram.merge(&other);
        const found = histogram.percentile(50).?;

        try testing.expect(found >= value and found - value <= value / 32);
    }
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
    var prng: std.Random.DefaultPrng = .init(2);
    var values: [500]u8 = undefined;
    var smallest: math.SlidingExtreme(u8, 7, .smallest) = .{};
    var largest: math.SlidingExtreme(u8, 7, .largest) = .{};
    try testing.expectEqual(null, smallest.get());

    for (&values, 0..) |*value, index| {
        value.* = prng.random().uintLessThan(u8, 20);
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
    var prng: std.Random.DefaultPrng = .init(4);
    var items: [200]u16 = undefined;

    for (1..items.len) |len| {
        for (items[0..len]) |*item| item.* = prng.random().uintLessThan(u16, 30);
        var sorted = items;
        std.mem.sort(u16, sorted[0..len], {}, std.sort.asc(u16));
        const rank = prng.random().uintLessThan(usize, len);

        try testing.expectEqual(sorted[rank], math.select(u16, items[0..len], rank));
    }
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
    try testing.expectEqual(null, math.normalize(Vec3{ 0, 0, 0 }));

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

test "Geometry intersection, union, inset and center" {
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
    try testing.expectEqual(ui.Point{ .x = 2, .y = 2 }, ui.rect(0, 0, 5, 5).center());
    try testing.expectEqual(a, ui.Rect.fromCenter(a.center(), a.size));
    try testing.expectEqual(100, a.size.area());
}

test "Geometry negative_size and tolerance options" {
    const ui = math.Geometry(f64, .{ .negative_size = .normalize, .tolerance = 0.01 });

    try testing.expectEqual(ui.rect(2, 3, 8, 7), ui.rect(10, 10, -8, -7));
    try testing.expect(ui.rect(0, 0, 1, 1).eql(ui.rect(0.005, 0, 1, 0.995)));
    try testing.expect(!ui.rect(0, 0, 1, 1).eql(ui.rect(0.02, 0, 1, 1)));
}
