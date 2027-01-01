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

const Toasts = terminal.Toasts;

fn press(column: u16, row: u16) terminal.Event {
    return .{ .mouse = .{ .position = .{ .row = row, .column = column }, .action = .press, .button = .left } };
}

test "toasts stack from the corner, newest first, with the time that is left" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 8, .columns = 26 });
    defer screen.deinit(testing.allocator);
    var slots: [4]Toasts.Slot = undefined;
    var toasts: Toasts = .{ .slots = &slots };

    _ = toasts.push(0, .info, "old", .{});
    _ = toasts.push(0, .err, "no route\x1b[2J", .{ .duration_ms = 0 });
    _ = toasts.push(0, .success, "214 passed", .{ .title = "Build", .duration_ms = 1000 });
    toasts.draw(screen.area(), 500, .{ .width = 22, .shown_max = 2 });

    try expectScreen(&screen,
        \\    ╭──────────────────×─╮
        \\    │ ✓ Build            │
        \\    │   214 passed       │
        \\    ╰━━━━━━━━━━──────────╯
        \\    ╭──────────────────×─╮
        \\    │ ✗ no route?[2J     │
        \\    ╰────────────────────╯
        \\                  +1 more
        \\
    );
}

test "toasts expire, dismiss with a click and drop the oldest when full" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 16 });
    defer screen.deinit(testing.allocator);
    var slots: [2]Toasts.Slot = undefined;
    var toasts: Toasts = .{ .slots = &slots };

    const first = toasts.push(0, .info, "one", .{ .duration_ms = 100 });
    _ = toasts.push(0, .warn, "two", .{ .duration_ms = 200 });
    try testing.expectEqual(100, toasts.nextExpiry(0).?);
    const third = toasts.push(10, .info, "three", .{ .duration_ms = 0 });
    try testing.expectEqual(2, toasts.len);
    try testing.expect(!toasts.dismiss(first));

    toasts.update(200);
    try testing.expectEqual(1, toasts.len);
    try testing.expectEqual(null, toasts.nextExpiry(200));

    toasts.draw(screen.area(), 200, .{ .width = 16, .corner = .bottom_left, .ascii = true });
    try expectScreen(&screen,
        \\
        \\+------------x-+
        \\| i three      |
        \\+--------------+
        \\
    );
    try testing.expect(!toasts.handle(press(0, 0)));
    try testing.expect(!toasts.handle(.resize));
    try testing.expect(toasts.handle(press(3, 2)));
    try testing.expectEqual(0, toasts.len);
    try testing.expect(third != first);

    _ = toasts.push(0, .info, "x", .{});
    toasts.clear();
    try testing.expectEqual(0, toasts.len);
    var none: Toasts = .{ .slots = slots[0..0] };
    try testing.expectEqual(0, none.push(0, .info, "x", .{}));
}

test "toasts draw in each small size" {
    var slots: [3]Toasts.Slot = undefined;
    var toasts: Toasts = .{ .slots = &slots };
    _ = toasts.push(0, .info, "世界世界 a long message\nand more", .{ .title = "世界" });
    _ = toasts.push(0, .warn, "", .{});
    for (0..8) |rows| {
        for (0..14) |columns| {
            var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = @intCast(rows), .columns = @intCast(columns) });
            defer screen.deinit(testing.allocator);
            for ([_]Toasts.Corner{ .top_left, .top_right, .bottom_left, .bottom_right }) |corner| {
                toasts.draw(screen.area(), 1, .{ .corner = corner });
            }
        }
    }
}
