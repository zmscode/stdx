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

const LogView = terminal.LogView;

fn key(code: terminal.Key) terminal.Event {
    return .{ .key = code };
}

test "a log follows new lines and shows its filters" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 40 });
    defer screen.deinit(testing.allocator);
    var lines: [4]LogView.Line = undefined;
    var log: LogView = .{ .lines = &lines };

    log.push(.debug, "", "gone");
    log.push(.info, "12:04", "started\x07");
    log.push(.warn, "12:05", "a request that took much longer than usual");
    log.push(.err, "12:06", "refused\r\n  at db.zig\n");
    try testing.expectEqual(4, log.len);
    try testing.expectEqual(1, log.dropped);
    try testing.expectEqual(LogView.Level.info, log.get(0).level);

    log.draw(screen.area(), .{});
    try expectScreen(&screen,
        \\12:05 WRN a request that took much lon…╽
        \\12:06 ERR refused                      ┃
        \\12:06 ERR   at db.zig                  ┃
        \\following · level debug+ · 4/4 lines · …
        \\
    );

    screen.clear();
    log.setQuery("REF");
    log.level_min = .warn;
    log.draw(screen.area(), .{ .ascii = true });
    try testing.expectEqual(1, log.matchCount());
    try expectScreen(&screen,
        \\12:06 ERR refused
        \\
        \\
        \\following | level warn+ | 1/4 lines | ..
        \\
    );
}

test "a log scrolls with keys and the wheel, and stays on its lines" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 12 });
    defer screen.deinit(testing.allocator);
    var lines: [6]LogView.Line = undefined;
    var log: LogView = .{ .lines = &lines };
    for ([_][]const u8{ "a", "b", "c", "d", "e", "f" }) |text| log.push(.info, "", text);
    const options: LogView.DrawOptions = .{ .status = false, .scrollbar = false };
    log.draw(screen.area(), options);
    try testing.expectEqual(4, log.offset);

    try testing.expect(log.handle(key(.up)));
    try testing.expect(!log.follow);
    // The oldest line goes, so the view moves up with its lines.
    log.push(.info, "", "g");
    screen.clear();
    log.draw(screen.area(), options);
    try expectScreen(&screen, "INF d\nINF e\n");

    try testing.expect(log.handle(key(.home)));
    try testing.expect(log.handle(key(.page_down)));
    try testing.expectEqual(2, log.offset);
    try testing.expect(log.handle(key(.page_up)));
    try testing.expect(log.handle(key(.down)));
    try testing.expectEqual(1, log.offset);
    const wheel: terminal.Event = .{ .mouse = .{ .position = .{}, .action = .scroll_down, .button = .none } };
    try testing.expect(log.handle(wheel));
    try testing.expectEqual(4, log.offset);
    try testing.expect(log.handle(key(.end)));
    try testing.expect(log.follow);
    try testing.expect(log.handle(key(.char('f'))));
    try testing.expect(!log.follow);
    try testing.expect(log.handle(key(.char('f'))));
    for ([_]LogView.Level{ .info, .warn, .err, .debug }) |level| {
        try testing.expect(log.handle(key(.char('l'))));
        try testing.expectEqual(level, log.level_min);
    }
    try testing.expect(!log.handle(key(.char('q'))));
    try testing.expect(!log.handle(key(.ctrl('l'))));
    try testing.expect(!log.handle(key(.tab)));
    try testing.expect(!log.handle(.resize));
    log.move(std.math.minInt(isize));
    try testing.expectEqual(0, log.offset);

    log.clear();
    try testing.expectEqual(0, log.len);
    log.draw(screen.area(), options);
}

test "a log draws in each small size, and with no slots" {
    var lines: [3]LogView.Line = undefined;
    var log: LogView = .{ .lines = &lines };
    log.push(.info, "12:00", "世界 wide");
    log.push(.err, "", &@as([400]u8, @splat('y')));
    log.setQuery("y");
    for (0..4) |rows| {
        for (0..14) |columns| {
            var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = @intCast(rows), .columns = @intCast(columns) });
            defer screen.deinit(testing.allocator);
            log.draw(screen.area(), .{});
        }
    }
    var none: LogView = .{ .lines = lines[0..0] };
    none.push(.info, "", "x");
    try testing.expectEqual(0, none.matchCount());
}
