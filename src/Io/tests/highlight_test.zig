const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const highlight = terminal.highlight;
const CodeBlock = terminal.CodeBlock;

/// A terminal that writes to `buffer`.
const Fixed = struct {
    buffer: [4096]u8 = undefined,
    writer: std.Io.Writer = undefined,

    fn start(fixed: *Fixed, mode: std.Io.Terminal.Mode) std.Io.Terminal {
        fixed.writer = .fixed(&fixed.buffer);

        return .{ .writer = &fixed.writer, .mode = mode };
    }

    fn expect(fixed: *Fixed, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, fixed.writer.buffered());
    }

    fn expectScreen(fixed: *Fixed, screen: *const terminal.Screen, expected: []const u8) !void {
        _ = fixed.start(.no_color);
        try screen.writeText(&fixed.writer);
        try fixed.expect(expected);
    }
};

/// Writes each token as `kind:text`.
fn expectTokens(text: []const u8, language: highlight.Language, expected: []const u8) !void {
    var tokens: [64]highlight.Token = undefined;
    var buffer: [1024]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    for (highlight.line(&tokens, text, language)) |token| {
        try out.print("{t}:{s};", .{ token.kind, text[token.start..token.end] });
    }
    try testing.expectEqualStrings(expected, out.buffered());
}

test "Language.fromPath reads the end of a path" {
    try testing.expectEqual(.zig, highlight.Language.fromPath("src/a.zig"));
    try testing.expectEqual(.zig, highlight.Language.fromPath("build.zig.zon"));
    try testing.expectEqual(.json, highlight.Language.fromPath("a.json"));
    try testing.expectEqual(.plain, highlight.Language.fromPath("a.txt"));
}

test "a line of Zig has tokens, with its comments" {
    try expectTokens("pub fn add(a: u32) Sum { // sum", .zig, "keyword:pub;keyword:fn;function:add;punctuation:(;punctuation::;type_name:u32;punctuation:);type_name:Sum;punctuation:{;comment:// sum;");
    try expectTokens("/// Doc.", .zig, "doc_comment:/// Doc.;");
    try expectTokens("//! File.", .zig, "doc_comment://! File.;");
    try expectTokens("x = @min(1, null) ++ \"//no\";", .zig, "punctuation:=;builtin:@min;punctuation:(;number:1;punctuation:,;literal:null;punctuation:);punctuation:++;string:\"//no\";punctuation:;;");
    try expectTokens("  // only", .zig, "comment:// only;");
    try expectTokens("", .zig, "");
    try expectTokens("const a = 1;", .plain, "");
}

test "a line of JSON has tokens, also when it is not correct" {
    try expectTokens("{\"a\": [1.5e-3, true, \"b\"]} // c", .json, "punctuation:{;key:\"a\";punctuation::;punctuation:[;number:1.5e-3;punctuation:,;literal:true;punctuation:,;string:\"b\";punctuation:];punctuation:};comment:// c;");
    try expectTokens("nope - @ \"open", .json, "invalid:nope;invalid:-;invalid:@;invalid:\"open;");
    try expectTokens("\"a\\\"", .json, "invalid:\"a\\\";");
}

test "a long line and a full buffer do not fail" {
    const long: [highlight.line_len_max + 10]u8 = @splat('1');
    var tokens: [2]highlight.Token = undefined;
    const found = highlight.line(&tokens, &long, .zig);
    try testing.expectEqual(highlight.line_len_max, found[0].end);
    try testing.expectEqual(2, highlight.line(&tokens, "a: u8 = 1;", .zig).len);
}

test "spans count in the whole text, and Theme.of gives the style" {
    var buffer: [8]terminal.Span = undefined;
    const theme: highlight.Theme = .{};
    const spans = highlight.spans(&buffer, "a\nconst b = 2;", .zig, theme);
    try testing.expectEqual(2, spans.len);
    try testing.expectEqual(2, spans[0].start);
    try testing.expectEqual(7, spans[0].end);
    try testing.expectEqual(theme.of(.keyword), spans[0].style);
    try testing.expectEqual(theme.of(.number), spans[1].style);
    try testing.expectEqual(0, highlight.spans(&buffer, "const", .zig, .none).len);
    try testing.expectEqual(1, highlight.spans(buffer[0..1], "1 2 3", .zig, theme).len);
}

test "CodeBlock.write numbers the lines and marks a range" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try CodeBlock.write(out, "fn a() void {\n\treturn;\n}\n", .{ .title = "a.zig", .first_line = 9, .highlighted = .{ .first = 10, .last = 10 } });

    try fixed.expect(
        \\╭─ a.zig ──────────────╮
        \\│    9 │ fn a() void { │
        \\│ ▌ 10 │     return;   │
        \\│   11 │ }             │
        \\╰──────────────────────╯
        \\
    );
}

test "CodeBlock.write in ASCII, cut and without a border" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try CodeBlock.write(out, "const name = 12345;", .{ .glyphs = .ascii, .width = 16 });
    try CodeBlock.write(out, "a\x1b[2J\r\n世界", .{ .border = null, .line_numbers = false, .title = "t" });
    try CodeBlock.write(out, "世界世界", .{ .border = null, .line_numbers = false, .width = 4 });
    try CodeBlock.write(out, "abc", .{ .width = 0 });
    try CodeBlock.write(out, "abc", .{ .width = 1 });
    try CodeBlock.write(out, "", .{ .border = null });

    try fixed.expect(
        \\+--------------+
        \\| 1 | const n> |
        \\+--------------+
        \\t
        \\a [2J
        \\世界
        \\世…
        \\
        \\
        \\
    );
}

test "CodeBlock.write colours the tokens" {
    var fixed: Fixed = .{};
    const out = fixed.start(.escape_codes);

    try CodeBlock.write(out, "const", .{ .border = null, .line_numbers = false });

    try fixed.expect("\x1b[0;35mconst\x1b[0m\n");
}

test "CodeBlock.draw scrolls, shows a line and has a scrollbar" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 16 });
    defer screen.deinit(testing.allocator);
    const source = "a\nb\nc\nd\ne\nf";
    var block: CodeBlock = .{};
    var text: Fixed = .{};

    block.draw(screen.area(), source, .{});
    try text.expectScreen(&screen,
        \\╭──────────────╮
        \\│ 1 │ a        ┃
        \\│ 2 │ b        │
        \\╰──────────────╯
        \\
    );
    block.show(5);
    screen.clear();
    block.draw(screen.area(), source, .{});
    try testing.expectEqual(4, block.scroller.offset);
    try testing.expect(block.handle(.{ .key = .up }));
    try testing.expectEqual(3, block.scroller.offset);
    screen.clear();
    block.draw(screen.area(), source, .{ .border = null });
    try text.expectScreen(&screen,
        \\3 │ c          │
        \\4 │ d          ╽
        \\5 │ e          ┃
        \\6 │ f          ┃
        \\
    );
}

test "CodeBlock.write fills a region" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 12 });
    defer screen.deinit(testing.allocator);

    try CodeBlock.write(screen.area(), "a\nb", .{});

    var text: Fixed = .{};
    try text.expectScreen(&screen, "╭──────────╮\n│ 1 │ a    │\n╰──────────╯\n");
}

test "Scroller takes keys and the wheel" {
    var scroller: terminal.Scroller = .{};
    scroller.fit(.init(0, 0, 10, 5), 20, 5);
    scroller.column_max = 10;

    for ([_]terminal.Key{ .{ .code = .page_down }, .{ .code = .end }, .{ .code = .page_up }, .down, .right }) |key| {
        try testing.expect(scroller.handle(.{ .key = key }));
    }
    try testing.expectEqual(11, scroller.offset);
    try testing.expectEqual(8, scroller.column);
    try testing.expect(scroller.handle(.{ .key = .left }));
    try testing.expect(scroller.handle(.{ .key = .{ .code = .home } }));
    try testing.expect(!scroller.handle(.{ .key = .char('x') }));
    try testing.expect(!scroller.handle(.{ .key = .ctrl('a') }));
    const wheel: terminal.Mouse = .{ .position = .{ .row = 1, .column = 1 }, .action = .scroll_down, .button = .none };
    try testing.expect(scroller.handle(.{ .mouse = wheel }));
    try testing.expectEqual(1, scroller.scroll().offset);
    scroller.move(-9);
    try testing.expectEqual(0, scroller.offset);
    var outside = wheel;
    outside.position = .{ .row = 9, .column = 1 };
    try testing.expect(!scroller.handle(.{ .mouse = outside }));
}

test "highlight takes any bytes" {
    try testing.fuzz({}, fuzzLine, .{});
}

fn fuzzLine(_: void, smith: *testing.Smith) !void {
    var bytes: [128]u8 = undefined;
    const text = bytes[0..smith.slice(&bytes)];
    for ([_]highlight.Language{ .zig, .json }) |language| {
        var tokens: [16]highlight.Token = undefined;
        var previous: usize = 0;
        // The tokens are in order, inside the line, and do not overlap.
        for (highlight.line(&tokens, text, language)) |token| {
            try testing.expect(token.start >= previous and token.end > token.start and token.end <= text.len);
            previous = token.end;
        }
    }
}
