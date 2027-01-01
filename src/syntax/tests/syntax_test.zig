//! Tests of `stdx.syntax`.

const std = @import("std");
const testing = std.testing;
const syntax = @import("../syntax.zig");
const ByteSet = syntax.ByteSet;
const Cursor = syntax.Cursor;
const Place = syntax.Place;

/// Fails unless `place` has this line and column.
fn expectPlace(line: u64, column: u64, place: Place) !void {
    try testing.expectEqual(line, place.line);
    try testing.expectEqual(column, place.column);
}

test "Place.of counts lines and columns from 1" {
    const text = "ab\r\ncd\n";

    try expectPlace(1, 1, .of(text, 0));
    // The `\r` is the last byte of its line, and the `\n` is after it.
    try expectPlace(1, 4, .of(text, 3));
    try expectPlace(2, 1, .of(text, 4));
    try expectPlace(3, 1, .of(text, text.len));
    try expectPlace(1, 1, .of("", 0));
    try testing.expectEqual(4, Place.of(text, 4).offset);
}

test "Diagnostic holds a place and two texts" {
    const empty: syntax.Diagnostic = .{};
    try testing.expectEqual(0, empty.place.line);
    try testing.expectEqualStrings("", empty.expected);

    const diagnostic: syntax.Diagnostic = .init(.of("x", 1), "a quote", "name");
    try testing.expectEqual(2, diagnostic.place.column);
    try testing.expectEqualStrings("a quote", diagnostic.expected);
    try testing.expectEqualStrings("name", diagnostic.name);
}

test "ByteSet holds exactly its bytes" {
    const vowels: ByteSet = .init("aeiouaa");
    const digits: ByteSet = .range('0', '9');
    const both = vowels.join(digits);

    for (0..256) |value| {
        const byte: u8 = @intCast(value);
        const is_vowel = std.mem.findScalar(u8, "aeiou", byte) != null;
        try testing.expectEqual(is_vowel, vowels.has(byte));
        try testing.expectEqual(std.ascii.isDigit(byte), digits.has(byte));
        try testing.expectEqual(is_vowel or std.ascii.isDigit(byte), both.has(byte));
        try testing.expect(!ByteSet.init("").has(byte));
        try testing.expect(!ByteSet.range(2, 1).has(byte));
        try testing.expect(ByteSet.range(0, 255).has(byte));
    }
}

test "ByteSet is known at comptime" {
    const set = comptime ByteSet.range('a', 'c').join(.init("_"));
    comptime std.debug.assert(set.has('_') and !set.has('d'));
}

test "Cursor reads bytes and stops at the end" {
    var cursor: Cursor = .{ .text = "ab" };

    try testing.expectEqual('a', cursor.peek());
    try testing.expectEqual('b', cursor.peekAt(1));
    try testing.expectEqual(null, cursor.peekAt(2));
    try testing.expectEqual(null, cursor.peekAt(std.math.maxInt(usize)));
    try testing.expectEqual('a', cursor.next());
    try testing.expectEqualStrings("b", cursor.rest());
    try testing.expectEqual('b', cursor.next());
    try testing.expect(cursor.isAtEnd());
    try testing.expectEqual(null, cursor.next());
    try testing.expectEqual(null, cursor.peek());
    try testing.expect(!cursor.eat('a'));
    try testing.expectEqual(2, cursor.index);
}

test "Cursor moves only past a full match" {
    var cursor: Cursor = .{ .text = "export X" };

    try testing.expect(!cursor.eatText("exporter"));
    try testing.expect(!cursor.eat('x'));
    try testing.expectEqual(0, cursor.index);
    try testing.expect(cursor.eatText("export "));
    try testing.expect(cursor.eat('X'));
    try testing.expect(cursor.isAtEnd());
    try testing.expect(cursor.eatText(""));
}

test "Cursor takes runs" {
    var cursor: Cursor = .{ .text = "123abc=rest" };

    try testing.expectEqualStrings("123", cursor.takeWhile(.range('0', '9')));
    try testing.expectEqualStrings("", cursor.takeWhile(.range('0', '9')));
    try testing.expectEqualStrings("abc", cursor.takeUntil("\n="));
    try testing.expectEqualStrings("", cursor.takeUntil("="));
    try testing.expectEqualStrings("=rest", cursor.takeUntil(""));
    try testing.expectEqualStrings("", cursor.takeUntil("="));
    try testing.expect(cursor.isAtEnd());
}

test "Cursor finds a stop at each offset of a long text" {
    // Longer than a block of SIMD bytes, so both loops of the search run.
    var text: [200]u8 = @splat('a');
    for (0..text.len) |at| {
        text[at] = ',';
        var cursor: Cursor = .{ .text = &text };
        try testing.expectEqual(at, cursor.takeUntil(",\n").len);
        text[at] = 'a';
    }
}

test "Cursor tells its place" {
    var cursor: Cursor = .{ .text = "a\nbc" };
    _ = cursor.takeUntil("c");

    try expectPlace(2, 2, cursor.place());
}

test "fuzz: a cursor stays inside its text" {
    try testing.fuzz({}, fuzzCursor, .{});
}

fn fuzzCursor(_: void, smith: *testing.Smith) !void {
    var buffer: [96]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const letters: ByteSet = .range('a', 'z');
    var cursor: Cursor = .{ .text = text };

    // Each turn reads one byte or more, so the length of the text limits the loop.
    while (!cursor.isAtEnd()) {
        const start = cursor.index;
        const run = cursor.takeUntil(",\n");
        const expected = std.mem.findAny(u8, text[start..], ",\n") orelse text.len - start;
        try testing.expectEqual(expected, run.len);
        _ = cursor.next();
        for (cursor.takeWhile(letters)) |byte| try testing.expect(letters.has(byte));

        try testing.expect(cursor.index > start and cursor.index <= text.len);
    }
    const lines = std.mem.countScalar(u8, text, '\n') + 1;
    try testing.expectEqual(lines, cursor.place().line);
}
