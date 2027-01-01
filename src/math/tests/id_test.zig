const std = @import("std");
const math = @import("../math.zig");
const testing = std.testing;

const User = struct {};
const Order = struct {};
const UserId = math.Id(User, u32);
const OrderId = math.Id(Order, u32);

test "Id makes one type for each tag" {
    comptime std.debug.assert(UserId != OrderId);
    comptime std.debug.assert(UserId == math.Id(User, u32));
    try testing.expectEqual(@sizeOf(u32), @sizeOf(UserId));
    try testing.expectEqual(User, UserId.tag);
}

test "Id converts, parses and writes its number" {
    const id: UserId = .from(42);
    try testing.expectEqual(42, id.int());
    try testing.expectEqual(id, try UserId.parse("42"));
    try testing.expectError(error.InvalidCharacter, UserId.parse("-1"));
    try testing.expectError(error.Overflow, UserId.parse("4294967296"));
    try testing.expectFmt("42", "{f}", .{id});
}

test "Id goes through JSON as a number" {
    const text = try std.json.Stringify.valueAlloc(testing.allocator, UserId.from(42), .{});
    defer testing.allocator.free(text);
    const parsed = try std.json.parseFromSlice(UserId, testing.allocator, "42", .{});
    defer parsed.deinit();
    try testing.expectEqualStrings("42", text);
    try testing.expectEqual(UserId.from(42), parsed.value);
}

// This test records a limit of `std.zon`, which reads an enum from a name only.
test "std.zon cannot read an Id from a number" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;

    const result = std.zon.parse.fromSlice(UserId, .{
        .gpa = testing.allocator,
        .arena = arena.allocator(),
        .source = "42",
        .diagnostics = &diagnostics,
    });

    try testing.expectError(error.ParseZon, result);
}
