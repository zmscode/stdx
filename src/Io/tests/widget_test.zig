const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const draw = terminal.draw;

fn expectText(screen: *terminal.Screen, expected: []const u8) !void {
    var buffer: [2048]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
}

fn key(code: terminal.Key) terminal.Event {
    return .{ .key = code };
}

fn press(row: u16, column: u16) terminal.Event {
    return .{ .mouse = .{ .position = .{ .row = row, .column = column }, .action = .press, .button = .left } };
}

test "a text view wraps at words, and scrolls" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 8 });
    defer screen.deinit(testing.allocator);
    var view: terminal.TextView = .{};
    const text = "one two three\r\nfour\n\nabcdefghij";

    view.draw(screen.area(), text, .{});
    try expectText(&screen, "one two┃\nthree  │\n");
    try testing.expect(view.handle(key(.end)));
    screen.clear();
    view.draw(screen.area(), text, .{});
    try expectText(&screen, "abcdefg│\nhij    ┃\n");
    try testing.expect(view.handle(key(.up)));
    try testing.expect(!view.follow);
    try testing.expect(!view.handle(key(.enter)));

    // A drag of the bar to the top.
    try testing.expect(view.handle(press(0, 7)));
    try testing.expectEqual(0, view.offset);
}

test "a text view that follows stays at the end" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 8 });
    defer screen.deinit(testing.allocator);
    var view: terminal.TextView = .{ .follow = true };

    view.draw(screen.area(), "a\nb\nc\n", .{ .scrollbar = null });
    try expectText(&screen, "b\nc\n");
    screen.clear();
    view.draw(screen.area(), "a\nb\nc\nd\n", .{ .scrollbar = null });
    try expectText(&screen, "c\nd\n");
    screen.clear();
    view.draw(screen.area(), "", .{});
    try expectText(&screen, "\n\n");
    try testing.expectEqual(0, view.total);
}

test "focus moves with Tab and with a click" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 8 });
    defer screen.deinit(testing.allocator);
    var focus: terminal.Focus(enum { filter, files, preview }) = .{};

    try testing.expect(focus.handle(key(.tab)));
    try testing.expect(focus.is(.files));
    const back = key(.with(.tab, .{ .shift = true }));
    try testing.expect(focus.handle(back));
    try testing.expect(focus.handle(back));
    try testing.expect(focus.is(.preview));
    try testing.expect(!focus.handle(key(.enter)));
    focus.clicked(press(1, 2), .files, screen.area());
    try testing.expect(focus.is(.files));
    focus.clicked(press(9, 2), .filter, screen.area());
    try testing.expect(focus.is(.files));
}

test "fuzz a text view with any text" {
    try testing.fuzz({}, fuzzView, .{});
}

fn fuzzView(_: void, smith: *testing.Smith) !void {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 5 });
    defer screen.deinit(testing.allocator);
    var buffer: [128]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var view: terminal.TextView = .{ .offset = smith.value(u8) };
    view.draw(screen.area(), text, .{});
    try testing.expect(view.offset <= view.total);
    try testing.expect(view.total <= text.len);
}
