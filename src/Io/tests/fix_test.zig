//! One test for each bug that was fixed in the terminal.

const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;

test "a text field draws a character that joins across the cursor" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 1 });
    defer screen.deinit(testing.allocator);
    var buffer: [16]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    field.insert("\u{fe0f}");
    field.cursor = 0;
    field.insert("\u{2764}");

    field.draw(screen.area(), .{});
    try testing.expectEqual(field.cursor, field.offset);
}

test "a text field inserts its own text" {
    var buffer: [16]u8 = undefined;
    var field: terminal.TextField = .init(&buffer);
    field.insert("abc");
    field.cursor = 1;
    field.insert(field.text());

    try testing.expectEqualStrings("aabcbc", field.text());
    try testing.expectEqual(4, field.cursor);
}

test "a wide character fills the widest region" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 65535 });
    defer screen.deinit(testing.allocator);

    screen.area().fill("\u{4e16}", .{});
}

test "regional letters join in pairs, and a joiner joins emoji only" {
    const width = terminal.draw.textWidth;
    try testing.expectEqual(4, width("\u{1F1E6}\u{1F1E6}\u{1F1E6}\u{1F1E6}"));
    try testing.expectEqual(2, width("\u{1F1E6}\u{1F1FA}"));
    try testing.expectEqual(3, width("\u{4e16}\u{200d}a"));
    // A family, and a person who is a health worker.
    try testing.expectEqual(2, width("\u{1F468}\u{200d}\u{1F469}\u{200d}\u{1F467}"));
    try testing.expectEqual(2, width("\u{1F469}\u{200d}\u{2695}\u{fe0f}"));
}

test "styled text takes a whole code, and a colour with a colour space" {
    var styled: terminal.StyledText = .{};
    defer styled.deinit(testing.allocator);
    try styled.appendAnsi(testing.allocator, "\x1b)0x\x1b#8y");
    try testing.expectEqualStrings("xy", styled.text());

    const red: terminal.Colour = .{ .rgb = .{ .r = 255, .g = 0, .b = 0 } };
    for ([_][]const u8{ "38:2:0:255:0:0", "38:2::255:0:0", "38:2:255:0:0" }) |code| {
        styled.clear();
        try styled.appendAnsi(testing.allocator, "\x1b[");
        try styled.appendAnsi(testing.allocator, code);
        try styled.appendAnsi(testing.allocator, "mz");
        try testing.expectEqualDeep(red, styled.spans.items[0].style.foreground);
    }
}

test "an ESC O code goes in one piece" {
    var buffer: [32]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try terminal.writeWithoutEscapes(&out, "a\x1bOPb\x1bO");
    try testing.expectEqualStrings("ab", out.buffered());
}

test "ESC and a part of a character are not a key" {
    var parser: terminal.Parser = .{};
    try testing.expectEqualStrings("\x1b\xc3", parser.finish("\x1b\xc3").event.?.unknown);
}

test "a dialog with no buttons chooses nothing" {
    var dialog: terminal.Dialog = .{};
    try testing.expectEqual(.used, dialog.handle(.{ .key = .{ .code = .enter } }));
}

test "a splitter with an empty part restyles one line, inside its area" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 6 });
    defer screen.deinit(testing.allocator);
    screen.area().print("││││││", .{});
    var splitter: terminal.Splitter = .{ .percent = 100, .rest_min = 0 };
    _ = splitter.areas(screen.area().sub(.{}, .{ .rows = 1, .columns = 4 }));

    splitter.highlight(screen.area(), .{ .bold = true });
    var bold: usize = 0;
    for (screen.cells) |cell| bold += @intFromBool(cell.attributes.bold);
    try testing.expectEqual(1, bold);
}

test "a report of light or dark is not lost with the answers" {
    var bytes = "q\x1b[?997;2n\x1b[?62;22c\x1b[?6".*;
    const len = terminal.Capabilities.keepTyped(&bytes);

    // The part of an answer stays for the parser.
    try testing.expectEqualStrings("q\x1b[?997;2n\x1b[?6", bytes[0..len]);
}

test "a menu with no items chooses nothing" {
    var menu: terminal.Menu = .{ .at = .{} };
    try testing.expectEqual(.used, menu.handle(.{ .key = .{ .code = .down } }));
    try testing.expectEqual(.used, menu.handle(.{ .key = .{ .code = .enter } }));
    try testing.expectEqual(.cancelled, menu.handle(.{ .key = .{ .code = .escape } }));
}

test "a paste that arrives in parts does not split a character" {
    var parser: terminal.Parser = .{};
    _ = parser.parse("\x1b[200~");

    try testing.expectEqualStrings("a", parser.parse("a\xc3").?.event.?.text);
    try testing.expectEqual(null, parser.parse("\xc3"));
    try testing.expectEqualStrings("é", parser.parse("é").?.event.?.text);
}

test "the keys of the number pad are keys" {
    var parser: terminal.Parser = .{};
    try testing.expectEqual(.enter, parser.parse("\x1b[57414u").?.event.?.key.code);
    try testing.expectEqual('7', parser.parse("\x1b[57406u").?.event.?.key.code.char);
}

test "a second Escape starts the code" {
    var styled: terminal.StyledText = .{};
    defer styled.deinit(testing.allocator);
    try styled.appendAnsi(testing.allocator, "a\x1b\x1b[31mb");

    try testing.expectEqualStrings("ab", styled.text());
}

test "a notification of rxvt keeps a title in one part" {
    var buffer: [64]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    const output: std.Io.Terminal = .{ .writer = &out, .mode = .escape_codes };
    try terminal.notify(output, .rxvt, "a;b", "c;d");

    try testing.expectEqualStrings("\x1b]777;notify;a,b;c;d\x1b\\", out.buffered());
}
