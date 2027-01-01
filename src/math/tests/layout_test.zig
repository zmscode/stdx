const std = @import("std");
const math = @import("../math.zig");

const testing = std.testing;

test "split gives the last parts less when they do not fit" {
    var sizes: [3]u16 = undefined;
    math.split(u16, 10, &.{ .{ .fixed = 6 }, .{ .min = 3 }, .{ .fixed = 5 } }, &sizes);

    try testing.expectEqualSlices(u16, &.{ 6, 3, 1 }, &sizes);
}

test "split gives each float part an exact share" {
    var sizes: [4]f32 = undefined;
    math.split(f32, 10, &.{ .{ .percent = 25 }, .fill, .fill, .fill }, &sizes);

    try testing.expectEqualSlices(f32, &.{ 2.5, 2.5, 2.5, 2.5 }, &sizes);
}

test "rows go from the top when y points up" {
    const world = math.Geometry(i32, .{ .y_direction = .up });
    const top, const bottom = world.rect(0, 10, 8, 20).splitRows(.{ .{ .fixed = 5 }, .fill });

    try testing.expect(top.eql(world.rect(0, 25, 8, 5)));
    try testing.expect(bottom.eql(world.rect(0, 10, 8, 15)));
}
