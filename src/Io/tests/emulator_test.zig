const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const Io = std.Io;
const Emulator = terminal.Emulator;
const TerminalView = terminal.TerminalView;
const Screen = terminal.Screen;
const Size = terminal.Size;

const small: Size = .{ .rows = 4, .columns = 10 };

fn expectScreen(emulator: *const Emulator, expected: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    try emulator.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
}

fn expectFeed(bytes: []const u8, expected: []const u8) !void {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    emulator.feed(bytes);
    try expectScreen(&emulator, expected);
}

test "text wraps, scrolls into the history and keeps the order" {
    var emulator: Emulator = try .init(testing.allocator, small, .{ .scrollback_max = 2 });
    defer emulator.deinit();
    emulator.feed("one\r\ntwo\r\nthree\r\nfour\r\nfive\r\nsix\r\nabcdefghijkl");

    try expectScreen(&emulator, "five\nsix\nabcdefghij\nkl\n");
    try testing.expectEqual(2, emulator.historyLen());
    try testing.expectEqualStrings("t", emulator.line(2, 0)[0].bytes());
    try testing.expectEqualStrings("f", emulator.line(1, 0)[0].bytes());
}

test "cursor moves, erase, insert and delete" {
    try expectFeed("abc\x1b[1;2HX", "aXc\n\n\n\n");
    try expectFeed("abcdef\x1b[3D\x1b[K", "abc\n\n\n\n");
    try expectFeed("abcdef\r\x1b[2P", "cdef\n\n\n\n");
    try expectFeed("abc\r\x1b[2@", "  abc\n\n\n\n");
    try expectFeed("abcdef\r\x1b[3X", "   def\n\n\n\n");
    try expectFeed("a\r\nb\r\nc\x1b[2;1H\x1b[L", "a\n\nb\nc\n");
    try expectFeed("a\r\nb\r\nc\x1b[1;1H\x1b[M", "b\nc\n\n\n");
    try expectFeed("a\r\nb\x1b[2J", "\n\n\n\n");
    try expectFeed("x\x1b[3b", "xxxx\n\n\n\n");
    try expectFeed("a\tb", "a       b\n\n\n\n");
}

test "a scroll region scrolls alone" {
    try expectFeed("1\r\n2\r\n3\r\n4\x1b[2;3r\x1b[3;1H\n", "1\n3\n\n4\n");
    try expectFeed("1\r\n2\r\n3\x1b[2;3r\x1b[2;1H\x1bM", "1\n\n2\n\n");
}

test "the alternate screen comes and goes" {
    try expectFeed("shell\x1b[?1049h\x1b[Hfull", "full\n\n\n\n");
    try expectFeed("shell\x1b[?1049h\x1b[Hfull\x1b[?1049l!", "shell!\n\n\n\n");
}

test "wide characters, marks, joined emoji and bad bytes" {
    try expectFeed("\u{4e16}\u{754c}|e\u{301}", "\u{4e16}\u{754c}|e\u{301}\n\n\n\n");
    try expectFeed("\u{4e16}\r\x1b[1CX", " X\n\n\n\n");
    try expectFeed("123456789\u{4e16}", "123456789\n\u{4e16}\n\n\n");
    try expectFeed("\u{1F1E6}\u{1F1FA}|", "\u{1F1E6}\u{1F1FA}|\n\n\n\n");
    try expectFeed("a\xffb\xc3(", "a\u{FFFD}b\u{FFFD}\n\n\n\n");
    try expectFeed("\x1b(0qx\x1b(Bq", "\u{2500}\u{2502}q\n\n\n\n");
}

test "a code can come in parts, and strings do not show" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    for ("\x1b[2;3Hok\x1bP1$r\x1b\\\x1b]52;c;aGk=\x07\xe4\xb8\x96") |byte| emulator.feed(&.{byte});
    try expectScreen(&emulator, "\n  ok\u{4e16}\n\n\n");
}

test "colours and attributes" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    emulator.feed("\x1b[1;3;4:3;7;31;48;5;200mA\x1b[0;38;2;1;2;3mB\x1b[38:2::4:5:6mC");
    const cells = emulator.line(0, 0);

    try testing.expect(cells[0].attributes.bold and cells[0].attributes.italic and cells[0].scale.reverse);
    try testing.expectEqual(2, cells[0].attributes.underline_style);
    try testing.expectEqual(@as(u32, 1 << 24 | 1), cells[0].foreground);
    try testing.expectEqual(@as(u32, 2 << 24 | 200), cells[0].background);
    try testing.expectEqual(@as(u32, 3 << 24 | 0x010203), cells[1].foreground);
    try testing.expectEqual(@as(u32, 3 << 24 | 0x040506), cells[2].foreground);
}

test "the title, the replies and the cursor" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    emulator.feed("\x1b]2;build \x01ok\x1b\\ab\x1b[6n\x1b[c");

    try testing.expectEqualStrings("build ok", emulator.title());
    try testing.expectEqualStrings("\x1b[1;3R\x1b[?62;22c", emulator.takeReplies());
    try testing.expectEqualStrings("", emulator.takeReplies());
    try testing.expectEqual(2, emulator.cursor().?.column);
    emulator.feed("\x1b[?25l");
    try testing.expectEqual(null, emulator.cursor());
}

test "piped output ends lines with a line feed alone" {
    var emulator: Emulator = try .init(testing.allocator, small, .{ .input = .piped });
    defer emulator.deinit();
    emulator.feed("one\ntwo\n");
    try expectScreen(&emulator, "one\ntwo\n\n\n");
    emulator.reset();
    try expectScreen(&emulator, "\n\n\n\n");
}

test "resize moves rows to and from the history" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    emulator.feed("1\r\n2\r\n3\r\n4\u{4e16}");
    try emulator.resize(.{ .rows = 2, .columns = 2 });
    try expectScreen(&emulator, "3\n4\n");
    try emulator.resize(.{ .rows = 4, .columns = 10 });
    try expectScreen(&emulator, "1\n2\n3\n4\n");
    try testing.expectEqual(Size{ .rows = 4, .columns = 10 }, emulator.size());
    try emulator.resize(.{ .rows = 0, .columns = 0 });
    emulator.feed("abc\u{4e16}\x1b[5;5H\x1b8");
}

test "lineFeed, scrollUp and blank" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    emulator.feed("a\r\nb\x1b[41m");
    emulator.lineFeed();
    emulator.scrollUp(1);

    try expectScreen(&emulator, "b\n\n\n\n");
    try testing.expectEqual(@as(u32, 1 << 24 | 1), emulator.blank().background);
}

test "keys, pasted text, mouse and focus become the codes of xterm" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    var buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    for ([_]terminal.Key{ .up, .ctrl('c'), .alt('b'), .enter, .backspace, .function(1), .function(5), .with(.left, .{ .ctrl = true }), .delete, .char(0x4e16) }) |key| {
        try emulator.writeKey(&out, key);
    }
    try testing.expectEqualStrings("\x1b[A\x03\x1bb\r\x7f\x1bOP\x1b[15~\x1b[1;5D\x1b[3~\u{4e16}", out.buffered());

    out = .fixed(&buffer);
    emulator.feed("\x1b[?1h\x1b[?2004h\x1b[?1004h\x1b[?1000h\x1b[?1006h");
    try emulator.writeKey(&out, .up);
    try emulator.writePaste(&out, "a\x1b[201~\n");
    try emulator.writeFocus(&out, true);
    const click: terminal.Mouse = .{ .position = .{ .row = 1, .column = 2 }, .action = .press, .button = .left };
    try testing.expect(try emulator.writeMouse(&out, click));
    const move: terminal.Mouse = .{ .position = .{}, .action = .move, .button = .none };
    try testing.expect(!try emulator.writeMouse(&out, move));
    try testing.expectEqualStrings("\x1bOA\x1b[200~a[201~\n\x1b[201~\x1b[I\x1b[<0;3;2M", out.buffered());
}

test "the view draws colours, the cursor and the history" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    var screen: Screen = try .init(testing.allocator, small);
    defer screen.deinit(testing.allocator);
    var view: TerminalView = .{};
    emulator.feed("1\r\n2\r\n3\r\n4\r\n5\r\n\x1b[7mok");

    view.draw(screen.area(), &emulator, .{});
    try testing.expectEqual(3, screen.cursor.?.row);
    try testing.expect(screen.cells[30].scale.reverse);

    var buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const wheel: terminal.Event = .{ .mouse = .{ .position = .{}, .action = .scroll_up, .button = .none } };
    try testing.expectEqual(.changed, try view.handle(screen.area(), wheel, &emulator, &out));
    try testing.expectEqual(2, view.scroll);
    // New output does not move the text of a view in the history.
    emulator.feed("\r\nmore");
    screen.clear();
    view.draw(screen.area(), &emulator, .{ .focused = false });
    try testing.expectEqual(3, view.scroll);
    try testing.expectEqualStrings("1", screen.cells[0].bytes());
    try testing.expectEqual(0, out.end);

    try testing.expectEqual(.used, try view.handle(screen.area(), .{ .key = .char('x') }, &emulator, &out));
    try testing.expectEqual(0, view.scroll);
    try testing.expectEqualStrings("x", out.buffered());
}

test "the wheel moves a full screen program with arrows" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    var screen: Screen = try .init(testing.allocator, small);
    defer screen.deinit(testing.allocator);
    var view: TerminalView = .{};
    emulator.feed("\x1b[?1049h");
    var buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const wheel: terminal.Event = .{ .mouse = .{ .position = .{}, .action = .scroll_down, .button = .none } };

    _ = try view.handle(screen.area(), wheel, &emulator, &out);
    try testing.expectEqualStrings("\x1b[B\x1b[B\x1b[B", out.buffered());
}

test "Shift with Page Up goes to a program on the alternate screen" {
    var emulator: Emulator = try .init(testing.allocator, small, .{});
    defer emulator.deinit();
    var screen: Screen = try .init(testing.allocator, small);
    defer screen.deinit(testing.allocator);
    var view: TerminalView = .{};
    emulator.feed("\x1b[?1049h");
    var buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    const up: terminal.Event = .{ .key = .with(.page_up, .{ .shift = true }) };
    try testing.expectEqual(.used, try view.handle(screen.area(), up, &emulator, &out));
    try testing.expectEqualStrings("\x1b[5;2~", out.buffered());
}

test "the numbers of a code after the last one are lost" {
    var parser: @import("../Terminal/widgets/embed/parser.zig") = .{};
    for ("\x1b[") |byte| try testing.expectEqual(null, parser.next(byte));
    for (0..23) |_| {
        for ("1;") |byte| try testing.expectEqual(null, parser.next(byte));
    }
    for ("7;8;9") |byte| try testing.expectEqual(null, parser.next(byte));
    const params = parser.next('m').?.csi.params;

    try testing.expectEqual(24, params.len);
    try testing.expectEqual(7, params.values[23]);
}

/// Checks that no cell holds a control character or half of a wide character.
fn expectSound(emulator: *const Emulator) !void {
    const size = emulator.size();
    for (0..size.rows) |row| {
        const cells = emulator.line(0, row);
        for (cells, 0..) |*cell, column| {
            for (cell.bytes()) |byte| try testing.expect(byte >= 0x20 and byte != 0x7f);
            if (cell.shape.width == 2) try testing.expectEqual(0, cells[column + 1].shape.width);
            if (cell.shape.width == 0) try testing.expectEqual(2, cells[column - 1].shape.width);
        }
    }
    try testing.expect(emulator.row < size.rows and emulator.column < size.columns);
}

/// Parts of codes, which random bytes alone would seldom make.
const pieces = [_][]const u8{
    "\x1b",      "\x1b[",     "\x1b]",    "\x1bP", "?",        ";",       ":",
    "0",         "1",         "2",        "5",     "9",        "65535",   "999999",
    "h",         "l",         "r",        "m",     "H",        "J",       "K",
    "L",         "M",         "P",        "@",     "S",        "T",       "X",
    "b",         "s",         "u",        "c",     "n",        "A",       "B",
    "C",         "D",         "I",        "Z",     "g",        "7",       "8",
    "1049",      "!p",        "(0",       "\x07",  "\x08",     "\x09",    "\r",
    "\n",        "\x0e",      "a",        " ",     "\u{4e16}", "\u{301}", "\u{200d}",
    "\u{1F468}", "\u{1F1E6}", "\u{fe0f}", "\xff",  "\xc3",     "\x80",    "\x18",
};

fn feedRandom(emulator: *Emulator, random: std.Random) !void {
    for (0..400) |_| {
        switch (random.uintLessThan(u8, 40)) {
            0 => try emulator.resize(.{ .rows = random.uintLessThan(u16, 9), .columns = random.uintLessThan(u16, 14) }),
            1...4 => emulator.feed(&.{random.int(u8)}),
            else => emulator.feed(pieces[random.uintLessThan(usize, pieces.len)]),
        }
        try expectSound(emulator);
    }
}

test "random codes and sizes break nothing" {
    for (0..600) |seed| {
        var prng: std.Random.DefaultPrng = .init(seed);
        var emulator: Emulator = try .init(testing.allocator, small, .{ .scrollback_max = 8 });
        defer emulator.deinit();
        try feedRandom(&emulator, prng.random());
    }
}

test "fuzz the emulator" {
    try testing.fuzz({}, fuzzFeed, .{});
}

fn fuzzFeed(_: void, smith: *testing.Smith) !void {
    var buffer: [1024]u8 = undefined;
    const input = buffer[0..smith.slice(&buffer)];
    var emulator: Emulator = try .init(testing.allocator, small, .{ .scrollback_max = 4 });
    defer emulator.deinit();
    emulator.feed(input);
    try expectSound(&emulator);
    try emulator.resize(.{ .rows = 2, .columns = 3 });
    emulator.feed(input);
    try expectSound(&emulator);
}
