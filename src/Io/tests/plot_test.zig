//! The line chart, the column chart and the dot canvas.

const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const draw = terminal.draw;

const testing = std.testing;

fn expectText(screen: *terminal.Screen, expected: []const u8) !void {
    var buffer: [16384]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
}

test "Dots draws lines in Braille and in ASCII" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 4 });
    defer screen.deinit(testing.allocator);
    var cells: [8]draw.Dots.Cell = undefined;

    var dots: draw.Dots = .init(&cells, 4, 2, .braille);
    try testing.expectEqual(8, dots.width());
    try testing.expectEqual(8, dots.height());
    dots.line(.{ .x = 0, .y = 7 }, .{ .x = 7, .y = 0 }, 0);
    dots.patternLine(.{ .x = 0, .y = 0 }, .{ .x = 7, .y = 0 }, 1, .dotted);
    dots.set(.{ .x = 8, .y = 0 }, 0);
    dots.set(.{ .x = 0, .y = 8 }, 0);
    dots.draw(screen.area(), .{});
    try expectText(&screen,
        \\⠁⠁⡡⠋
        \\⡠⠊
        \\
    );

    screen.clear();
    dots = .init(&cells, 4, 2, .ascii);
    dots.line(.{ .x = 0, .y = 1 }, .{ .x = 3, .y = 0 }, 1);
    dots.draw(screen.area(), .{});
    try expectText(&screen,
        \\  ++
        \\++
        \\
    );

    // A buffer that is too small gives fewer rows.
    try testing.expectEqual(1, draw.Dots.init(cells[0..6], 4, 2, .braille).rows);
    try testing.expectEqual(0, draw.Dots.init(&cells, 0, 2, .braille).rows);
    try testing.expectEqual(1, draw.Marks.ascii.across());
    try testing.expectEqual(4, draw.Marks.braille.down());
}

const times = [_]f64{ 12, 12, 13, 12, 12, 16, 12, 13, 14, 14, 13, 12 };

test "writeLineChart draws the axes, the labels and the legend" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 8, .columns = 30 });
    defer screen.deinit(testing.allocator);
    const series = [_]draw.Series{ .{ .name = "build", .values = &times }, .{ .name = "test", .values = &.{ 11, 11, 11 } } };

    draw.writeLineChart(screen.area(), &series, .{ .unit = " ms", .x_labels = &.{ "old", "now" } });
    try expectText(&screen,
        \\       ── build   ┈┈ test
        \\20 ms ┤
        \\      │
        \\15 ms ┤         ⡰⠱⡀    ⢀⣀⣀⡀
        \\      │⣀⣀⣀⠤⠒⠤⣀⣀⡰⠁ ⠈⢆⡠⠔⠊⠁  ⠈⠑⠢⢄
        \\10 ms ┤⠂⠂⠂⠂⠂
        \\      └───────────────────────
        \\       old                 now
        \\
    );

    screen.clear();
    draw.writeLineChart(screen.area(), &series, .{ .marks = .ascii, .min = 10, .max = 16, .cursor = 2 });
    try expectText(&screen,
        \\    ** build   ++ test
        \\   |  |        *
        \\15 +  |       * *
        \\   |  |       *  *    ****
        \\   |**********    ****    ****
        \\   |++++++
        \\10 +  |
        \\   +--------------------------
        \\
    );
}

test "writeLineChart keeps a spike and breaks at a gap" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 10 });
    defer screen.deinit(testing.allocator);
    var values: [1000]f64 = @splat(0);
    values[501] = 8;
    for (values[800..900]) |*value| value.* = std.math.nan(f64);

    draw.writeLineChart(screen.area(), &.{.{ .values = &values }}, .{ .axes = false });
    try expectText(&screen,
        \\     ⡀
        \\     ⡇
        \\     ⡇
        \\⣀⣀⣀⣀⣀⣇⣀⣀⢀⣀
        \\
    );
}

test "writeLineChart places a scatter by its x values" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 9 });
    defer screen.deinit(testing.allocator);
    const series = [_]draw.Series{.{ .values = &.{ 0, 1, 2 }, .x = &.{ 0, 9, 10 } }};

    draw.writeLineChart(screen.area(), &series, .{ .kind = .scatter, .marks = .ascii, .axes = false, .x_min = 0, .x_max = 10 });
    try expectText(&screen,
        \\        *
        \\       *
        \\*
        \\
    );
}

test "ChartPlot.sample gives the values of a column" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 6, .columns = 10 });
    defer screen.deinit(testing.allocator);
    const options: draw.LineChartOptions = .{ .axes = false };
    const many = [_]draw.Series{.{ .values = &times }};
    const drawn = draw.lineChartPlot(screen.area(), &many, options);

    const first = drawn.sample(many[0], 0).?;
    try testing.expectEqual(0, first.index);
    try testing.expect(first.count > 0);
    try testing.expectEqual(12, first.low);
    try testing.expectEqual(null, drawn.sample(many[0], 10));

    // Two values in 10 columns: a column between them gives the nearest one.
    const few = [_]draw.Series{.{ .values = &.{ 1, 5 } }};
    const sparse = draw.lineChartPlot(screen.area(), &few, options);
    const near = sparse.sample(few[0], 7).?;
    try testing.expectEqual(1, near.index);
    try testing.expectEqual(0, near.count);
    try testing.expectEqual(5, near.high);
    try testing.expectEqual(null, sparse.sample(.{ .values = &.{} }, 3));
}

test "writeColumnChart draws eighths from zero with values and labels" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 8, .columns = 24 });
    defer screen.deinit(testing.allocator);

    draw.writeColumnChart(screen.area(), &.{.{ .values = &.{ 3, 10, 0.1, -2, 7.5 } }}, .{
        .labels = &.{ "a", "b", "c", "d", "e" },
        .highlight = 1,
    });
    try expectText(&screen,
        \\         10
        \\10 ┤     ███         7.5
        \\   │     ███         ▆▆▆
        \\ 5 ┤  3  ███         ███
        \\   │ ▄▄▄ ███ 0.1     ███
        \\   │ ███ ███ ▁▁▁ -2  ███
        \\ 0 └────────────────────
        \\      a   b   c   d   e
        \\
    );
}

test "writeColumnChart groups series and keeps the largest of many values" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 6, .columns = 20 });
    defer screen.deinit(testing.allocator);
    const series = [_]draw.Series{ .{ .name = "old", .values = &.{ 2, 4 } }, .{ .name = "new", .values = &.{ 4, 1 } } };

    draw.writeColumnChart(screen.area(), &series, .{ .marks = .ascii, .show_values = false });
    try expectText(&screen,
        \\   # old   = new
        \\4 +    === ###
        \\  |    === ###
        \\2 + ###=== ###
        \\  | ###=== ###===
        \\0 +-----------------
        \\
    );

    screen.clear();
    var values: [500]f64 = @splat(1);
    values[250] = 4;
    draw.writeColumnChart(screen.area(), &.{.{ .values = &values }}, .{ .show_values = false });
    try expectText(&screen,
        \\4 ┤        █
        \\  │        █
        \\2 ┤        █
        \\  │▂▂▂▂▂▂▂▂█▂▂▂▂▂▂▂▂
        \\  │█████████████████
        \\0 └─────────────────
        \\
    );
}

test "the charts accept small areas and hard values" {
    const most = std.math.floatMax(f64);
    const hard = [_]f64{ most, -most, std.math.nan(f64), std.math.inf(f64), 0, 1e-320 };
    const series = [_]draw.Series{
        .{ .name = "宽\x1b[2J", .values = &hard },
        .{ .values = &.{} },
        .{ .values = &.{5} },
        .{ .values = &.{ 2, 2 }, .x = &.{most} },
        .{ .values = &hard, .x = &hard },
        .{ .values = &hard },
        .{ .values = &hard },
    };
    const text = "宽\x1b\n";
    for ([_]u16{ 0, 1, 2, 3, 7, 40 }) |columns| {
        for ([_]u16{ 0, 1, 2, 3, 9 }) |rows| {
            var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = rows, .columns = columns });
            defer screen.deinit(testing.allocator);
            for ([_][]const draw.Series{ &.{}, series[1..2], series[2..3], &series }) |set| {
                draw.writeLineChart(screen.area(), set, .{ .unit = text, .x_labels = &.{ text, text, text }, .cursor = 1 });
                draw.writeColumnChart(screen.area(), set, .{ .unit = text, .labels = &.{ text, text }, .gap = 65535 });
                draw.writeColumnChart(screen.area(), set, .{ .max = most, .bar_width = 65535 });
            }
        }
    }
}

test "a very large plot has fewer rows" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 400, .columns = 400 });
    defer screen.deinit(testing.allocator);

    const drawn = draw.lineChartPlot(screen.area(), &.{.{ .values = &times }}, .{});
    draw.writeLineChart(screen.area(), &.{.{ .values = &times }}, .{});

    try testing.expect(@as(usize, drawn.region.rows) * drawn.region.columns <= 32 * 1024);
}
