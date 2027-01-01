const std = @import("std");
const math = @import("../math.zig");
const flags = @import("../../flags/flags.zig");
const testing = std.testing;

const Retries = math.Limit(u32);
const Port = math.Bounded(u16, 1, 65535);
const Level = math.Bounded(i8, -10, 10);
// `Retries.unlimited` alone is the tag of the union, not a limit.
const unlimited: Retries = .unlimited;

test "Limit allows, clamps and combines" {
    const three: Retries = .of(3);
    const none: Retries = .unlimited;
    try testing.expect(three.allows(3));
    try testing.expect(!three.allows(4));
    try testing.expect(none.allows(std.math.maxInt(u32)));
    try testing.expectEqual(3, three.clamp(9));
    try testing.expectEqual(9, none.clamp(9));
    try testing.expectEqual(three, three.tighter(none));
    try testing.expectEqual(three, none.tighter(three));
    try testing.expectEqual(Retries.of(2), three.tighter(.of(2)));
    try testing.expectEqual(none, none.tighter(.unlimited));
    try testing.expectEqual(none, Retries.fromOptional(null));
    try testing.expectEqual(3, Retries.fromOptional(3).toOptional());
    try testing.expectEqual(null, none.toOptional());
}

test "Limit parses and writes" {
    try testing.expectEqual(unlimited, try Retries.parse("unlimited"));
    try testing.expectEqual(Retries.of(0), try Retries.parse("0"));
    try testing.expectError(error.InvalidCharacter, Retries.parse("-1"));
    try testing.expectError(error.InvalidCharacter, Retries.parse("none"));
    try testing.expectError(error.Overflow, Retries.parse("4294967296"));
    try testing.expectFmt("unlimited 5", "{f} {f}", .{ unlimited, Retries.of(5) });
}

test "Limit reads from ZON" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const Settings = struct { a: Retries, b: Retries };

    const settings = try std.zon.parse.fromSlice(Settings, .{
        .gpa = testing.allocator,
        .arena = arena.allocator(),
        .source = ".{ .a = .unlimited, .b = .{ .finite = 5 } }",
        .diagnostics = &diagnostics,
    });

    try testing.expectEqual(unlimited, settings.a);
    try testing.expectEqual(Retries.of(5), settings.b);
}

test "Bounded keeps its range" {
    try testing.expectEqual(1, (try Port.init(1)).value);
    try testing.expectError(error.OutOfRange, Port.init(0));
    try testing.expectError(error.OutOfRange, Level.init(11));
    try testing.expectEqual(-10, Level.clamped(-128).value);
    try testing.expectEqual(10, Level.clamped(127).value);
    try testing.expectEqual(80, Port.constant(80).value);
    try testing.expectEqual(1, Port.value_min);
    try testing.expectEqual(-3, (try Level.parse("-3")).value);
    try testing.expectError(error.OutOfRange, Port.parse("0"));
    try testing.expectError(error.Overflow, Port.parse("65536"));
    try testing.expectError(error.InvalidCharacter, Port.parse("http"));
    try testing.expectFmt("-3", "{f}", .{Level.constant(-3)});
}

test "Bounded keeps a float in its range and refuses NaN" {
    const Gain = math.Bounded(f32, 0, 10);
    try testing.expectEqual(2.5, (try Gain.parse("2.5")).value);
    try testing.expectEqual(10, (try Gain.init(10)).value);
    try testing.expectEqual(0, Gain.clamped(-std.math.inf(f32)).value);
    try testing.expectEqual(10, Gain.clamped(11).value);
    try testing.expectEqual(0.5, Gain.constant(0.5).value);
    try testing.expectError(error.OutOfRange, Gain.init(std.math.nan(f32)));
    try testing.expectError(error.OutOfRange, Gain.init(10.5));
    try testing.expectError(error.OutOfRange, Gain.parse("-1"));
    try testing.expectError(error.InvalidCharacter, Gain.parse("nan"));
    try testing.expectError(error.InvalidCharacter, Gain.parse("inf"));
    try testing.expectEqualStrings("use a number from 0 to 10", Gain.value_hint);
    try testing.expectFmt("2.5", "{f}", .{Gain.constant(2.5)});

    // A range can end in infinity.
    const Positive = math.Bounded(f64, 0, std.math.inf(f64));
    try testing.expectEqual(std.math.inf(f64), (try Positive.init(std.math.inf(f64))).value);
}

test "flags reads Limit and Bounded, and says which values are correct" {
    const Args = struct { port: Port = .constant(8080), retries: Retries = .of(3) };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(arena.allocator());

    const args = try flags.parseSlice(Args, arena.allocator(), &.{"--retries=unlimited"}, .{});
    try testing.expectEqual(unlimited, args.retries);
    try testing.expectError(
        error.InvalidArguments,
        flags.parseSlice(Args, arena.allocator(), &.{"--port=0"}, .{ .output = &out.writer }),
    );
    try testing.expect(std.mem.indexOf(u8, out.written(), "use a whole number from 1 to 65535") != null);
}

test "flags help shows the default of a type with format" {
    const User = struct {};
    const Args = struct {
        port: Port = .constant(8080),
        retries: Retries = .unlimited,
        owner: math.Id(User, u32) = .from(7),
    };
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();

    try flags.writeHelp(Args, &out.writer, .{});

    for ([_][]const u8{ "(default: 8080)", "(default: unlimited)", "(default: 7)" }) |wanted| {
        try testing.expect(std.mem.indexOf(u8, out.written(), wanted) != null);
    }
}
