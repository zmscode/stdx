const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const draw = terminal.draw;

const testing = std.testing;

/// Compares the screen with lines of text.
fn expectScreen(screen: *const terminal.Screen, expected: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
}

test "a ring has an arc that turns" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 4 });
    defer screen.deinit(testing.allocator);
    const ring: draw.Ring = .{ .arc_percent = 50 };
    try testing.expectEqual(terminal.Size{ .rows = 2, .columns = 4 }, draw.Ring.squareSize(2));

    ring.draw(screen.area(), 0);
    try expectScreen(&screen,
        \\⡆
        \\⢇⣀⣀⡀
        \\
    );
    screen.clear();
    ring.draw(screen.area(), 10);
    try expectScreen(&screen,
        \\⡎⠉⠉⢱
        \\
        \\
    );

    screen.clear();
    (draw.Ring{ .ascii = true, .track = true, .direction = .anticlockwise }).draw(screen.area(), 0);
    try expectScreen(&screen,
        \\####
        \\....
        \\
    );
    screen.clear();
    (draw.Ring{ .shape = .circle, .arc_percent = 100 }).draw(screen.area(), std.math.maxInt(u64));
    try expectScreen(&screen,
        \\⡔⠉⠉⢢
        \\⠣⣀⣀⠜
        \\
    );
}

test "a linear spinner moves a window" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 6 });
    defer screen.deinit(testing.allocator);

    (draw.LinearSpinner{ .window = 2 }).draw(screen.area().row(0), 5);
    (draw.LinearSpinner{ .window = 1, .motion = .bounce, .glyphs = .ascii, .reverse = true }).draw(screen.area().row(1), 7);
    (draw.LinearSpinner{ .axis = .vertical, .window = 1 }).draw(screen.area().sub(.{ .row = 2, .column = 5 }, .{ .rows = 1, .columns = 1 }), 0);

    try expectScreen(&screen,
        \\●····●
        \\..#...
        \\     ●
        \\
    );
}

test "a bounce bar leaves a trail" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 8 });
    defer screen.deinit(testing.allocator);

    (draw.BounceBar{}).draw(screen.area().row(0), 4);
    const fade: draw.BounceBar.Fade = .{ .from = .{ .r = 255, .g = 255, .b = 255 }, .to = .{ .r = 0, .g = 0, .b = 0 } };
    (draw.BounceBar{ .ascii = true, .fade = fade }).draw(screen.area().row(1), 8);

    try expectScreen(&screen,
        \\ ░▒▓██
        \\    ##=-
        \\
    );
}

test "a wave and each preset" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 6 });
    defer screen.deinit(testing.allocator);
    try draw.writeWave(screen.area(), draw.spinners.grow, std.math.maxInt(u64), 6, .{});
    try testing.expect(screen.cells[0].bytes().len > 0);

    const all = [_]draw.Spinner{
        draw.spinners.orbit,     draw.spinners.snake, draw.spinners.grow, draw.spinners.halves,
        draw.spinners.quadrants, draw.spinners.pulse, draw.spinners.star, draw.spinners.arrows,
        draw.spinners.triangles, draw.spinners.pipes,
    };
    for (all) |spinner| {
        for (spinner.frames) |frame| try testing.expectEqual(1, draw.textWidth(frame));
    }
}

test "spinners draw in each small size" {
    for (0..4) |rows| {
        for (0..4) |columns| {
            var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = @intCast(rows), .columns = @intCast(columns) });
            defer screen.deinit(testing.allocator);
            (draw.Ring{ .track = true }).draw(screen.area(), 3);
            (draw.Ring{ .shape = .circle, .arc_percent = 0 }).draw(screen.area(), 3);
            (draw.LinearSpinner{ .window = 0, .motion = .bounce }).draw(screen.area(), 3);
            (draw.BounceBar{ .head = 0 }).draw(screen.area(), 3);
        }
    }
}
