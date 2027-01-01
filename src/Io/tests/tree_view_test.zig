const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;

fn expectText(screen: *terminal.Screen, expected: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
    screen.clear();
}

fn key(code: terminal.Key) terminal.Event {
    return .{ .key = code };
}

fn mouse(action: terminal.Mouse.Action, row: u16, column: u16) terminal.Event {
    return .{ .mouse = .{ .position = .{ .row = row, .column = column }, .action = action, .button = .left } };
}

const Node = terminal.TreeView.Node;
const nodes = [_]Node{
    .{ .name = "src", .depth = 0 },
    .{ .name = "Io", .depth = 1 },
    .{ .name = "reader.zig", .depth = 2, .detail = "3 kB", .mark = "M " },
    .{ .name = "Terminal", .depth = 2, .is_branch = true },
    .{ .name = "math", .depth = 1 },
    .{ .name = "big.zig", .depth = 2 },
    .{ .name = "stdx.zig", .depth = 1, .detail = "2 kB" },
    .{ .name = "build.zig", .depth = 0 },
};

test "a tree view draws guides, marks and details" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 8, .columns = 32 });
    defer screen.deinit(testing.allocator);
    var expanded: [nodes.len]bool = @splat(true);
    expanded[3] = false;
    var tree: terminal.TreeView = .{ .expanded = &expanded, .selected = 2 };

    tree.draw(screen.area(), &nodes, .{});
    try expectText(&screen,
        \\  ▼ src
        \\  ├─ ▼ Io
        \\› │  ├─   M reader.zig     3 kB
        \\  │  └─ ▶ Terminal
        \\  ├─ ▼ math
        \\  │  └─   big.zig
        \\  └─   stdx.zig            2 kB
        \\    build.zig
        \\
    );
    tree.draw(screen.area().sub(.{}, .{ .rows = 4, .columns = 32 }), &nodes, .{ .marks = .ascii, .guides = .ascii });
    try expectText(&screen,
        \\  - src                        ┃
        \\  |- - Io                      ┃
        \\> |  |-   M reader.zig    3 kB │
        \\  |  `- + Terminal             │
        \\
        \\
        \\
        \\
        \\
    );
}

test "a tree view opens, closes and moves with keys" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 8, .columns = 32 });
    defer screen.deinit(testing.allocator);
    var expanded: [nodes.len]bool = @splat(false);
    var tree: terminal.TreeView = .{ .expanded = &expanded };
    tree.draw(screen.area(), &nodes, .{});
    try expectText(&screen,
        \\› ▶ src
        \\    build.zig
        \\
        \\
        \\
        \\
        \\
        \\
        \\
    );

    try testing.expectEqual(0, tree.handle(key(.right), &nodes).toggled);
    try testing.expectEqual(.used, tree.handle(key(.right), &nodes));
    try testing.expectEqual(1, tree.selected);
    try testing.expectEqual(1, tree.handle(key(.char(' ')), &nodes).toggled);
    try testing.expectEqual(.used, tree.handle(key(.down), &nodes));
    try testing.expectEqual(2, tree.selected);
    // Left on a leaf goes to its parent, and then closes it.
    try testing.expectEqual(.used, tree.handle(key(.left), &nodes));
    try testing.expectEqual(1, tree.selected);
    try testing.expectEqual(1, tree.handle(key(.left), &nodes).toggled);
    try testing.expectEqual(1, tree.handle(key(.enter), &nodes).accepted);
    try testing.expectEqual(.used, tree.handle(key(.end), &nodes));
    try testing.expectEqual(7, tree.selected);
    try testing.expectEqual(.used, tree.handle(key(.home), &nodes));
    try testing.expectEqual(.ignored, tree.handle(key(.tab), &nodes));
    try testing.expectEqual(.ignored, tree.handle(.resize, &nodes));

    // The selection of a hidden node shows on its parent.
    tree.selected = 5;
    tree.setAll(false);
    try testing.expectEqual(0, tree.handle(key(.enter), &nodes).accepted);
    tree.setAll(true);
    try testing.expect(expanded[5]);
}

test "a tree view takes clicks and the wheel" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 32 });
    defer screen.deinit(testing.allocator);
    var expanded: [nodes.len]bool = @splat(true);
    var tree: terminal.TreeView = .{ .expanded = &expanded };
    try testing.expectEqual(.ignored, tree.handle(mouse(.press, 0, 0), &nodes));
    tree.draw(screen.area(), &nodes, .{});

    // The mark of "Io" is after the cursor and one guide.
    try testing.expectEqual(1, tree.handle(mouse(.press, 1, 5), &nodes).toggled);
    try testing.expect(!expanded[1]);
    try testing.expectEqual(.used, tree.handle(mouse(.press, 2, 12), &nodes));
    try testing.expectEqual(4, tree.selected);
    try testing.expectEqual(.used, tree.handle(mouse(.scroll_down, 0, 0), &nodes));
    try testing.expectEqual(5, tree.selected);
    try testing.expectEqual(.used, tree.handle(mouse(.scroll_up, 0, 0), &nodes));
    try testing.expectEqual(.ignored, tree.handle(mouse(.press, 9, 0), &nodes));
    screen.clear();
}

test "a tree view takes no nodes, deep nodes and small spaces" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 12 });
    defer screen.deinit(testing.allocator);
    var none: terminal.TreeView = .{ .expanded = &.{} };
    none.draw(screen.area(), &.{}, .{});
    try testing.expectEqual(.ignored, none.handle(key(.down), &.{}));
    try expectText(&screen, "\n\n\n");

    const odd = [_]Node{
        .{ .name = "世界世界世界世界", .depth = 0, .detail = "\x1b[2J" },
        .{ .name = "\x1b]0;x\x07", .depth = 40000 },
        .{ .name = "b", .depth = 2 },
    };
    var expanded: [odd.len]bool = @splat(true);
    var tree: terminal.TreeView = .{ .expanded = &expanded, .selected = 99 };
    for (0..13) |columns| {
        tree.draw(screen.area().sub(.{}, .{ .rows = 2, .columns = @intCast(columns) }), &odd, .{});
        _ = tree.handle(mouse(.press, 1, 3), &odd);
    }
    tree.draw(screen.area().sub(.{}, .{ .rows = 0, .columns = 0 }), &odd, .{});
    screen.clear();
}
