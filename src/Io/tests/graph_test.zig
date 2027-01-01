const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const graph = terminal.graph;

const testing = std.testing;
const gpa = testing.allocator;

/// Lays out a graph, writes it with no colour and compares the text.
fn expectGraph(calls: graph.Graph, options: graph.WriteOptions, expected: []const u8) !void {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try graph.write(gpa, .{ .writer = &out.writer, .mode = .no_color }, calls, options);
    try testing.expectEqualStrings(expected, out.written());
}

test "sample" {
    try expectGraph(sample, .{},
        \\                   ╔═══════╗
        \\                   ║ main  ║
        \\                   ╚═══╤═══╝
        \\                       │
        \\       ╭───────────────┼──────╮
        \\       ├╌retry╌╌╌╌╌╌╌╌╌┼╌╌╌╌╌╌┼╌╌╌╌╮
        \\       ▼               ▼      │    ╎
        \\╭─────────────╮   ╭─────────╮ │    ╎
        \\│ parse args  │   │  load   │ │    ╎
        \\│             │   │ config  │ │    ╎
        \\╰──────┬──────╯   ╰────┬────╯ │    ╎
        \\       │               │      │    ╎
        \\       ╰─────────────┬─╯      │    ╎
        \\                     ▼        │    ╎
        \\                ╱─────────╲   │    ╎
        \\                │ valid?  │   │    ╎
        \\                ╲────┬────╱   │    ╎
        \\                     │        │    ╎
        \\               ╭─────┴──────╮ │    ╎
        \\               │ yes        ├─no   ╎
        \\               ▼            ▼      ╎
        \\            ┌─────┐    ╭─────────╮ ╎
        \\            │ run │    │ report  │ ╎
        \\            └──┬──┘    ╰─────────╯ ╎
        \\               ╰╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╯
        \\
    );
}

const chain: graph.Graph = .{
    .nodes = &.{ .{ .label = "a" }, .{ .label = "b" } },
    .edges = &.{.{ .from = 0, .to = 1 }},
};

fn press(code: terminal.Key) terminal.Event {
    return .{ .key = code };
}

fn mouse(action: terminal.Mouse.Action, row: u16, column: u16) terminal.Event {
    return .{ .mouse = .{ .position = .{ .row = row, .column = column }, .action = action, .button = .left } };
}

test "a view selects with keys, drags with the mouse and stays in its limits" {
    var screen: terminal.Screen = try .init(gpa, .{ .rows = 10, .columns = 20 });
    defer screen.deinit(gpa);
    var places: [2]graph.Place = undefined;
    try graph.layout(chain, &places, .{});
    var view: graph.View = .{};

    view.draw(screen.area(), chain, &places, .{});
    try testing.expect(view.is_placed);
    try testing.expectEqual(.ignored, view.handle(press(.enter), chain, &places));
    try testing.expectEqual(.changed, view.handle(press(.tab), chain, &places));
    try testing.expectEqual(0, view.selected.?);
    try testing.expectEqual(.changed, view.handle(press(.down), chain, &places));
    try testing.expectEqual(1, view.selected.?);
    try testing.expectEqual(.activated, view.handle(press(.enter), chain, &places));
    try testing.expectEqual(.changed, view.handle(press(.char('c')), chain, &places));
    try testing.expectEqual(.changed, view.handle(press(.char('f')), chain, &places));

    // A drag that starts on a node moves only that node.
    const first = places[0];
    const column: u16 = @intCast(first.column - view.offset.column);
    const row: u16 = @intCast(first.row - view.offset.row);
    try testing.expectEqual(.changed, view.handle(mouse(.press, row, column), chain, &places));
    try testing.expectEqual(.changed, view.handle(mouse(.drag, row, column + 3), chain, &places));
    try testing.expectEqual(.changed, view.handle(mouse(.release, row, column + 3), chain, &places));
    try testing.expectEqual(first.column + 3, places[0].column);
    try testing.expectEqual(.ignored, view.handle(mouse(.release, row, column), chain, &places));

    view.reveal(.{ .column = 100, .row = 100, .width = 5, .height = 3 });
    try testing.expectEqual(85, view.offset.column);
    try testing.expectEqual(93, view.offset.row);
    view.centre(.{ .column = std.math.maxInt(i32), .width = 5, .height = 3 });
    view.draw(screen.area(), chain, &places, .{ .selected = 7, .glyphs = .ascii });
    view.draw(screen.area().sub(.{}, .{ .rows = 0, .columns = 0 }), chain, &places, .{});
    try testing.expectEqual(.ignored, view.handle(press(.tab), .{ .nodes = &.{} }, &.{}));
}

test "measure sizes nodes that the program places" {
    var places: [2]graph.Place = .{ .{}, .{ .column = 20, .row = 6 } };
    graph.measure(chain, &places);
    try testing.expectEqual(3, places[0].height);
    try testing.expectEqual(20, places[1].column);
    try testing.expect(places[0].contains(0, 0));
}

const sample: graph.Graph = .{
    .nodes = &.{
        .{ .label = "main", .shape = .double },
        .{ .label = "parse args" },
        .{ .label = "load\nconfig" },
        .{ .label = "valid?", .shape = .diamond },
        .{ .label = "run", .shape = .box },
        .{ .label = "report" },
    },
    .edges = &.{
        .{ .from = 0, .to = 1 },
        .{ .from = 0, .to = 2 },
        .{ .from = 1, .to = 3 },
        .{ .from = 2, .to = 3 },
        .{ .from = 3, .to = 4, .label = "yes" },
        .{ .from = 3, .to = 5, .label = "no" },
        .{ .from = 4, .to = 1, .label = "retry", .line = .dashed },
        .{ .from = 0, .to = 5 },
    },
};

test "sample left to right" {
    try expectGraph(sample, .{ .layout = .{ .direction = .left_right } },
        \\                    ╭─────────────╮
        \\          ╭─ retry ▶│ parse args  ├─╮
        \\          │       ╎ ╰─────────────╯ │                        ┌─────────┐
        \\          │       ╎                 │                ╭─ yes ▶│   run   ├╮
        \\          │       ╎ ╭─────────────╮ │    ╱─────────╲ │       └─────────┘╎
        \\╔═══════╗ │       ╎ │    load     │ ├───▶│ valid?  ├─┤                  ╎
        \\║ main  ╟─┼───────┼▶│   config    ├─╯    ╲─────────╱ │       ╭─────────╮╎
        \\╚═══════╝ │       ╎ ╰─────────────╯                  ╰── no ▶│ report  │╎
        \\          ╰───────┼────────────────────────────────────────╯ ╰─────────╯╎
        \\                  ╰╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╯
        \\
    );
}
