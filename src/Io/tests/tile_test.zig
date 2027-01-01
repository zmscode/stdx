const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const draw = terminal.draw;
const DataTable = terminal.DataTable;

const testing = std.testing;

/// Compares the screen with lines of text.
fn expectScreen(screen: *const terminal.Screen, expected: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
}

test "a banner draws letters, digits and spaces, and skips other characters" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 16 });
    defer screen.deinit(testing.allocator);

    try testing.expectEqual(7, draw.bannerWidth("h1"));
    try testing.expectEqual(3, draw.bannerWidth("h\x01"));
    try testing.expectEqual(0, draw.bannerWidth(""));
    draw.writeBanner(screen.area(), "h1 a", .{ .gradient = .{ .stops = &.{ .white, .black } } });
    try expectScreen(&screen,
        \\█ █ ▄█     █▀█
        \\█▀█  █     █▀█
        \\▀ ▀ ▀▀▀    ▀ ▀
        \\
    );

    screen.clear();
    draw.writeBanner(screen.area().sub(.{}, .{ .rows = 3, .columns = 2 }), "i", .{ .ascii = true });
    try expectScreen(&screen,
        \\##
        \\ #
        \\##
        \\
    );
}

test "a meter fills by its value, and a small value still shows" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 10 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();

    draw.writeMeter(area.row(0), 0.5, .{ .ascii = true });
    draw.writeMeter(area.row(1), 0.001, .{ .ascii = true, .tone = .position });
    draw.writeMeter(area.row(2), std.math.nan(f64), .{ .ascii = true });
    draw.writeStackedMeter(area.row(3), &.{ .{ .fraction = 0.3 }, .{ .fraction = 0.9 } }, .{ .ascii = true });
    try expectScreen(&screen,
        \\#####.....
        \\#.........
        \\..........
        \\##########
        \\
    );
}

test "a treemap gives each item a part of the area by its value" {
    const items: []const draw.TreemapItem = &.{
        .{ .label = "a", .value = 3, .colour = .white },
        .{ .label = "b", .value = 1, .colour = .black },
        .{ .label = "none", .value = 0, .colour = .black },
    };
    var tiles: [3]draw.TreemapTile = undefined;
    draw.layoutTreemap(items, .{ .rows = 4, .columns = 20 }, &tiles);

    var cells: usize = 0;
    for (tiles) |tile| cells += @as(usize, tile.size.rows) * tile.size.columns;
    try testing.expectEqual(80, cells);
    try testing.expect(@as(usize, tiles[0].size.rows) * tiles[0].size.columns > 40);
    try testing.expectEqual(0, tiles[2].size.rows);
    try testing.expectEqual(0, draw.treemapAt(items, .{ .rows = 4, .columns = 20 }, .{}));
    try testing.expectEqual(null, draw.treemapAt(items, .{ .rows = 4, .columns = 20 }, .{ .row = 9 }));
}

test "a treemap shows labels, details and the items inside" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 5, .columns = 24 });
    defer screen.deinit(testing.allocator);

    draw.writeTreemap(screen.area(), &.{
        .{ .label = "src", .value = 1, .colour = .white, .children = &.{
            .{ .label = "io", .value = 1, .detail = "9k", .colour = .black },
        } },
    }, .{ .selected = 0 });
    try expectScreen(&screen,
        \\▏src
        \\▏▏io
        \\▏▏9k
        \\▏▏
        \\▏
        \\
    );
}

const columns: []const DataTable.Column = &.{
    .{ .title = "name" },
    .{ .title = "cpu", .width = .{ .fixed = 5 }, .alignment = .right },
    .{ .title = "note", .width = .{ .fixed = 4 }, .hide_below = 30 },
};

const rows: []const DataTable.Row = &.{
    .{ .id = 1, .cells = &.{ .{ .text = "web" }, .{ .text = "9", .key = 9 }, .{ .text = "x" } } },
    .{ .id = 2, .cells = &.{ .{ .text = "api" }, .{ .text = "40", .key = 40 }, .{ .text = "y" } } },
    .{ .id = 3, .cells = &.{ .{ .text = "db" }, .{ .text = "5", .key = 5 }, .{ .text = "z" } } },
};

test "a table sorts by keys, filters by text, and keeps the selected row" {
    var table: DataTable = .{};
    var buffer: [8]usize = undefined;

    try testing.expectEqualSlices(usize, &.{ 1, 2, 0 }, table.arrange(rows, "", &buffer));
    table.sortBy(1);
    var shown = table.arrange(rows, "", &buffer);
    try testing.expectEqualSlices(usize, &.{ 2, 0, 1 }, shown);

    try testing.expect(table.handle(.down, columns.len, rows, shown));
    try testing.expectEqual(0, table.selectedRow(shown));
    try testing.expect(table.handle(.char('r'), columns.len, rows, shown));
    shown = table.arrange(rows, "", &buffer);
    try testing.expectEqual(0, table.selectedRow(shown));
    try testing.expect(table.handle(.left, columns.len, rows, shown));
    try testing.expectEqual(0, table.sort_column);
    try testing.expect(!table.handle(.char('q'), columns.len, rows, shown));

    try testing.expectEqualSlices(usize, &.{1}, table.arrange(rows, "AP", &buffer));
    try testing.expectEqual(null, table.selectedRow(table.arrange(rows, "none", &buffer)));
}

test "a table draws a header, a rule and lines between the columns" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 5, .columns = 18 });
    defer screen.deinit(testing.allocator);
    var table: DataTable = .{};
    var buffer: [8]usize = undefined;
    const shown = table.arrange(rows, "", &buffer);

    table.draw(screen.area(), columns, rows, shown, .{ .ascii = true });
    try expectScreen(&screen,
        \\ name ^   |   cpu
        \\----------+-------
        \\ api      |    40
        \\ db       |     5
        \\ web      |     9
        \\
    );

    const press: terminal.Mouse = .{ .position = .{ .row = 0, .column = 14 }, .action = .press, .button = .left };
    try testing.expect(table.click(press, columns.len, rows, shown));
    try testing.expectEqual(1, table.sort_column);
    var row_press = press;
    row_press.position.row = 3;
    try testing.expect(table.click(row_press, columns.len, rows, shown));
    try testing.expectEqual(3, table.selected_id);
    row_press.action = .scroll_up;
    try testing.expect(table.click(row_press, columns.len, rows, shown));
    try testing.expectEqual(2, table.selected_id);
}

test "a log view can leave out the time" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 20 });
    defer screen.deinit(testing.allocator);
    var lines: [2]terminal.LogView.Line = undefined;
    var log: terminal.LogView = .{ .lines = &lines };
    log.push(.info, "12:00:00", "ready");

    log.draw(screen.area(), .{ .times = false, .status = false, .scrollbar = false });
    try expectScreen(&screen,
        \\INF ready
        \\
    );
}
