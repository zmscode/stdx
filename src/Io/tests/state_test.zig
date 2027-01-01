const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const draw = terminal.draw;

fn expectText(screen: *terminal.Screen, expected: []const u8) !void {
    var buffer: [512]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
}

test "the view of a list follows the selected item" {
    var state: terminal.ListState = .{};
    try testing.expectEqual(0, state.view(10, 3).start);
    try testing.expect(state.handle(.end, 10));
    try testing.expectEqual(7, state.view(10, 3).start);
    try testing.expect(state.handle(.page_up, 10));
    try testing.expectEqual(6, state.selected);
    try testing.expectEqual(6, state.view(10, 3).start);
    try testing.expectEqual(8, state.at(2, 10).?);
    try testing.expectEqual(null, state.at(3, 10));
    try testing.expect(!state.handle(.char('j'), 10));

    // The list became shorter.
    const range = state.view(2, 3);
    try testing.expectEqual(0, range.start);
    try testing.expectEqual(2, range.end);
    try testing.expectEqual(1, state.selected);
    try testing.expectEqual(0, state.view(0, 3).end);
    try testing.expectEqual(0, state.view(5, 0).end);
}

test "writeList and writeTable draw the selected part" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 12 });
    defer screen.deinit(testing.allocator);
    var state: terminal.ListState = .{ .selected = 3 };

    draw.writeList(screen.area(), &.{ "a", "b", "c", "d" }, &state, .{ .marker = "> " });
    try expectText(&screen, "  b\n  c\n> d\n");

    screen.clear();
    state = .{ .selected = 1 };
    draw.writeTable(screen.area(), &.{ &.{ "one", "1" }, &.{ "a long name here", "22" } }, &state, .{
        .widths = &.{ .fill, .{ .fixed = 3 } },
        .header = &.{ "name", "n" },
    });
    try expectText(&screen, "name     n\none      1\na long n 22\n");
}

test "a text field edits whole characters" {
    var buffer: [8]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    field.insert("ae\u{301}\nb");
    try testing.expectEqualStrings("ae\u{301}b", field.text());

    try testing.expect(field.handle(.left));
    try testing.expect(field.handle(.backspace));
    try testing.expectEqualStrings("ab", field.text());
    try testing.expect(field.handle(.char('x')));
    try testing.expectEqualStrings("axb", field.text());
    // Only whole characters go in.
    field.insert("12345\u{e9}");
    try testing.expectEqualStrings("ax12345b", field.text());
    try testing.expect(field.handle(.ctrl('u')));
    try testing.expectEqualStrings("b", field.text());
    try testing.expect(field.handle(.delete));
    try testing.expect(field.handle(.delete));
    try testing.expect(!field.handle(.enter));
    try testing.expect(!field.handle(.ctrl('c')));
}

test "a text field leaves out bytes that are not UTF-8" {
    var buffer: [16]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    // A byte that starts no character.
    field.insert("a\xffb");
    // A character that the text cuts off.
    field.insert("c\xe2\x82");
    // A start byte with no continuation byte keeps the characters after it.
    field.insert("\xe2de");
    try testing.expectEqualStrings("abcde", field.text());
}

test "a text field scrolls to its cursor" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 4 });
    defer screen.deinit(testing.allocator);
    var buffer: [16]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    field.insert("abcdef");

    field.draw(screen.area(), .{});
    try expectText(&screen, "def\n");
    try testing.expectEqual(3, screen.cursor.?.column);

    screen.clear();
    _ = field.handle(.home);
    field.draw(screen.area(), .{});
    try expectText(&screen, "abcd\n");
    try testing.expectEqual(0, screen.cursor.?.column);
}

test "fuzz a text field with any input" {
    try testing.fuzz({}, fuzzField, .{});
}

fn fuzzField(_: void, smith: *testing.Smith) !void {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 5 });
    defer screen.deinit(testing.allocator);
    var buffer: [24]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    const keys = [_]terminal.Key{ .left, .right, .home, .end, .backspace, .delete, .ctrl('u'), .ctrl('k') };
    for (0..64) |_| {
        var bytes: [8]u8 = undefined;
        const count = smith.slice(&bytes);
        if (count > 0 and bytes[0] < keys.len) {
            _ = field.handle(keys[bytes[0]]);
        } else {
            field.insert(bytes[0..count]);
        }
        try testing.expect(field.cursor <= field.len);
        try testing.expect(std.unicode.utf8ValidateSlice(field.text()));
        field.draw(screen.area(), .{});
        try testing.expect(screen.cursor.?.column < 5);
    }
}

test "locate and centred use the cells of the region" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 10, .columns = 20 });
    defer screen.deinit(testing.allocator);
    const part = screen.area().sub(.{ .row = 2, .column = 4 }, .{ .rows = 5, .columns = 9 });

    try testing.expectEqualDeep(terminal.Position{ .row = 1, .column = 2 }, part.locate(.{ .row = 3, .column = 6 }).?);
    try testing.expectEqual(null, part.locate(.{ .row = 7, .column = 6 }));
    const popup = part.centred(.{ .rows = 3, .columns = 40 });
    try testing.expectEqualDeep(terminal.Position{ .row = 3, .column = 4 }, popup.position);
    try testing.expectEqual(3, popup.rows);
    try testing.expectEqual(9, popup.columns);
}
