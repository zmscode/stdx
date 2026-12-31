const std = @import("std");
const Dict = @import("../Dict.zig");

const testing = std.testing;

test "put, get and remove keep the order" {
    var dict: Dict = .init(testing.allocator);
    defer dict.deinit();

    try dict.putAll(&.{ .{ "a", "1" }, .{ "b", "2" }, .{ "c", "3" }, .{ "a", "4" } });
    try testing.expectEqual(3, dict.count());
    try testing.expectEqualStrings("4", dict.get("a").?);
    try testing.expectEqualStrings("a", dict.keys()[0]);

    try testing.expect(dict.remove("a"));
    try testing.expect(!dict.remove("a"));
    try testing.expect(!dict.has("a"));
    try testing.expectEqual(null, dict.get("A"));
    try testing.expectEqualStrings("b", dict.keys()[0]);
    try testing.expectEqualStrings("c", dict.keys()[1]);
    try testing.expectEqualStrings("3", dict.values()[1]);
}

test "a slice stays valid after put and remove, and input is copied" {
    var dict: Dict = .init(testing.allocator);
    defer dict.deinit();

    var key = "name".*;
    var value = "first".*;
    try dict.put(&key, &value);
    key = "XXXX".*;
    value = "YYYYY".*;

    const old = dict.get("name").?;
    try dict.put("name", "second");
    try dict.put("name", dict.get("name").?);
    try testing.expect(dict.remove("name"));
    try testing.expectEqualStrings("first", old);
}

test "getAs reads each kind of type" {
    var dict: Dict = .init(testing.allocator);
    defer dict.deinit();
    try dict.putAll(&.{ .{ "n", "300" }, .{ "f", "0.5" }, .{ "b", "true" }, .{ "e", "slow" } });

    const Speed = enum { fast, slow };
    try testing.expectEqual(300, try dict.getAs(u16, "n"));
    try testing.expectEqual(0.5, try dict.getAs(f32, "f"));
    try testing.expectEqual(true, try dict.getAs(bool, "b"));
    try testing.expectEqual(Speed.slow, try dict.getAs(Speed, "e"));
    try testing.expectEqual(null, try dict.getAs(u16, "missing"));

    try testing.expectError(error.Overflow, dict.getAs(u8, "n"));
    try testing.expectError(error.InvalidCharacter, dict.getAs(u16, "e"));
    try testing.expectError(error.InvalidCharacter, dict.getAs(Speed, "n"));
}

test "clear empties the dictionary for new entries" {
    var dict: Dict = .init(testing.allocator);
    defer dict.deinit();

    try dict.put("a", "1");
    dict.clear();
    try testing.expectEqual(0, dict.count());
    try dict.put("b", "2");
    try testing.expectEqualStrings("2", dict.get("b").?);
}

fn fill(gpa: std.mem.Allocator) !void {
    var dict: Dict = .init(gpa);
    defer dict.deinit();

    try dict.putAll(&.{ .{ "a", "1" }, .{ "b", "2" }, .{ "a", "3" } });
}

test "each failure of an allocation leaks nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, fill, .{});
}
