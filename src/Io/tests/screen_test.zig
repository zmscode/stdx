const builtin = @import("builtin");
const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const Io = std.Io;
const Screen = terminal.Screen;

/// A terminal that writes to `buffer`.
const Fixed = struct {
    buffer: [4096]u8 = undefined,
    writer: Io.Writer = undefined,

    fn start(fixed: *Fixed, mode: Io.Terminal.Mode) Io.Terminal {
        fixed.writer = .fixed(&fixed.buffer);

        return .{ .writer = &fixed.writer, .mode = mode };
    }
};

const begin = "\x1b[?2026h\x1b[?25l\x1b[0m";
const end = "\x1b[0m\x1b[?2026l";

fn expectText(screen: *const Screen, expected: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try screen.writeText(&out);

    try testing.expectEqualStrings(expected, out.buffered());
}

fn expectRender(screen: *Screen, mode: Io.Terminal.Mode, expected: []const u8) !void {
    var fixed: Fixed = .{};

    try screen.render(fixed.start(mode));

    try testing.expectEqualStrings(expected, fixed.writer.buffered());
}

test "init refuses too many cells" {
    try testing.expectError(error.TooLarge, Screen.init(testing.allocator, .{ .rows = 1000, .columns = 1000 }));
}

test "print cuts text at the side, and control characters become spaces" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 6 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();

    area.print("a\nb\x1bcdefgh", .{});
    area.row(1).print("世界世界", .{});
    area.row(2).print("abcde世", .{});
    area.row(3).print("lost", .{});

    try expectText(&screen, "a b cd\n世界世\nabcde\n");
}

test "a write over half of a wide character removes the other half" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 6 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();

    area.row(0).print("世界", .{});
    area.sub(.{ .column = 1 }, .{ .rows = 1, .columns = 1 }).print("x", .{});
    area.row(1).print("世界", .{});
    area.sub(.{ .row = 1, .column = 2 }, .{ .rows = 1, .columns = 1 }).print("y", .{});

    try expectText(&screen, " x界\n世y\n");
}

test "a combining mark joins the character before it" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 4 });
    defer screen.deinit(testing.allocator);

    screen.area().print("e\u{301}!", .{});

    try expectText(&screen, "e\u{301}!\n");
}

test "regions stay inside their parent" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 5 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();

    area.fill(".", .{});
    const inside = area.inset(1);
    inside.clear();
    inside.print("abcdef", .{});
    area.sub(.{ .row = 9, .column = 9 }, .standard).fill("x", .{});

    try testing.expectEqual(2, inside.rows);
    try testing.expectEqual(3, inside.columns);
    try testing.expectEqual(0, area.inset(9).columns);
    try expectText(&screen, ".....\n.abc.\n.   .\n.....\n");
}

test "an old region cannot write outside a smaller screen" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 8 });
    defer screen.deinit(testing.allocator);
    const old = screen.area();

    try screen.resize(testing.allocator, .{ .rows = 2, .columns = 3 });
    old.fill("x", .{});
    old.row(3).print("y", .{});

    try expectText(&screen, "xxx\nxxx\n");
}

test "render writes all cells, then only the changes" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 3 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();

    area.print("ab", .{});
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;1Hab \x1b[2;1H   " ++ end);
    try expectRender(&screen, .escape_codes, "");
    area.print("aX", .{});
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;2HX" ++ end);
    screen.invalidate();
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;1HaX \x1b[2;1H   " ++ end);
}

test "render writes only the parts of a style that differ" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 4 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;1H    " ++ end);
    const red: terminal.Colour = .{ .basic = .red };

    area.print("a", .{ .foreground = red, .bold = true });
    area.sub(.{ .column = 1 }, .standard).print("b", .{ .foreground = red, .bold = true, .underline = true });
    area.sub(.{ .column = 2 }, .standard).print("c", .{ .background = .{ .indexed = 208 } });
    area.sub(.{ .column = 3 }, .standard).print("d", .{ .foreground = .{ .rgb = .{ .r = 1, .g = 20, .b = 255 } } });

    try expectRender(
        &screen,
        .escape_codes,
        begin ++ "\x1b[1;1H\x1b[1;31ma\x1b[4mb\x1b[0;48;5;208mc\x1b[38;2;1;20;255;49md" ++ end,
    );
}

test "render without colour keeps bold" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 1 });
    defer screen.deinit(testing.allocator);

    screen.area().print("a", .{ .foreground = .{ .basic = .red }, .bold = true });

    try expectRender(&screen, .no_color, begin ++ "\x1b[1;1H\x1b[1ma" ++ end);
}

test "render moves the cursor after a wide character, and over its second cell" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 4 });
    defer screen.deinit(testing.allocator);

    screen.area().print("世ab", .{});
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;1H世\x1b[1;3Hab" ++ end);
    screen.clear();
    screen.area().print("x ab", .{});
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;1Hx " ++ end);
}

test "render shows the cursor where the frame puts it" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 2 });
    defer screen.deinit(testing.allocator);
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;1H  " ++ end);

    screen.cursor = .{ .column = 1 };
    try expectRender(&screen, .escape_codes, begin ++ "\x1b[0m\x1b[1;2H\x1b[?25h\x1b[?2026l");
    screen.clear();
    try expectRender(&screen, .escape_codes, begin ++ end);
}

test "render writes all cells after a failure" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 2 });
    defer screen.deinit(testing.allocator);
    var buffer: [8]u8 = undefined;
    var small: Io.Writer = .fixed(&buffer);

    try testing.expectError(error.WriteFailed, screen.render(.{ .writer = &small, .mode = .escape_codes }));

    try expectRender(&screen, .escape_codes, begin ++ "\x1b[1;1H  " ++ end);
}

const draw = terminal.draw;

test "each draw function gives a region the characters that a terminal gets" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 6, .columns = 16 });
    defer screen.deinit(testing.allocator);
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    const area = screen.area();
    const gradient: draw.Gradient = .{ .stops = &.{.{ .r = 9, .g = 9, .b = 9 }} };

    try draw.writeRule(out, 12, .{ .title = "世e\u{301}" });
    try draw.writeRule(area, 12, .{ .title = "世e\u{301}" });
    try draw.writeBox(out, &.{ "ab", "c" }, .{ .title = "t", .height = 5 });
    try draw.writeBox(area.row(1).sub(.{}, .standard), &.{}, .{});
    try draw.writeBox(area.sub(.{ .row = 1 }, .standard), &.{ "ab", "c" }, .{ .title = "t", .height = 5 });
    try draw.writeProgressBar(out, 0.5, .{ .width = 11, .percent = true });
    try draw.writeProgressBar(area, 0.5, .{ .width = 11, .percent = true });

    var lines: [1024]u8 = undefined;
    var text: Io.Writer = .fixed(&lines);
    try screen.writeText(&text);
    var expected = std.mem.splitScalar(u8, fixed.writer.buffered(), '\n');
    var actual = std.mem.splitScalar(u8, text.buffered(), '\n');
    // The bar is on the first line of the screen, over the rule.
    try testing.expectEqualStrings("─ 世e\u{301} ──────", expected.next().?);
    try testing.expectEqualStrings("█████▌       50%", actual.next().?);
    for (0..5) |_| try testing.expectEqualStrings(expected.next().?, actual.next().?);
    try testing.expectEqualStrings("█████▌       50%", expected.next().?);

    screen.clear();
    try draw.writeRepeated(area, "=", 20, .{});
    try draw.writeSparkline(area.row(1), &.{ 0, 7 }, .{});
    try draw.writeGradient(area.row(2), "e\u{301}x", gradient, .{});
    try draw.writeRule(area.row(3), 12, .{ .title = "世e\u{301}" });
    try expectText(&screen, "================\n▁█\ne\u{301}x\n─ 世e\u{301} ──────\n\n\n");
}

test "a progress bar with no width fills its region" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 12 });
    defer screen.deinit(testing.allocator);

    try draw.writeProgressBar(screen.area(), 1, .{ .fill = .ascii });
    try draw.writeProgressBar(screen.area().row(1), 1, .{ .fill = .ascii, .percent = true });

    try expectText(&screen, "############\n####### 100%\n");
}

test "Box writes each part into one line of a region" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 7 });
    defer screen.deinit(testing.allocator);
    const box: draw.Box = .{ .width = 7, .line = .light };

    try box.top(screen.area().row(0), "");
    try box.row(screen.area().row(1), "a");
    try box.bottom(screen.area().row(2));

    try expectText(&screen, "┌─────┐\n│ a   │\n└─────┘\n");
}

test "writeBox at a cell of a region counts from its corner" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 8 });
    defer screen.deinit(testing.allocator);

    try draw.writeBox(screen.area().inset(1), &.{}, .{ .at = .{ .column = 1 }, .line = .ascii });

    try expectText(&screen, "\n  +--+\n  +--+\n\n");
}

test "split gives fixed parts their size and shares the rest" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 10, .columns = 11 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();

    const header, const body, const footer = area.splitRows(.{ .{ .fixed = 1 }, .fill, .{ .fixed = 2 } });
    const a, const b, const c = area.splitColumns(.{ .{ .percent = 50 }, .fill, .{ .min = 2 } });
    const wide, const none = area.splitColumns(.{ .{ .fixed = 40 }, terminal.Length.fill });

    try testing.expectEqualSlices(u16, &.{ 1, 7, 2 }, &.{ header.rows, body.rows, footer.rows });
    try testing.expectEqual(8, footer.position.row);
    try testing.expectEqualSlices(u16, &.{ 5, 2, 4 }, &.{ a.columns, b.columns, c.columns });
    try testing.expectEqual(7, c.position.column);
    try testing.expectEqualSlices(u16, &.{ 11, 0 }, &.{ wide.columns, none.columns });
}

test "the parts of a split never give more than the region" {
    var screen: Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 40 });
    defer screen.deinit(testing.allocator);

    for (0..41) |columns| {
        const area = screen.area().sub(.{}, .{ .rows = 1, .columns = @intCast(columns) });
        const parts = area.splitColumns(.{ .{ .fixed = 7 }, .{ .percent = 200 }, .{ .min = 9 }, .fill });
        var total: usize = 0;
        for (parts) |part| total += part.columns;
        try testing.expectEqual(columns, total);
    }
}

test "a session refuses a file that is not a terminal" {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    const file = try directory.dir.createFile(testing.io, "plain", .{});
    defer file.close(testing.io);

    try testing.expectError(error.NotATerminal, terminal.Session.start(
        testing.io,
        testing.allocator,
        .{ .input = file, .output = file },
    ));
}

test "nextTimeout gives up, and then reads what comes" {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return error.SkipZigTest;
    const handles = try Io.Threaded.pipe2(.{});
    const read_end: Io.File = .{ .handle = handles[0], .flags = .{ .nonblocking = false } };
    const write_end: Io.File = .{ .handle = handles[1], .flags = .{ .nonblocking = false } };
    defer read_end.close(testing.io);
    var buffer: [64]u8 = undefined;
    var input: terminal.Input = .init(read_end, &buffer);

    try testing.expectError(error.Timeout, input.nextTimeout(testing.io, .fromMilliseconds(10)));
    // A key that waits comes before the news of another task.
    var flag: std.atomic.Value(bool) = .init(true);
    input.wake_flag = &flag;
    try write_end.writeStreamingAll(testing.io, "y");
    const key = try input.nextTimeout(testing.io, .fromSeconds(5));
    try testing.expect(key.?.key.is(.char('y')));
    try testing.expect((try input.nextTimeout(testing.io, .fromSeconds(5))).? == .wake);
    try testing.expectError(error.Timeout, input.nextTimeout(testing.io, .fromMilliseconds(30)));
    input.wake_flag = null;

    try write_end.writeStreamingAll(testing.io, "x");
    // No wait is necessary for bytes that are there.
    const event = try input.nextTimeout(testing.io, .fromNanoseconds(0));
    write_end.close(testing.io);

    try testing.expect(event.?.key.is(.char('x')));
    try testing.expectEqual(null, try input.nextTimeout(testing.io, .fromSeconds(5)));
}

test "render sends the pointer shape only when it changes" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 4 });
    defer screen.deinit(testing.allocator);
    var buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    const target: std.Io.Terminal = .{ .writer = &out, .mode = .escape_codes };
    try screen.render(target);
    try testing.expectEqual(null, std.mem.find(u8, out.buffered(), "]22;"));

    out = .fixed(&buffer);
    screen.clear();
    screen.pointer = .col_resize;
    try screen.render(target);
    try testing.expect(std.mem.find(u8, out.buffered(), "\x1b]22;col-resize\x1b\\") != null);

    out = .fixed(&buffer);
    try screen.render(target);
    try testing.expectEqual(0, out.buffered().len);

    screen.clear();
    try screen.render(target);
    try testing.expect(std.mem.find(u8, out.buffered(), "]22;default") != null);
}

test "fuzz print with any bytes" {
    try testing.fuzz({}, fuzzPrint, .{});
}

fn fuzzPrint(_: void, smith: *testing.Smith) !void {
    var bytes: [64]u8 = undefined;
    const text = bytes[0..smith.slice(&bytes)];
    var screen: Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 7 });
    defer screen.deinit(testing.allocator);

    screen.area().print(text, .{});
    screen.area().sub(.{ .column = 3 }, .standard).print(text, .{});

    // Each wide character keeps its second cell.
    var previous_width: u4 = 1;
    for (screen.cells[0..7]) |cell| {
        try testing.expectEqual(previous_width == 2, cell.shape.width == 0);
        previous_width = cell.shape.width;
    }
}
