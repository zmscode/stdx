//! Tests of `stdx.syntax.Parser`, with a grammar of nested lists of numbers.

const std = @import("std");
const testing = std.testing;
const syntax = @import("../syntax.zig");
const ByteSet = syntax.ByteSet;

const Kind = enum { number, open, close, comma, end };
const Mode = enum { list };
const digits: ByteSet = .range('0', '9');

const Lexer = syntax.Lexer(Kind, Mode, &.{
    .{ .mode = .list, .match = .{ .run = .{ .first = .init(" "), .rest = .init(" ") } }, .kind = null },
    .{ .mode = .list, .match = .{ .run = .{ .first = digits, .rest = digits } }, .kind = .number },
    .{ .mode = .list, .match = .{ .literal = "[" }, .kind = .open },
    .{ .mode = .list, .match = .{ .literal = "]" }, .kind = .close },
    .{ .mode = .list, .match = .{ .literal = "," }, .kind = .comma },
    .{ .mode = .list, .match = .{ .literal = ";" }, .kind = .end },
});

const Parser = syntax.Parser(Lexer);

/// Reads a number, or a list of values. Gives the count of the numbers.
fn value(parser: *Parser) Parser.Error!u32 {
    if (try parser.accept(.open) == null) {
        _ = try parser.expect(.number, "a number");
        return 1;
    }
    try parser.enter();
    defer parser.leave();
    var count: u32 = 0;
    while (try parser.accept(.close) == null) {
        if (count > 0) _ = try parser.expect(.comma, "a `,` or a `]`");
        count += try value(parser);
    }
    return count;
}

fn start(text: []const u8, diagnostics: []syntax.Diagnostic) !Parser {
    return .init(try .init(text, .list), diagnostics);
}

test "skipPast is linear over many marks with no close" {
    const Mark = enum { text, line };
    const Where = enum { all };
    const Marks = syntax.Lexer(Mark, Where, &.{
        .{ .mode = .all, .match = .{ .delimited = .{ .open = "\"", .close = "\"", .escape = '\\' } }, .kind = .text },
        .{ .mode = .all, .match = .{ .literal = ";" }, .kind = .line },
    });
    // A quote that an escape hides, again and again: each is a mark with no close.
    const marks: [200_000][2]u8 = @splat("\\\"".*);
    var found: [1]syntax.Diagnostic = .{.{}};
    var parser: syntax.Parser(Marks) = .init(try .init("\"" ++ std.mem.asBytes(&marks), .all), &found);
    parser.skipPast(&.{.line});
    try testing.expectEqual(null, try parser.next());
}

test "Parser reads nested lists" {
    var diagnostics: [1]syntax.Diagnostic = undefined;
    var parser = try start("[1, [2, 3], []]", &diagnostics);

    try testing.expectEqual(3, try value(&parser));
    try testing.expectEqual(null, try parser.next());
    try testing.expectEqual(0, parser.depth);
    try testing.expectEqual(0, parser.errors().len);
}

test "Parser records what it expected, and where" {
    const cases = [_]struct { []const u8, Parser.Error, u64, []const u8 }{
        .{ "[1 2]", error.UnexpectedToken, 4, "a `,` or a `]`" },
        .{ "[1,", error.UnexpectedToken, 4, "a number" },
        .{ "[?]", error.UnknownByte, 2, "a byte that starts a token" },
        .{ "[[[1]]]", error.TooDeep, 4, "less nesting" },
    };
    for (cases) |case| {
        var diagnostics: [4]syntax.Diagnostic = undefined;
        var parser = try start(case[0], &diagnostics);
        parser.depth_max = 2;

        try testing.expectError(case[1], value(&parser));
        try testing.expectEqual(1, parser.errors().len);
        try testing.expectEqual(case[2], parser.errors()[0].place.column);
        try testing.expectEqualStrings(case[3], parser.errors()[0].expected);
        try testing.expectEqual(0, parser.depth);
    }
}

test "Parser.skipPast finds each error in one run" {
    var diagnostics: [2]syntax.Diagnostic = undefined;
    var parser = try start("1; [,2]; ?? 3; 4 5; ,; 6;", &diagnostics);
    var total: u32 = 0;

    while (parser.peek() catch @as(?Parser.Token, null) != null or parser.lexer.index < parser.lexer.text.len) {
        const count = value(&parser) catch {
            parser.skipPast(&.{.end});
            continue;
        };
        _ = parser.expect(.end, "a `;`") catch {
            parser.skipPast(&.{.end});
            continue;
        };
        total += count;
    }

    try testing.expectEqual(2, total);
    // The list holds two errors, and drops the later ones.
    try testing.expectEqual(2, parser.errors().len);
    try testing.expectEqual(5, parser.errors()[0].place.column);
}

test "Parser with no room for errors still gives them" {
    var parser = try start("]", &.{});
    try testing.expectError(error.UnexpectedToken, value(&parser));
    try testing.expectEqual(0, parser.errors().len);
}

test "fuzz: Parser ends with a value or an error" {
    try testing.fuzz({}, fuzzParser, .{});
}

fn fuzzParser(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    var diagnostics: [4]syntax.Diagnostic = undefined;
    var parser = try start(buffer[0..smith.slice(&buffer)], &diagnostics);
    parser.depth_max = 16;
    _ = value(&parser) catch parser.skipPast(&.{.end});
}
