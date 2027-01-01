const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const draw = terminal.draw;

fn expectEvent(bytes: []const u8, expected: terminal.Event) !void {
    var parser: terminal.Parser = .{};
    const parsed = parser.parse(bytes).?;

    try testing.expectEqualDeep(expected, parsed.event.?);
    try testing.expectEqual(bytes.len, parsed.len);
}

test "reports of focus, colour scheme and size" {
    try expectEvent("\x1b[I", .{ .focus = true });
    try expectEvent("\x1b[O", .{ .focus = false });
    try expectEvent("\x1b[?997;1n", .{ .colour_scheme = .dark });
    try expectEvent("\x1b[?997;2n", .{ .colour_scheme = .light });
    try expectEvent("\x1b[48;24;80;480;640t", .resize);
    try expectEvent("\x1b[?997;3n", .{ .unknown = "\x1b[?997;3n" });
}

test "a joined emoji is one character of 2 cells" {
    for ([_][]const u8{ "🇦🇺", "👍🏽", "👩‍💻", "❤️", "1️⃣", "👨‍👩‍👧‍👦" }) |text| {
        try testing.expectEqual(2, draw.textWidth(text));
    }
    try testing.expectEqual(4, draw.textWidth("🇦🇺🇳🇿"));
    try testing.expectEqual(2, draw.textWidth("ab\u{200D}"));
    try testing.expectEqual(1, draw.textWidth("❤"));
}

test "a screen keeps a joined emoji together, and cuts a long one" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 12 });
    defer screen.deinit(testing.allocator);
    screen.area().print("👩‍💻1️⃣👨‍👩‍👧‍👦|", .{});
    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);

    // The family has 25 bytes, and a cell holds 14.
    try testing.expectEqualStrings("👩‍💻1️⃣👨‍👩|\n", out.buffered());
}

test "a highlight colours both sides of a border, and keeps the corners" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 12 });
    defer screen.deinit(testing.allocator);
    var split: terminal.Splitter = .{ .size = 6 };
    const left, const right = split.areas(screen.area());
    try draw.writeBox(left, &.{}, .{ .width = 6, .height = 3, .line = .rounded });
    try draw.writeBox(right, &.{}, .{ .width = 6, .height = 3, .line = .rounded });

    const cyan: terminal.Style = .{ .foreground = .{ .basic = .cyan } };
    split.highlight(screen.area(), cyan);

    var buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings("╭────╮╭────╮\n│    ││    │\n╰────╯╰────╯\n", out.buffered());
    const plain = screen.cells[0].foreground;
    for (0..3) |row| {
        const line = screen.cells[row * 12 ..][0..12];
        try testing.expect(line[5].foreground != plain and line[6].foreground != plain);
        try testing.expect(line[0].foreground == plain and line[11].foreground == plain);
    }
}

test "a splitter moves its border with the mouse" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 10, .columns = 40 });
    defer screen.deinit(testing.allocator);
    var split: terminal.Splitter = .{ .percent = 25, .min = 5, .rest_min = 8 };
    var side, var main = split.areas(screen.area());
    try testing.expectEqual(10, side.columns);
    try testing.expectEqual(30, main.columns);

    const press: terminal.Mouse = .{ .position = .{ .row = 3, .column = 10 }, .action = .press, .button = .left };
    try testing.expectEqual(terminal.Pointer.col_resize, split.pointer(press.position).?);
    try testing.expect(split.handle(press));
    try testing.expect(split.handle(.{ .position = .{ .row = 3, .column = 39 }, .action = .drag, .button = .left }));
    side, main = split.areas(screen.area());
    try testing.expectEqual(32, side.columns);
    try testing.expect(split.handle(.{ .position = .{}, .action = .release, .button = .left }));
    try testing.expect(!split.handle(.{ .position = .{}, .action = .drag, .button = .left }));

    var rows: terminal.Splitter = .{ .direction = .rows, .size = 4 };
    const top, _ = rows.areas(screen.area());
    try testing.expectEqual(4, top.rows);
    try testing.expectEqual(terminal.Pointer.row_resize, rows.pointer(.{ .row = 4, .column = 0 }).?);
    try testing.expectEqual(null, rows.pointer(.{ .row = 6, .column = 0 }));
}
