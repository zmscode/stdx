const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const Selection = terminal.Selection;

/// Gives a left button event at a cell.
fn mouse(action: @FieldType(@FieldType(terminal.Event, "mouse"), "action"), column: u16, row: u16) terminal.Event {
    return .{ .mouse = .{ .action = action, .button = .left, .position = .{ .column = column, .row = row } } };
}

test "a drag selects text as a text editor does" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 10 });
    defer screen.deinit(testing.allocator);
    screen.area().row(0).print("one two", .{});
    screen.area().row(1).print("世界 x", .{});
    screen.area().row(2).print("last", .{});

    var selection: Selection = .{};
    selection.allow(screen.area().rect());
    try testing.expectEqual(Selection.Result.ignored, selection.handle(mouse(.press, 4, 0)));
    try testing.expectEqual(Selection.Result.changed, selection.handle(mouse(.drag, 1, 2)));
    try testing.expectEqual(Selection.Result.selected, selection.handle(mouse(.release, 1, 2)));
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("two\n世界 x\nla", selection.read(&screen, &buffer));
    selection.draw(&screen);
    try testing.expect(screen.cells[4].background != screen.cells[3].background);

    // A click removes the selection.
    try testing.expectEqual(Selection.Result.changed, selection.handle(mouse(.press, 0, 0)));
    try testing.expectEqual(Selection.Result.ignored, selection.handle(mouse(.release, 0, 0)));
    try testing.expectEqualStrings("", selection.read(&screen, &buffer));
}

test "a selection stays in its part" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 10 });
    defer screen.deinit(testing.allocator);
    screen.area().row(0).print("12|abc|89", .{});
    screen.area().row(1).print("34|def|01", .{});

    var selection: Selection = .{};
    selection.reset();
    selection.allow(screen.area().sub(.{ .column = 3 }, .{ .rows = 2, .columns = 3 }).rect());
    _ = selection.handle(mouse(.press, 3, 0));
    // A drag from outside the part goes to its nearest cell.
    _ = selection.handle(mouse(.drag, 9, 1));
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("abc\ndef", selection.read(&screen, &buffer));

    selection.clear();
    try testing.expectEqual(Selection.Result.ignored, selection.handle(mouse(.press, 0, 0)));
    try testing.expectEqual(Selection.Result.ignored, selection.handle(mouse(.drag, 5, 0)));
}
