const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const Io = std.Io;
const checks = terminal.checks;

/// Compares the text of a screen.
fn expectScreen(screen: *const terminal.Screen, expected: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try screen.writeText(&writer);
    try testing.expectEqualStrings(expected, writer.buffered());
}

test "a masked field shows no character and wipes its buffer" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 6 });
    defer screen.deinit(testing.allocator);
    var buffer: [32]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    field.insert("pa世wd");

    field.draw(screen.area(), .{ .mask = "•", .message = "short" });
    try expectScreen(&screen, "•••••\nshort\n");
    try testing.expectEqual(5, screen.cursor.?.column);

    // A text that is longer than the view scrolls by characters.
    field.insert("123");
    screen.clear();
    field.draw(screen.area(), .{ .mask = "*" });
    try expectScreen(&screen, "*****\n\n");

    field.wipe();
    try testing.expectEqual(0, field.len);
    try testing.expect(std.mem.allEqual(u8, &buffer, 0));
}

test "a field suggests the rest of a match" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 10 });
    defer screen.deinit(testing.allocator);
    var buffer: [32]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    const words: []const []const u8 = &.{ "test", "trace" };

    try testing.expect(!field.acceptSuggestion(words));
    field.insert("tr");
    field.draw(screen.area(), .{ .suggestions = words });
    try expectScreen(&screen, "trace\n");
    try testing.expectEqual(2, screen.cursor.?.column);

    _ = field.handle(.left);
    try testing.expectEqual(null, field.suggestion(words));
    _ = field.handle(.right);
    try testing.expect(field.acceptSuggestion(words));
    try testing.expectEqualStrings("trace", field.text());
    try testing.expectEqual(null, field.suggestion(words));
}

test "checks of typed text" {
    try testing.expectEqual(null, checks.email("a.b@example.co"));
    for ([_][]const u8{ "", "a", "@b.co", "a@b", "a@@b.co", "a b@c.co", "a@.co", "a@b.", "a@b..co" }) |bad| {
        try testing.expect(checks.email(bad) != null);
    }
    try testing.expectEqual(null, checks.required("x"));
    try testing.expect(checks.required("  ") != null);
    try testing.expectEqual(null, checks.wholeNumber("042"));
    for ([_][]const u8{ "", "12x", "-1", "99999999999999999999" }) |bad| {
        try testing.expect(checks.wholeNumber(bad) != null);
    }
}

test "CodeField takes its characters and fills its boxes" {
    var digits: [4]u8 = undefined;
    var code: terminal.CodeField = .{ .buffer = &digits };

    try testing.expect(code.handle(.char('1')));
    try testing.expect(code.handle(.char('x')));
    try testing.expect(code.handle(.char(0x4e16)));
    try testing.expect(!code.handle(.enter));
    code.insert("2-3 456");
    try testing.expectEqualStrings("1234", code.text());
    try testing.expect(code.isComplete());
    _ = code.handle(.backspace);
    try testing.expect(!code.isComplete());

    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 24 });
    defer screen.deinit(testing.allocator);
    code.draw(screen.area(), .{ .group = 2 });
    try expectScreen(&screen,
        \\╭───╮╭───╮ ╭───╮╭───╮
        \\│ 1 ││ 2 │ │ 3 ││   │
        \\╰───╯╰───╯ ╰───╯╰───╯
        \\
    );
    try testing.expectEqual(18, screen.cursor.?.column);

    screen.clear();
    code.draw(screen.area().row(0), .{ .mask = "•" });
    try expectScreen(&screen, "[•][•][•][ ]\n\n\n");

    var letters: terminal.CodeField = .{ .buffer = &digits, .kind = .letters_and_digits };
    letters.insert("ab!c");
    try testing.expectEqualStrings("ABC", letters.text());
    letters.wipe();
    var none: terminal.CodeField = .{ .buffer = digits[0..0] };
    none.insert("1");
    none.draw(screen.area(), .{});
    try testing.expect(!none.isComplete());
}
