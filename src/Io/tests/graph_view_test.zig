const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const graph = terminal.graph;

const testing = std.testing;
const gpa = testing.allocator;
const Mouse = terminal.Mouse;

const chain: graph.Graph = .{
    .nodes = &.{ .{ .label = "a" }, .{ .label = "b" }, .{ .label = "c" } },
    .edges = &.{ .{ .from = 0, .to = 1 }, .{ .from = 1, .to = 2 } },
};

/// A view of `chain` on a screen.
const Bench = struct {
    screen: terminal.Screen,
    places: [3]graph.Place = undefined,
    view: graph.View = .{},

    fn init(view: graph.View) !Bench {
        var bench: Bench = .{ .screen = try .init(gpa, .{ .rows = 30, .columns = 60 }), .view = view };
        errdefer bench.screen.deinit(gpa);
        try graph.layout(chain, &bench.places, .{});
        bench.draw();

        return bench;
    }

    fn deinit(bench: *Bench) void {
        bench.screen.deinit(gpa);
    }

    fn draw(bench: *Bench) void {
        bench.view.draw(bench.screen.area(), chain, &bench.places, .{});
    }

    fn send(bench: *Bench, event: terminal.Event) graph.View.Action {
        const action = bench.view.handle(event, chain, &bench.places);
        bench.draw();

        return action;
    }

    fn key(bench: *Bench, code: terminal.Key) graph.View.Action {
        return bench.send(.{ .key = code });
    }

    /// The cell of the screen at a place in a node, at the level of the view.
    fn cell(bench: *const Bench, index: usize, across: u16, down: u16) terminal.Position {
        const place = bench.view.zoom.apply(bench.places[index]);

        return .{
            .column = @intCast(place.column + across - bench.view.offset.column),
            .row = @intCast(place.row + down - bench.view.offset.row),
        };
    }

    fn mouse(bench: *Bench, action: Mouse.Action, at: terminal.Position, mods: terminal.Modifiers) graph.View.Action {
        const button: Mouse.Button = if (action == .scroll_up or action == .scroll_down) .none else .left;

        return bench.send(.{ .mouse = .{ .position = at, .action = action, .button = button, .mods = mods } });
    }

    fn drag(bench: *Bench, from: terminal.Position, to: terminal.Position, mods: terminal.Modifiers) graph.View.Action {
        _ = bench.mouse(.press, from, mods);
        _ = bench.mouse(.drag, to, mods);

        return bench.mouse(.release, to, mods);
    }
};

test "the levels of zoom" {
    try testing.expectEqual(.near, graph.Zoom.full.out());
    try testing.expectEqual(.far, graph.Zoom.far.out());
    try testing.expectEqual(.half, graph.Zoom.far.in());
    try testing.expectEqual(.full, graph.Zoom.full.in());
    try testing.expectEqual(60, graph.Zoom.half.percent());
    const place: graph.Place = .{ .column = 10, .row = 20, .width = 21, .height = 3 };
    try testing.expectEqual(place, graph.Zoom.full.apply(place));
    const small = graph.Zoom.half.apply(place);
    try testing.expectEqual(1, small.height);
    try testing.expect(small.width < place.width and small.width >= 11);
    try testing.expectEqual([2]i32{ 10, 0 }, graph.Zoom.half.unscale(6, 0));
    try testing.expectEqual([2]i32{ 6, 11 }, graph.Zoom.half.point(10, 20));
    var buffer: [graph.nodes_max]graph.Place = undefined;
    try testing.expectEqual(1, graph.Zoom.far.applyAll(&.{place}, &buffer).len);
}

test "the wheel zooms at the pointer, and keys zoom and fit" {
    var bench: Bench = try .init(.{});
    defer bench.deinit();
    const at = bench.cell(1, 2, 1);
    // A zoom level takes three turns, and a turn the other way starts again.
    _ = bench.mouse(.scroll_down, at, .{});
    _ = bench.mouse(.scroll_down, at, .{});
    _ = bench.mouse(.scroll_up, at, .{});
    _ = bench.mouse(.scroll_down, at, .{});
    _ = bench.mouse(.scroll_down, at, .{});
    try testing.expectEqual(.full, bench.view.zoom);
    try testing.expectEqual(.changed, bench.mouse(.scroll_down, at, .{}));
    try testing.expectEqual(.near, bench.view.zoom);
    // The node stays near the pointer.
    const after = bench.cell(1, 2, 1);
    try testing.expect(@abs(@as(i32, after.column) - at.column) <= 2);
    try testing.expect(@abs(@as(i32, after.row) - at.row) <= 2);
    bench.view.wheel_notches = 1;
    _ = bench.mouse(.scroll_up, at, .{});
    try testing.expectEqual(.full, bench.view.zoom);
    const row = bench.view.offset.row;
    _ = bench.mouse(.scroll_down, at, .{ .alt = true });
    try testing.expectEqual(row + 2, bench.view.offset.row);
    _ = bench.key(.char('-'));
    _ = bench.key(.char('-'));
    try testing.expectEqual(.half, bench.view.zoom);
    _ = bench.key(.char('0'));
    try testing.expectEqual(.full, bench.view.zoom);
    _ = bench.key(.char('+'));
    bench.view.zoomTo(.far, null);
    _ = bench.key(.char('f'));
    try testing.expectEqual(.full, bench.view.zoom);
}

test "a box and a click select many nodes, which move together" {
    var bench: Bench = try .init(.{});
    defer bench.deinit();
    const before = bench.places;
    const end = bench.cell(1, 4, 2);
    _ = bench.drag(.{ .row = 0, .column = 0 }, end, .{ .ctrl = true });
    try testing.expect(bench.view.isSelected(0) and bench.view.isSelected(1));
    try testing.expect(!bench.view.isSelected(2));

    const from = bench.cell(1, 1, 1);
    _ = bench.drag(from, .{ .row = from.row + 1, .column = from.column + 5 }, .{});
    try testing.expectEqual(before[0].column + 5, bench.places[0].column);
    try testing.expectEqual(before[1].row + 1, bench.places[1].row);
    try testing.expectEqual(before[2], bench.places[2]);

    _ = bench.drag(bench.cell(2, 1, 1), bench.cell(2, 1, 1), .{ .alt = true });
    try testing.expect(bench.view.isSelected(2) and bench.view.hasSelection());
    _ = bench.key(.escape);
    try testing.expect(!bench.view.hasSelection());
    _ = bench.key(.ctrl('a'));
    try testing.expectEqual(3, bench.view.chosen.count());
    bench.view.deselect();
    bench.view.selectAll(2);
    try testing.expectEqual(2, bench.view.chosen.count());
}

test "a corner changes the size, and a head of an edge moves" {
    var bench: Bench = try .init(.{});
    defer bench.deinit();
    const size = bench.places[2];
    _ = bench.drag(bench.cell(2, 1, 1), bench.cell(2, 1, 1), .{});
    const corner = bench.cell(2, size.width - 1, size.height - 1);
    _ = bench.drag(corner, .{ .row = corner.row + 2, .column = corner.column + 4 }, .{});
    try testing.expectEqual(size.width + 4, bench.places[2].width);
    try testing.expectEqual(size.height + 2, bench.places[2].height);

    // The head of the edge from `a` to `b` is just above `b`.
    var head = bench.cell(1, bench.places[1].width / 2, 0);
    head.row -= 1;
    _ = bench.mouse(.press, head, .{});
    try testing.expectEqual(0, bench.view.selected_edge.?);
    _ = bench.mouse(.drag, bench.cell(2, 2, 1), .{});
    try testing.expectEqual(.reconnected, bench.mouse(.release, bench.cell(2, 2, 1), .{}));
    try testing.expectEqual(0, bench.view.reconnected);
    try testing.expectEqual([2]u16{ 0, 2 }, bench.view.connection);
}

test "a locked view and a pinned node do not change" {
    var bench: Bench = try .init(.{ .is_locked = true });
    defer bench.deinit();
    const before = bench.places;
    const from = bench.cell(0, 1, 1);
    _ = bench.drag(from, .{ .row = from.row, .column = from.column + 6 }, .{});
    try testing.expectEqualSlices(graph.Place, &before, &bench.places);
    try testing.expectEqual(0, bench.view.selected.?);
    try testing.expectEqual(.ignored, bench.key(.delete));
    _ = bench.key(.char('i'));
    try testing.expectEqual(.delete, bench.key(.backspace));
}

test "remove takes the selection and its edges out" {
    var bench: Bench = try .init(.{});
    defer bench.deinit();
    var nodes = [_]graph.Node{ .{ .label = "a" }, .{ .label = "b" }, .{ .label = "c", .is_pinned = true } };
    var edges = [_]graph.Edge{ .{ .from = 0, .to = 1 }, .{ .from = 1, .to = 2 }, .{ .from = 0, .to = 2 } };
    bench.view.selected = 1;
    bench.view.chosen.set(2);
    const left = bench.view.remove(&nodes, &bench.places, &edges);
    try testing.expectEqual(2, left.node_count);
    try testing.expectEqual(1, left.edge_count);
    try testing.expectEqual(1, edges[0].to);
    try testing.expectEqual(null, left.new_index[1]);
    try testing.expectEqualStrings("c", nodes[1].label);

    // A selected edge goes alone.
    bench.view.selected_edge = 0;
    try testing.expectEqual(0, bench.view.remove(nodes[0..2], bench.places[0..2], edges[0..1]).edge_count);
}

test "the controls and the map use the mouse" {
    var bench: Bench = try .init(.{ .has_controls = true, .minimap = .{ .rows = 5, .columns = 12 } });
    defer bench.deinit();
    const controls = bench.view.controls_at.?;
    const row = controls.row + 1;
    _ = bench.mouse(.press, .{ .row = row, .column = controls.column + 5 }, .{});
    try testing.expectEqual(.near, bench.view.zoom);
    _ = bench.mouse(.press, .{ .row = row, .column = controls.column + 25 }, .{});
    try testing.expect(bench.view.is_locked);
    _ = bench.mouse(.press, .{ .row = row, .column = controls.column + 31 }, .{});
    try testing.expect(bench.view.is_multi);

    const map = bench.view.map.?;
    const top = bench.view.offset.row;
    _ = bench.drag(map.corner, .{ .row = map.corner.row + map.size.rows - 1, .column = map.corner.column }, .{});
    try testing.expect(bench.view.offset.row > top);
}

test "a drag at the border pans, and the inside of a node hides when small" {
    var bench: Bench = try .init(.{});
    defer bench.deinit();
    try testing.expect(bench.view.inner(bench.screen.area(), bench.places[0]) != null);
    try testing.expect(!bench.view.step(chain, &bench.places));
    const from = bench.cell(0, 1, 1);
    _ = bench.mouse(.press, from, .{});
    _ = bench.mouse(.drag, .{ .row = from.row, .column = 59 }, .{});
    const column = bench.places[0].column;
    try testing.expect(bench.view.step(chain, &bench.places));
    try testing.expectEqual(column + 2, bench.places[0].column);
    bench.view.zoom = .half;
    try testing.expectEqual(null, bench.view.inner(bench.screen.area(), bench.places[1]));

    const options: graph.DrawOptions = .{ .selected = 1, .chosen = bench.view.chosen };
    try testing.expect(options.isSelected(1) and !options.isSelected(2));
}
