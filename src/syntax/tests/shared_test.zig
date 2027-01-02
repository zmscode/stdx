//! Tests of the parts that the grammars share.

const std = @import("std");
const testing = std.testing;
const syntax = @import("../syntax.zig");

test "numberLength takes a sign, a fraction and an exponent" {
    const cases = [_]struct { []const u8, ?usize }{
        .{ "1", 1 },     .{ "+1.5x", 4 },  .{ "-.5", 3 },   .{ "5.", 2 },  .{ "1.5.5", 3 },
        .{ "2e-3,", 4 }, .{ "1em", 1 },    .{ "1e+", 1 },   .{ "", null }, .{ ".", null },
        .{ "+", null },  .{ "-e1", null }, .{ "x1", null },
    };
    for (cases) |case| try testing.expectEqual(case[1], syntax.numberLength(case[0]));
}

test "matchEscape is the other direction of writeEscaped" {
    const escapes = [_]syntax.Escape{ .{ .byte = '\n', .text = "\\n" }, .{ .byte = '\\', .text = "\\\\" }, .{ .byte = '&', .text = "&amp;" } };
    var buffer: [512]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    for (0..256) |byte| {
        out.end = 0;
        try syntax.writeEscaped(&out, &.{@intCast(byte)}, &escapes);
        const written = out.buffered();
        if (syntax.matchEscape(written, &escapes)) |found| {
            try testing.expectEqual(byte, found.byte);
            try testing.expectEqual(written.len, found.len);
        } else {
            try testing.expectEqualStrings(&.{@intCast(byte)}, written);
        }
    }
}

test "findInvalidUtf8, Lines and failAt give places" {
    try testing.expectEqual(null, syntax.findInvalidUtf8("a é"));
    try testing.expectEqual(2, syntax.findInvalidUtf8("ab\xffc"));
    try testing.expectEqual(1, syntax.findInvalidUtf8("a\xc3"));

    var lines: syntax.Lines = .{ .text = "a\nb\nc" };
    try testing.expectEqual(1, lines.at(1));
    try testing.expectEqual(2, lines.at(2));
    try testing.expectEqual(2, lines.at(2));
    try testing.expectEqual(3, lines.at(5));

    var diagnostic: syntax.Diagnostic = .{};
    try testing.expectEqual(error.Wrong, syntax.Diagnostic.failAt(&diagnostic, error.Wrong, "\xEF\xBB\xBFab", 4, "a b"));
    try testing.expectEqual(2, diagnostic.place.column);
    try testing.expectEqual(error.Wrong, syntax.Diagnostic.fail(null, error.Wrong, .{}, "", ""));
}

const Kind = enum { word, string, comment, number };
const Mode = enum { list, line };
const Table = syntax.Lexer(Kind, Mode, &.{
    .{ .mode = .list, .match = .{ .run = .{ .first = .init(" "), .rest = .init(" ") } }, .kind = null },
    .{ .mode = .list, .match = .{ .delimited = .{ .open = "/*", .close = "*/", .is_open_ended = true } }, .kind = .comment },
    .{ .mode = .list, .match = .{ .delimited = .{ .open = "\"", .close = "\"" } }, .kind = .string },
    .{ .mode = .list, .match = .{ .scan = syntax.numberLength }, .kind = .number },
    .{ .mode = .list, .match = .{ .run = .{ .first = .letters, .rest = .letters } }, .kind = .word },
    .{ .mode = .line, .match = .{ .run = .{ .first = .complement(.init("\n")), .rest = .complement(.init("\n")) } }, .kind = .word },
    .{ .mode = .line, .match = .{ .literal = "\n" }, .kind = null },
});

test "take reads from a cursor in the mode that the caller gives" {
    var cursor: syntax.Cursor = .{ .text = "ab -1.5 \"c d\" /* e" };
    const expected = [_]struct { Kind, []const u8 }{
        .{ .word, "ab" }, .{ .number, "-1.5" }, .{ .string, "\"c d\"" }, .{ .comment, "/* e" },
    };
    for (expected) |pair| {
        const found = (try Table.take(&cursor, .list)).?;
        try testing.expectEqual(pair[0], found.kind);
        try testing.expectEqualStrings(pair[1], found.text);
    }
    try testing.expectEqual(null, try Table.take(&cursor, .list));

    var wrong: syntax.Cursor = .{ .text = "a ?" };
    _ = try Table.take(&wrong, .list);
    try testing.expectError(error.UnknownByte, Table.take(&wrong, .list));
    try testing.expectEqual(2, wrong.index);
}

test "a run up to few bytes ends at each length" {
    // The fast search must agree with the search byte by byte at each block edge.
    var text: [200]u8 = @splat('x');
    for (1..text.len) |end| {
        text[end] = '\n';
        var cursor: syntax.Cursor = .{ .text = &text };
        try testing.expectEqual(end, (try Table.take(&cursor, .line)).?.text.len);
        text[end] = 'x';
    }
    var cursor: syntax.Cursor = .{ .text = &text };
    try testing.expectEqual(text.len, (try Table.take(&cursor, .line)).?.text.len);
}

test "Stream counts its offset and lines" {
    var source: std.Io.Reader = .fixed("ab\ncd");
    var stream: syntax.Stream = .{ .source = &source };
    var out: [8]u8 = undefined;
    var len: usize = 0;
    try testing.expectEqual('\n', (try stream.takeRun(1, .{'\n'}, &out, &len)).?);
    stream.countLine();
    try testing.expect(try stream.eat('c'));
    try testing.expect(!try stream.eat('c'));
    try testing.expectEqual(syntax.Place{ .offset = 4, .line = 2, .column = 2 }, stream.placeAt(stream.offset));
    try testing.expectEqual('d', (try stream.peek()).?);
    stream.toss(1);
    try testing.expectEqual(null, try stream.peek());
}

test "peekExpecting names what the mode can take" {
    const Parser = syntax.Parser(Table);
    var diagnostics: [1]syntax.Diagnostic = .{.{}};
    var parser: Parser = .init(try .init("?", .list), &diagnostics);
    try testing.expectError(error.UnknownByte, parser.peekExpecting(.{ .list = "a word", .line = "a line" }));
    try testing.expectEqualStrings("a word", diagnostics[0].expected);

    // A full list keeps the first error.
    parser.lexer.mode = .line;
    parser.lexer.text = "";
    try testing.expectEqual(null, try parser.peekExpecting(.{ .list = "", .line = "" }));
    try testing.expectEqualStrings("a word", diagnostics[0].expected);
}
