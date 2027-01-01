//! Tests of `stdx.syntax.Lexer`.

const std = @import("std");
const testing = std.testing;
const syntax = @import("../syntax.zig");
const ByteSet = syntax.ByteSet;

const Kind = enum { name, number, equals, arrow, minus, string, body };
const Mode = enum { outer, inner };

const blanks: ByteSet = .init(" \n");
const digits: ByteSet = .range('0', '9');
const letters: ByteSet = .range('a', 'z');

const Lexer = syntax.Lexer(Kind, Mode, &.{
    .{ .mode = .outer, .match = .{ .run = .{ .first = blanks, .rest = blanks } }, .kind = null },
    .{ .mode = .outer, .match = .{ .delimited = .{ .open = "/*", .close = "*/" } }, .kind = null },
    .{ .mode = .outer, .match = .{ .delimited = .{ .open = "\"", .close = "\"", .escape = '\\' } }, .kind = .string },
    .{ .mode = .outer, .match = .{ .run = .{ .first = letters, .rest = letters.join(digits) } }, .kind = .name },
    .{ .mode = .outer, .match = .{ .run = .{ .first = digits, .rest = digits } }, .kind = .number },
    // The longer literal comes first, or it can never match.
    .{ .mode = .outer, .match = .{ .literal = "->" }, .kind = .arrow },
    .{ .mode = .outer, .match = .{ .literal = "-" }, .kind = .minus },
    .{ .mode = .outer, .match = .{ .literal = "=" }, .kind = .equals, .then = .inner },
    .{ .mode = .inner, .match = .{ .run = .{ .first = .init("abc "), .rest = .init("abc ") } }, .kind = .body },
    .{ .mode = .inner, .match = .{ .literal = ";" }, .kind = null, .then = .outer },
});

const Expected = struct { Kind, []const u8 };

fn expectTokens(text: []const u8, expected: []const Expected) !void {
    var lexer: Lexer = try .init(text, .outer);
    for (expected) |want| {
        const token = (try lexer.next()).?;
        try testing.expectEqual(want[0], token.kind);
        try testing.expectEqualStrings(want[1], lexer.slice(token));
    }
    try testing.expectEqual(null, try lexer.next());
}

test "Lexer takes the first rule that matches, and skips" {
    try expectTokens("a1 12-> - /* x * / */b", &.{
        .{ .name, "a1" }, .{ .number, "12" }, .{ .arrow, "->" }, .{ .minus, "-" }, .{ .name, "b" },
    });
    try expectTokens("", &.{});
    try expectTokens("  /**/ ", &.{});
}

test "Lexer changes its mode with a token" {
    try expectTokens("x = a b;y", &.{
        .{ .name, "x" }, .{ .equals, "=" }, .{ .body, " a b" }, .{ .name, "y" },
    });
}

test "Lexer takes an escape with the byte after it" {
    try expectTokens("\"a\\\"b\\\\\" z", &.{ .{ .string, "\"a\\\"b\\\\\"" }, .{ .name, "z" } });
}

test "Lexer stops at the wrong bytes" {
    const cases = [_]struct { []const u8, Lexer.Error, u32 }{
        .{ "a ?", error.UnknownByte, 2 },
        .{ "a /* b", error.Unterminated, 2 },
        .{ "\"a\\\"", error.Unterminated, 0 },
        .{ "\"a\\", error.Unterminated, 0 },
        .{ "= x", error.UnknownByte, 2 },
    };
    for (cases) |case| {
        var lexer: Lexer = try .init(case[0], .outer);
        const found = while (lexer.next()) |token| {
            if (token == null) return error.NoError;
        } else |err| err;
        try testing.expectEqual(case[1], found);
        try testing.expectEqual(case[2], lexer.index);
    }
}

test "Lexer.readAll keeps each token" {
    var lexer: Lexer = try .init("ab = c;", .outer);
    var tokens = try lexer.readAll(testing.allocator);
    defer tokens.deinit(testing.allocator);

    try testing.expectEqualSlices(Kind, &.{ .name, .equals, .body }, tokens.items(.kind));
    try testing.expectEqualSlices(u32, &.{ 0, 3, 4 }, tokens.items(.start));
    try testing.expectEqualSlices(u32, &.{ 2, 4, 6 }, tokens.items(.end));

    var wrong: Lexer = try .init("a ?", .outer);
    try testing.expectError(error.UnknownByte, wrong.readAll(testing.allocator));
}

test "fuzz: Lexer gives tokens in order, or an error" {
    try testing.fuzz({}, fuzzLexer, .{});
}

fn fuzzLexer(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var lexer: Lexer = try .init(text, .outer);
    var end: u32 = 0;
    while (lexer.next() catch return) |token| {
        try testing.expect(token.start >= end and token.end > token.start);
        try testing.expect(token.end <= text.len);
        end = token.end;
    }
}
