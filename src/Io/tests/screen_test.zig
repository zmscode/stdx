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
