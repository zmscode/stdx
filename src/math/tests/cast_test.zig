const std = @import("std");
const math = @import("../math.zig");
const testingx = @import("../../testing/testing.zig");
const testing = std.testing;
const exactCast = math.exactCast;

test "exactCast between integers" {
    try testing.expectEqual(@as(?u8, 255), exactCast(u8, @as(u32, 255)));
    try testing.expectEqual(null, exactCast(u8, @as(u32, 256)));
    try testing.expectEqual(null, exactCast(u64, @as(i8, -1)));
    try testing.expectEqual(null, exactCast(i64, @as(u64, std.math.maxInt(u64))));
    try testing.expectEqual(@as(?usize, 7), exactCast(usize, @as(isize, 7)));
    try testing.expectEqual(@as(?u8, 3), exactCast(u8, 3));
    try testing.expectEqual(null, exactCast(u8, 300));
}

test "exactCast from a float to an integer, at the limits" {
    try testing.expectEqual(@as(?u8, 3), exactCast(u8, @as(f32, 3)));
    try testing.expectEqual(@as(?u8, 0), exactCast(u8, @as(f64, -0.0)));
    try testing.expectEqual(null, exactCast(u8, @as(f32, 3.5)));
    try testing.expectEqual(null, exactCast(u8, @as(f32, -1)));
    try testing.expectEqual(null, exactCast(u64, @as(f64, 0x1p64)));
    try testing.expectEqual(null, exactCast(i64, @as(f64, 0x1p63)));
    try testing.expectEqual(@as(?i64, std.math.minInt(i64)), exactCast(i64, @as(f64, -0x1p63)));
    try testing.expectEqual(null, exactCast(i32, std.math.nan(f64)));
    try testing.expectEqual(null, exactCast(i32, std.math.inf(f64)));
    // `f16` is too small to hold the limits of a `u64`.
    try testing.expectEqual(@as(?u64, 65504), exactCast(u64, @as(f16, 65504)));
    try testing.expectEqual(null, exactCast(i64, -std.math.inf(f16)));
    try testing.expectEqual(@as(?u8, 2), exactCast(u8, 2.0));
}

test "exactCast to a float" {
    try testing.expectEqual(@as(?f32, 16_777_216), exactCast(f32, @as(u32, 16_777_216)));
    try testing.expectEqual(null, exactCast(f32, @as(u32, 16_777_217)));
    try testing.expectEqual(null, exactCast(f64, @as(u64, std.math.maxInt(u64))));
    try testing.expectEqual(null, exactCast(f16, @as(u32, std.math.maxInt(u32))));
    try testing.expectEqual(@as(?f64, -5), exactCast(f64, @as(i32, -5)));
    try testing.expectEqual(@as(?f32, 12), exactCast(f32, 12));
    try testing.expectEqual(@as(?f32, 0.5), exactCast(f32, @as(f64, 0.5)));
    try testing.expectEqual(null, exactCast(f32, @as(f64, 0.1)));
    try testing.expectEqual(null, exactCast(f32, @as(f64, 1e300)));
    try testing.expectEqual(std.math.inf(f32), exactCast(f32, std.math.inf(f64)).?);
    try testing.expect(std.math.isNan(exactCast(f32, std.math.nan(f64)).?));
    try testing.expectEqual(@as(?f64, 0.25), exactCast(f64, @as(f32, 0.25)));
    try testing.expectEqual(@as(?f32, 1.5), exactCast(f32, 1.5));
}

test "exactCast gives a value that casts back to the same value" {
    try testingx.check({}, checkRoundTrip, .{});
}

fn checkRoundTrip(_: void, gen: *testingx.Gen) !void {
    const value = gen.value(i64) >> gen.value(u6);
    if (exactCast(f32, value)) |float| try testing.expectEqual(value, exactCast(i64, float).?);
    if (exactCast(u32, value)) |small| try testing.expectEqual(value, small);
}
