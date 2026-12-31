const std = @import("std");
const sort = @import("../sort.zig");

const testing = std.testing;
const nth = sort.nth;
const select = sort.select;

test nth {
    var items = [_]u32{ 9, 1, 8, 2, 7 };

    nth(u32, &items, 2, {}, std.sort.asc(u32));

    try std.testing.expectEqual(7, items[2]);
}

test select {
    var items = [_]u32{ 9, 1, 8, 2, 7 };

    try std.testing.expectEqual(1, select(u32, &items, 0, {}, std.sort.asc(u32)));
}

/// Checks each `n` against a sorted copy.
fn expectEachNth(
    comptime len_max: usize,
    values: []const u8,
    comptime lessThan: fn (void, u8, u8) bool,
) !void {
    var sorted: [len_max]u8 = undefined;
    @memcpy(sorted[0..values.len], values);
    std.mem.sort(u8, sorted[0..values.len], {}, lessThan);

    for (0..values.len) |n| {
        var buffer: [len_max]u8 = undefined;
        const items = buffer[0..values.len];
        @memcpy(items, values);

        try testing.expectEqual(sorted[n], sort.select(u8, items, n, {}, lessThan));

        for (items[0..n]) |item| try testing.expect(!lessThan({}, items[n], item));
        for (items[n + 1 ..]) |item| try testing.expect(!lessThan({}, item, items[n]));
    }
}

test "inputs that are hard for a pivot" {
    var rising: [200]u8 = undefined;
    var peak: [200]u8 = undefined;
    for (&rising, &peak, 0..) |*up, *both, index| {
        up.* = @intCast(index);
        both.* = @intCast(@min(index, 199 - index));
    }
    const same: [200]u8 = @splat(7);

    try expectEachNth(200, &rising, std.sort.asc(u8));
    try expectEachNth(200, &rising, std.sort.desc(u8));
    try expectEachNth(200, &peak, std.sort.asc(u8));
    try expectEachNth(200, &same, std.sort.asc(u8));
}

test "fuzz: as a sorted copy" {
    try testing.fuzz({}, fuzzNth, .{});
}

fn fuzzNth(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const values = buffer[0..smith.slice(&buffer)];

    try expectEachNth(64, values, std.sort.asc(u8));
}
