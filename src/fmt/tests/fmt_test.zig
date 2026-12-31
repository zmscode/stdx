const std = @import("std");
const fmt = @import("../fmt.zig");

const testing = std.testing;
const parseDecimal = fmt.parseDecimal;

test parseDecimal {
    try std.testing.expectEqual(8080, try parseDecimal(u16, "8080"));
    try std.testing.expectEqual(-5, try parseDecimal(i8, "-5"));
    try std.testing.expectError(error.InvalidCharacter, parseDecimal(u32, "1_000"));
    try std.testing.expectError(error.InvalidCharacter, parseDecimal(u32, "+5"));
}

test "the limits of the type" {
    try testing.expectEqual(255, try parseDecimal(u8, "255"));
    try testing.expectEqual(-128, try parseDecimal(i8, "-128"));
    try testing.expectEqual(7, try parseDecimal(u8, "007"));
    try testing.expectError(error.Overflow, parseDecimal(u8, "256"));
    try testing.expectError(error.Overflow, parseDecimal(i8, "128"));
    try testing.expectError(error.Overflow, parseDecimal(i8, "-129"));
}

test "text that is not a number" {
    const bad = [_][]const u8{ "", "-", "--1", "1-", " 1", "1 ", "0x10", "1.0", "_1" };

    for (bad) |text| {
        try testing.expectError(error.InvalidCharacter, parseDecimal(i32, text));
    }

    // An unsigned type has no sign.
    try testing.expectError(error.InvalidCharacter, parseDecimal(u32, "-0"));
}

test "fuzz: as std.fmt.parseInt, for text without '+' and '_'" {
    try testing.fuzz({}, fuzzParse, .{});
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var buffer: [24]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const actual = parseDecimal(i32, text);

    if (std.mem.findAny(u8, text, "+_") != null) {
        return testing.expectError(error.InvalidCharacter, actual);
    }

    try testing.expectEqual(std.fmt.parseInt(i32, text, 10), actual);
}
