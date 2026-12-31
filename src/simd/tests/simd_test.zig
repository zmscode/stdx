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
