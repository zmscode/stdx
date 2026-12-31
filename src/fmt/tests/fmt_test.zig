const std = @import("std");
const fmt = @import("../fmt.zig");

const testing = std.testing;
const parseBool = fmt.parseBool;
const parseDecimal = fmt.parseDecimal;

test parseBool {
    try testing.expectEqual(true, try parseBool("True"));
    try testing.expectEqual(false, try parseBool("0"));
    try testing.expectError(error.InvalidCharacter, parseBool("yes"));
}

test "each spelling of a boolean" {
    for ([_][]const u8{ "true", "True", "t", "1" }) |text| {
        try testing.expectEqual(true, try parseBool(text));
    }
    for ([_][]const u8{ "false", "False", "f", "0" }) |text| {
        try testing.expectEqual(false, try parseBool(text));
    }
}

test "text that is not a boolean" {
    const bad = [_][]const u8{ "", "TRUE", "FALSE", "T", "F", "tru", "truee", " true", "true ", "01", "2", "yes" };

    for (bad) |text| {
        try testing.expectError(error.InvalidCharacter, parseBool(text));
    }
}

test "fuzz: parseBool accepts only its spellings" {
    try testing.fuzz({}, fuzzBool, .{});
}

fn fuzzBool(_: void, smith: *testing.Smith) !void {
    var buffer: [8]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const value = parseBool(text) catch return;
    // Each accepted text is a spelling of the value that came back.
    const spellings: [4][]const u8 = if (value) .{ "true", "True", "t", "1" } else .{ "false", "False", "f", "0" };

    for (spellings) |spelling| {
        if (std.mem.eql(u8, text, spelling)) return;
    }
    return error.UnexpectedSpelling;
}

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
