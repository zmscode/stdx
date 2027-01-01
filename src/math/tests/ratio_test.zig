const std = @import("std");
const math = @import("../math.zig");
const flags = @import("../../flags/flags.zig");
const testing = std.testing;
const Percent = math.Percent;
const Probability = math.Probability;

test "Percent accepts each finite number" {
    try testing.expectEqual(150, (try Percent.init(150)).value);
    try testing.expectEqual(-5, (try Percent.init(-5)).value);
    try testing.expectError(error.NotFinite, Percent.init(std.math.nan(f64)));
    try testing.expectError(error.NotFinite, Percent.init(std.math.inf(f64)));
    try testing.expectEqual(25, (try Percent.fromFraction(0.25)).value);
    try testing.expectError(error.NotFinite, Percent.fromFraction(std.math.floatMax(f64)));
    try testing.expectEqual(0.15, Percent.constant(15).fraction());
    try testing.expectEqual(12, Percent.constant(15).of(80));
}

test "Percent parses and writes its sign" {
    try testing.expectEqual(25, (try Percent.parse("25")).value);
    try testing.expectEqual(-2.5, (try Percent.parse("-2.5%")).value);
    try testing.expectError(error.InvalidCharacter, Percent.parse("%"));
    try testing.expectError(error.InvalidCharacter, Percent.parse("25%%"));
    try testing.expectError(error.InvalidCharacter, Percent.parse("nan"));
    try testing.expectError(error.Overflow, Percent.parse("1e999%"));
    try testing.expectFmt("25%", "{f}", .{Percent.constant(25)});
}

test "Probability accepts 0 to 1 only" {
    try testing.expectEqual(1, (try Probability.init(1)).value);
    try testing.expectError(error.OutOfRange, Probability.init(1.5));
    try testing.expectError(error.OutOfRange, Probability.init(-0.1));
    try testing.expectError(error.OutOfRange, Probability.init(std.math.nan(f64)));
    try testing.expectEqual(0.02, (try Probability.parse("2%")).value);
    try testing.expectEqual(0.25, (try Probability.parse("0.25")).value);
    try testing.expectError(error.OutOfRange, Probability.parse("101%"));
    try testing.expectError(error.OutOfRange, Probability.parse("2"));
    try testing.expectError(error.InvalidCharacter, Probability.parse("half"));
    try testing.expectError(error.OutOfRange, Percent.constant(-5).toProbability());
}

test "Probability combines independent events" {
    const half: Probability = .constant(0.5);
    const quarter: Probability = .constant(0.25);
    try testing.expectEqual(0.75, quarter.complement().value);
    try testing.expectEqual(0.125, half.both(quarter).value);
    try testing.expectEqual(0.625, half.either(quarter).value);
    try testing.expectEqual(50, half.toPercent().value);
    try testing.expectFmt("0.5", "{f}", .{half});
}

test "Probability.happens follows the chance" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var count: u32 = 0;
    for (0..1000) |_| {
        try testing.expect(!Probability.never.happens(random));
        try testing.expect(Probability.always.happens(random));
        if (Probability.constant(0.5).happens(random)) count += 1;
    }
    // Far outside what chance permits: more than 12 standard deviations.
    try testing.expect(count > 300 and count < 700);
}

test "flags reads a Percent and a Probability" {
    const Args = struct { limit: Percent, loss: Probability = .never };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const args = try flags.parseSlice(Args, arena.allocator(), &.{ "--limit=80%", "--loss=0.5" }, .{});
    try testing.expectEqual(80, args.limit.value);
    try testing.expectEqual(0.5, args.loss.value);
    try testing.expectError(
        error.InvalidArguments,
        flags.parseSlice(Args, arena.allocator(), &.{ "--limit=1", "--loss=2" }, .{}),
    );
}
