const std = @import("std");
const math = @import("../math.zig");
const testing = std.testing;
const BigInt = math.BigInt;

test "BigInt calculates with integers and other numbers" {
    var total: BigInt = try .init(testing.allocator, 1);
    defer total.deinit();
    for (2..31) |factor| try total.mul(factor);
    try testing.expectFmt("265252859812191058636308480000000", "{f}", .{total});

    var copy = try total.clone();
    defer copy.deinit();
    try total.add(5);
    try total.sub(&copy);
    try testing.expectEqual(5, total.toInt(u8));
    try total.add(total);
    try total.mul(&total);
    try testing.expectEqual(100, total.toInt(u8));
    try total.sub(total);
    try testing.expectEqual(.eq, total.order(0));
}

test "BigInt divides towards zero" {
    var number: BigInt = try .init(testing.allocator, -17);
    defer number.deinit();
    try number.div(5);
    try testing.expectEqual(-3, number.toInt(i8));
    number.negate();
    number.negate();
    try number.sub(14);
    try number.rem(5);
    try testing.expectEqual(-2, number.toInt(i8));
    try testing.expectError(error.DivisionByZero, number.div(0));
    try testing.expectError(error.DivisionByZero, number.rem(0));
    try testing.expectEqual(-2, number.toInt(i8));
    try number.div(&number);
    try testing.expectEqual(1, number.toInt(i8));
}

test "BigInt order, sign, power and conversion" {
    var number: BigInt = try .init(testing.allocator, 2);
    defer number.deinit();
    try number.pow(100);
    try testing.expectEqual(.gt, number.order(std.math.maxInt(u64)));
    try testing.expectEqual(.lt, number.order(@as(u128, 1) << 101));
    try testing.expectEqual(.eq, number.order(&number));
    try testing.expectEqual(null, number.toInt(u64));
    try testing.expectEqual(@as(u128, 1) << 100, number.toInt(u128).?);
    number.negate();
    try testing.expectEqual(.lt, number.order(0));
    number.abs();
    try testing.expectEqual(.gt, number.order(-1));
    try number.pow(0);
    try testing.expectEqual(1, number.toInt(u8));
}

test "BigInt parses decimal digits" {
    var number: BigInt = try .parse(testing.allocator, "-123456789012345678901234567890");
    defer number.deinit();
    const text = try number.toString(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("-123456789012345678901234567890", text);

    for ([_][]const u8{ "", "-", "1_000", "+1", "0x10", "1.5", " 1" }) |bad| {
        try testing.expectError(error.InvalidCharacter, BigInt.parse(testing.allocator, bad));
    }
    const long: [BigInt.text_len_max + 1]u8 = @splat('1');
    try testing.expectError(error.TooLong, BigInt.parse(testing.allocator, &long));
}

test "BigInt writes a number that std would not" {
    var number: BigInt = try .init(testing.allocator, 10);
    defer number.deinit();
    try number.pow(3000);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();

    try out.writer.print("{f}", .{number});

    try testing.expectEqual(3001, out.written().len);
}

test "BigInt frees all memory when an allocation fails" {
    try testing.checkAllAllocationFailures(testing.allocator, calculate, .{});
}

fn calculate(gpa: std.mem.Allocator) !void {
    var number: BigInt = try .parse(gpa, "99999999999999999999999999999999999999");
    defer number.deinit();
    var other = try number.clone();
    defer other.deinit();
    try number.mul(&other);
    try number.add(123456789);
    try number.div(7);
    try number.rem(other);
    try number.pow(3);
}
