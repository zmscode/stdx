const std = @import("std");
const simd = @import("../simd.zig");
const testing = std.testing;

/// Long enough for some full blocks and a tail on each target.
const len_max = 600;

test "sum and dot agree with a simple loop for each length" {
    var left: [len_max]f64 = undefined;
    var right: [len_max]f64 = undefined;
    for (&left, &right, 0..) |*a, *b, index| {
        a.* = @floatFromInt(index);
        b.* = @floatFromInt(index % 7);
    }

    var total: f64 = 0;
    var product: f64 = 0;
    for (0..len_max) |len| {
        // Small whole numbers are exact, so the order cannot change the result.
        try testing.expectEqual(total, simd.sum(f64, left[0..len]));
        try testing.expectEqual(product, simd.dot(f64, left[0..len], right[0..len]));
        total += left[len];
        product += left[len] * right[len];
    }
}

test "an integer sum that fits is correct, although a part of it does not fit" {
    var values: [len_max]i8 = undefined;
    // All the large values come first, so a total of type i8 would overflow.
    for (&values, 0..) |*value, index| value.* = if (index < len_max / 2) 100 else -100;
    try testing.expectEqual(0, simd.sum(i8, &values));

    // Each lane gets one sign only.
    for (&values, 0..) |*value, index| value.* = if (index % 2 == 0) 100 else -100;
    try testing.expectEqual(0, simd.sum(i8, &values));
}

test "an integer sum agrees with a wide loop for each length" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();

    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, u128, i7, usize }) |T| {
        var values: [len_max]T = undefined;
        // Small enough that the sum of all values fits in T.
        const limit = std.math.maxInt(T) / (if (std.math.maxInt(T) > len_max) len_max else 1);
        for (&values) |*value| value.* = random.intRangeAtMost(T, 0, limit);

        var total: T = 0;
        for (0..len_max) |len| {
            if (std.math.maxInt(T) <= len_max) break;
            try testing.expectEqual(total, simd.sum(T, values[0..len]));
            total += values[len];
        }

        var one: [len_max]T = @splat(0);
        one[len_max - 1] = std.math.maxInt(T);
        try testing.expectEqual(std.math.maxInt(T), simd.sum(T, &one));
    }
}

test "findAny agrees with std at each position" {
    var bytes: [len_max]u8 = @splat('a');

    for (0..len_max) |at| {
        bytes[at] = '\n';
        try testing.expectEqual(at, simd.findAny(&bytes, " \n"));
        try testing.expectEqual(null, simd.findAny(bytes[0..at], " \n"));
        bytes[at] = 'a';
    }
}

test "fuzz findAny" {
    try testing.fuzz({}, fuzzFindAny, .{});
}

fn fuzzFindAny(_: void, smith: *testing.Smith) !void {
    var buffer: [len_max]u8 = undefined;
    const bytes = buffer[0..smith.slice(&buffer)];
    const set = ",;\x00\xff";

    try testing.expectEqual(std.mem.findAny(u8, bytes, set), simd.findAny(bytes, set));
}
