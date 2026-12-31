const std = @import("std");
const check_file = @import("../check.zig");
const testingx = @import("../testing.zig");

const testing = std.testing;
const Smith = testing.Smith;
const check = testingx.check;
const Gen = testingx.Gen;
const shrink = check_file.shrink;

test check {
    try check({}, struct {
        fn run(_: void, gen: *Gen) !void {
            const a = gen.value(u32);
            try testing.expect(a | 1 >= a);
        }
    }.run, .{});
}

// The test runner decides how many inputs the fuzz part runs, so this counts
// only the random runs.
test "check runs as many random inputs as asked, then the fuzz test" {
    const Count = struct { random: u32 = 0, fuzzer: u32 = 0 };
    var count: Count = .{};

    try check(&count, struct {
        fn run(runs: *Count, gen: *Gen) anyerror!void {
            switch (gen.source) {
                .random => runs.random += 1,
                .fuzzer => runs.fuzzer += 1,
                .replay => return error.ReplayWithoutFailure,
            }
        }
    }.run, .{ .runs = 7 });

    try testing.expectEqual(7, count.random);
    try testing.expect(count.fuzzer > 0);
}

test "check returns the error of the body" {
    try testing.expectError(error.SkipZigTest, check({}, struct {
        fn run(_: void, _: *Gen) anyerror!void {
            return error.SkipZigTest;
        }
    }.run, .{}));
}

/// Fails when a list has an item of 10 or more.
fn hasLargeItem(_: void, gen: *Gen) anyerror!void {
    var buffer: [8]u8 = undefined;
    for (gen.slice(u8, &buffer)) |item| {
        if (item >= 10) return error.Large;
    }
}

test "shrink keeps one item with the lowest value that fails" {
    // Each item is a 1 to continue and then its value. A 0 stops the list.
    var choices: std.ArrayList(u64) = .empty;
    defer choices.deinit(testing.allocator);
    try choices.appendSlice(testing.allocator, &.{ 1, 3, 1, 200, 1, 7, 1, 90, 0 });

    try testing.expect(try shrink({}, hasLargeItem, error.Large, &choices));
    try testing.expectEqualSlices(u64, &.{ 1, 10 }, choices.items);
}

test "shrink keeps a list that does not fail with the error" {
    var choices: std.ArrayList(u64) = .empty;
    defer choices.deinit(testing.allocator);
    try choices.appendSlice(testing.allocator, &.{ 1, 3, 0 });

    try testing.expect(!try shrink({}, hasLargeItem, error.Large, &choices));
    try testing.expectEqualSlices(u64, &.{ 1, 3, 0 }, choices.items);
}

test "integers stay in range, reach both ends, and start nearest zero" {
    inline for (.{
        .{ i8, -3, 5, 0 },
        .{ i8, -5, 3, 0 },
        .{ i8, -9, -6, -6 },
        .{ u8, 250, 255, 250 },
        .{ i64, std.math.minInt(i64), std.math.maxInt(i64), 0 },
        .{ u64, 0, std.math.maxInt(u64), 0 },
        .{ u8, 7, 7, 7 },
    }) |case| {
        const T, const low, const high, const simplest = case;
        var choices: std.ArrayList(u64) = .empty;
        defer choices.deinit(testing.allocator);
        var prng: std.Random.DefaultPrng = .init(1);
        var gen: Gen = .{
            .source = .{ .random = .{ .rng = prng.random(), .choices = &choices } },
            .shown = false,
        };
        var lowest: T = high;
        var highest: T = low;
        for (0..1000) |_| {
            const n = gen.intRangeAtMost(T, low, high);
            try testing.expect(n >= low and n <= high);
            lowest = @min(lowest, n);
            highest = @max(highest, n);
        }
        try testing.expectEqual(low, lowest);
        try testing.expectEqual(high, highest);

        var empty: Gen = .{ .source = .{ .replay = &.{} }, .shown = false };
        try testing.expectEqual(simplest, empty.intRangeAtMost(T, low, high));
    }
}

test "every choice of a signed range is a different number" {
    var seen: [9]bool = @splat(false);
    for (0..seen.len) |choice| {
        var gen: Gen = .{ .source = .{ .replay = &.{choice} }, .shown = false };
        const n = gen.intRangeAtMost(i8, -6, 2);
        seen[@intCast(@as(i16, n) + 6)] = true;
    }
    try testing.expectEqual(@as([9]bool, @splat(true)), seen);
}

const Everything = struct {
    int: i32,
    flag: bool,
    ratio: f64,
    maybe: ?u8,
    pair: [2]u16,
    op: union(enum) { push: u8, pop, move: struct { from: u4, to: u4 } },
};

fn drawEverything(gen: *Gen) struct { Everything, usize, usize } {
    const all = gen.value(Everything);
    var buffer: [40]u8 = undefined;
    const len = gen.slice(u8, &buffer).len;
    var steps: usize = 0;
    while (gen.more()) steps += 1;
    return .{ all, len, steps };
}

test "a replay repeats the run" {
    for (0..100) |seed| {
        var choices: std.ArrayList(u64) = .empty;
        defer choices.deinit(testing.allocator);
        var prng: std.Random.DefaultPrng = .init(seed);
        var random: Gen = .{
            .source = .{ .random = .{ .rng = prng.random(), .choices = &choices } },
            .shown = false,
        };
        const first = drawEverything(&random);
        var replay: Gen = .{ .source = .{ .replay = choices.items }, .shown = false };
        const second = drawEverything(&replay);
        // Compare text, because a NaN is not equal to itself.
        var first_text: [512]u8 = undefined;
        var second_text: [512]u8 = undefined;
        try testing.expectEqualStrings(
            try std.mem.print(&first_text, "{any}", .{first}),
            try std.mem.print(&second_text, "{any}", .{second}),
        );
        try testing.expectEqual(0, replay.source.replay.len);
    }
}

test "Gen reads the fuzzer's input" {
    const Op = union(enum) { push: u8, pop };
    const go_on = "\x00";
    const stop = "\x01";
    const push = "\x00\x00\x00\x00\x00\x00\x00\x00";
    const pop = "\x01\x00\x00\x00\x00\x00\x00\x00";
    const seven = "\x07\x00\x00\x00\x00\x00\x00\x00";
    var smith: Smith = .{ .in = go_on ++ push ++ seven ++ go_on ++ pop ++ stop };
    var gen: Gen = .{ .source = .{ .fuzzer = &smith }, .shown = false };

    try testing.expect(gen.more());
    try testing.expectEqual(Op{ .push = 7 }, gen.value(Op));
    try testing.expect(gen.more());
    try testing.expectEqual(Op.pop, gen.value(Op));
    try testing.expect(!gen.more());
    try testing.expectEqual(0, smith.in.?.len);
}
