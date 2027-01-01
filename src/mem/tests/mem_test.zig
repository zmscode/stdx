const std = @import("std");
const mem = @import("../mem.zig");

const testing = std.testing;

test {
    _ = @import("bytes_test.zig");
    _ = @import("slot_map_test.zig");
}
const findLastNonZero = mem.findLastNonZero;
const findWord = mem.findWord;
const lines = mem.lines;
const ByteSize = mem.ByteSize;

test ByteSize {
    const size: ByteSize = try .of(64, .kib);
    var buffer: [16]u8 = undefined;

    try testing.expectEqual(65_536, size.bytes);
    try testing.expectEqualStrings("64KiB", try std.mem.print(&buffer, "{f}", .{size}));
    try testing.expectError(error.Overflow, ByteSize.of(19, .eb));
}

test "ByteSize writes the largest unit that loses no byte" {
    const cases = [_]struct { u64, []const u8 }{
        .{ 0, "0B" },
        .{ 999, "999B" },
        .{ 1000, "1kB" },
        .{ 1024, "1KiB" },
        .{ 1500, "1500B" },
        .{ 1_024_000, "1000KiB" },
        .{ 10_000_000, "10MB" },
        .{ std.math.maxInt(u64), "18446744073709551615B" },
    };

    for (cases) |case| {
        var buffer: [32]u8 = undefined;
        const size: ByteSize = .{ .bytes = case[0] };

        try testing.expectEqualStrings(case[1], try std.mem.print(&buffer, "{f}", .{size}));
    }
}

test lines {
    var iterator = lines("name\r\nada\n");

    try std.testing.expectEqualStrings("name", iterator.next().?.text);
    try std.testing.expectEqual(6, iterator.next().?.offset);
    try std.testing.expectEqual(null, iterator.next());
}

test findWord {
    const index = findWord("source_env x source", "source", isName);

    try std.testing.expectEqual(13, index);
}

test findLastNonZero {
    const block = [_]u8{ 'h', 'i', 0, 0, 0, 0 };

    try std.testing.expectEqual(1, findLastNonZero(&block));
    try std.testing.expectEqual(null, findLastNonZero(""));
}

fn expectLines(input: []const u8, expected: []const []const u8) !void {
    var iterator = mem.lines(input);

    for (expected, 1..) |text, number| {
        const line = iterator.next().?;
        try testing.expectEqualStrings(text, line.text);
        try testing.expectEqual(number, line.number);
    }

    try testing.expectEqual(null, iterator.next());
}

test "line ends" {
    try expectLines("", &.{});
    try expectLines("a", &.{"a"});
    try expectLines("a\n", &.{"a"});
    try expectLines("a\n\n", &.{ "a", "" });
    try expectLines("\r\n", &.{""});
    try expectLines("a\r\nb", &.{ "a", "b" });
    try expectLines("a\r", &.{"a\r"});
    try expectLines("a\r\r\n", &.{"a\r"});
}

test "peek does not step, and rest is the input that is left" {
    var iterator = mem.lines("one\ntwo");

    try testing.expectEqualStrings("one", iterator.peek().?.text);
    try testing.expectEqualStrings("one\ntwo", iterator.rest());
    try testing.expectEqualStrings("one", iterator.next().?.text);
    try testing.expectEqualStrings("two", iterator.rest());
    try testing.expectEqual(4, iterator.next().?.offset);
    try testing.expectEqualStrings("", iterator.rest());
    try testing.expectEqual(null, iterator.peek());
}

test "fuzz: as a split at each newline" {
    try testing.fuzz({}, fuzzLines, .{});
}

fn fuzzLines(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const input = buffer[0..smith.slice(&buffer)];
    var iterator = mem.lines(input);
    var parts = std.mem.splitScalar(u8, input, '\n');
    var offset: usize = 0;

    while (parts.next()) |part| {
        const is_last = parts.peek() == null;
        if (is_last and part.len == 0) break;

        const text = if (is_last) part else std.mem.cutSuffix(u8, part, "\r") orelse part;
        const line = iterator.next().?;
        try testing.expectEqualStrings(text, line.text);
        try testing.expectEqual(offset, line.offset);
        offset += part.len + 1;
    }

    try testing.expectEqual(null, iterator.next());
}

fn isName(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

test "findWord at both ends, and inside longer words" {
    try testing.expectEqual(0, mem.findWord("source", "source", isName));
    try testing.expectEqual(2, mem.findWord("x source", "source", isName));
    try testing.expectEqual(null, mem.findWord("source_env", "source", isName));
    try testing.expectEqual(null, mem.findWord("source_env", "env", isName));
    try testing.expectEqual(null, mem.findWord("ab", "abc", isName));
    try testing.expectEqual(null, mem.findWord("", "a", isName));
    try testing.expectEqual(null, mem.findWord("a b", "", isName));
}

test "findLastNonZero at each position of blocks and remainders" {
    var buffer: [200]u8 = @splat(0);

    for (0..buffer.len + 1) |len| {
        try testing.expectEqual(null, mem.findLastNonZero(buffer[0..len]));

        for (0..len) |index| {
            buffer[index] = 0x80;
            defer buffer[index] = 0;

            try testing.expectEqual(index, mem.findLastNonZero(buffer[0..len]));
        }
    }
}

test "fuzz: findLastNonZero as std.mem.findLastNone" {
    try testing.fuzz({}, fuzzFindLastNonZero, .{});
}

fn fuzzFindLastNonZero(_: void, smith: *testing.Smith) !void {
    var buffer: [256]u8 = undefined;
    const bytes = buffer[0..smith.slice(&buffer)];

    try testing.expectEqual(std.mem.findLastNone(u8, bytes, &.{0}), mem.findLastNonZero(bytes));
}

test "ByteSize constants" {
    const Size = mem.ByteSize;
    const expected = [_]struct { Size, u64 }{
        .{ .b(512), 512 },
        .{ .kb(2), 2000 },
        .{ .kib(4), 4096 },
        .{ .mb(3), 3_000_000 },
        .{ .mib(1), 1 << 20 },
        .{ .gb(2), 2_000_000_000 },
        .{ .gib(2), 2 << 30 },
    };

    for (expected) |case| {
        try std.testing.expectEqual(case[1], case[0].bytes);
    }
}

test "head and tail give the ends of a list" {
    const items = [_]u32{ 1, 2, 3 };

    try testing.expectEqualSlices(u32, &.{ 1, 2 }, mem.head(&items, 2));
    try testing.expectEqualSlices(u32, &.{ 2, 3 }, mem.tail(&items, 2));
    try testing.expectEqualSlices(u32, &items, mem.head(&items, 9));
    try testing.expectEqualSlices(u32, &items, mem.tail(&items, std.math.maxInt(usize)));
    try testing.expectEqual(0, mem.head(&items, 0).len);
    try testing.expectEqual(0, mem.tail(&items, 0).len);
}

test "head and tail keep const, and drop a sentinel" {
    var buffer = [_]u8{ 'a', 'b', 'c' };
    mem.tail(&buffer, 1)[0] = 'z';
    try testing.expectEqualStrings("abz", &buffer);

    const name: [:0]const u8 = "name";
    try testing.expectEqual([]const u8, @TypeOf(mem.head(name, 2)));
    try testing.expectEqualStrings("me", mem.tail(name, 2));
}

test "headLines and tailLines give whole lines" {
    const Case = struct { text: []const u8, count: usize, first: []const u8, last: []const u8 };
    const cases = [_]Case{
        .{ .text = "a\nb\nc\n", .count = 2, .first = "a\nb\n", .last = "b\nc\n" },
        .{ .text = "a\nb\nc", .count = 2, .first = "a\nb\n", .last = "b\nc" },
        .{ .text = "a\r\nb\r\n", .count = 1, .first = "a\r\n", .last = "b\r\n" },
        .{ .text = "a\n\n", .count = 1, .first = "a\n", .last = "\n" },
        .{ .text = "a\n", .count = 5, .first = "a\n", .last = "a\n" },
        .{ .text = "\n", .count = 1, .first = "\n", .last = "\n" },
        .{ .text = "a", .count = 0, .first = "", .last = "" },
        .{ .text = "", .count = 3, .first = "", .last = "" },
    };

    for (cases) |case| {
        try testing.expectEqualStrings(case.first, mem.headLines(case.text, case.count));
        try testing.expectEqualStrings(case.last, mem.tailLines(case.text, case.count));
    }
}
