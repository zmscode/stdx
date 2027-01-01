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

test "tabs select with keys and clicks" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 16 });
    defer screen.deinit(testing.allocator);
    var tabs: terminal.Tabs = .{};
    try testing.expect(!tabs.handle(key(.right)));

    tabs.draw(screen.area(), &.{ "one", "two" }, .{});
    try expectText(&screen, " one   two\n");
    try testing.expect(tabs.handle(key(.left)));
    try testing.expectEqual(1, tabs.selected);
    try testing.expect(tabs.handle(press(0, 1)));
    try testing.expectEqual(0, tabs.selected);
    try testing.expect(!tabs.handle(press(0, 5)));
}

test "a dialog takes keys and clicks until one chooses" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 7, .columns = 20 });
    defer screen.deinit(testing.allocator);
    var dialog: terminal.Dialog = .{};
    try dialog.draw(screen.area(), .{ .message = "Quit now?", .buttons = &.{ "Yes", "No" }, .width = 20 });
    try expectText(
        &screen,
        "╭──────────────────╮\n│                  │\n│ Quit now?        │\n" ++
            "│                  │\n│        Yes   No  │\n╰──────────────────╯\n\n",
    );

    try testing.expectEqual(.used, dialog.handle(key(.tab)));
    try testing.expectEqual(1, dialog.handle(key(.enter)).chosen);
    try testing.expectEqual(0, dialog.handle(press(4, 10)).chosen);
    try testing.expectEqual(.used, dialog.handle(press(0, 0)));
    try testing.expectEqual(.cancelled, dialog.handle(key(.escape)));
    try testing.expectEqual(.ignored, dialog.handle(.resize));
}

test "a theme gives the settings of each part" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 10 });
    defer screen.deinit(testing.allocator);
    const theme: terminal.Theme = .of(.light);

    try theme.box(screen.area(), "a", true);
    try expectText(&screen, "╭─ a ────╮\n│        │\n╰────────╯\n");
    try testing.expectEqualDeep(theme.selected, theme.list().selected_style);
    try testing.expectEqualDeep(theme.button, theme.dialog("", "?", &.{"OK"}).button_style);
    try testing.expect(!std.meta.eql(theme.selected, terminal.Theme.dark.selected));
}

test "a text view expands tabs, and keeps its place in a long text" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 12 });
    defer screen.deinit(testing.allocator);
    var view: terminal.TextView = .{};
    view.draw(screen.area(), "\ta\nbb\tc", .{});
    try expectText(&screen, "    a\nbb  c\n");

    // More lines than the view keeps starts for.
    var text: [1000 * 4]u8 = undefined;
    for (0..1000) |line| _ = std.fmt.bufPrint(text[line * 4 ..][0..4], "{d:0>3}\n", .{line}) catch unreachable;
    view.offset = 777;
    screen.clear();
    view.draw(screen.area(), &text, .{ .scrollbar = null });
    try expectText(&screen, "777\n778\n");
    try testing.expectEqual(1000, view.total);

    // The same bytes in the same buffer, and then changed in place.
    text[777 * 4] = 'x';
    screen.clear();
    view.draw(screen.area(), &text, .{ .scrollbar = null });
    try expectText(&screen, "x77\n778\n");
}

test "a press on the thumb does not move a text view" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 4 });
    defer screen.deinit(testing.allocator);
    var view: terminal.TextView = .{ .offset = 4 };
    view.draw(screen.area(), "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl", .{});

    try testing.expect(view.handle(press(1, 3)));
    try testing.expectEqual(4, view.offset);
    try testing.expect(view.handle(.{ .mouse = .{ .position = .{ .row = 3, .column = 3 }, .action = .drag, .button = .left } }));
    try testing.expectEqual(8, view.offset);
}

test "a list keeps items in sight around the selected one" {
    var state: terminal.ListState = .{ .padding = 1 };
    try testing.expectEqual(0, state.view(10, 4).start);
    state.select(3, 10);
    try testing.expectEqual(1, state.view(10, 4).start);
    state.select(9, 10);
    try testing.expectEqual(6, state.view(10, 4).start);
    state.select(6, 10);
    try testing.expectEqual(5, state.view(10, 4).start);
}

test "list rows let the program write each item" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 8 });
    defer screen.deinit(testing.allocator);
    var state: terminal.ListState = .{ .selected = 2 };
    var rows = draw.listRows(screen.area(), 3, &state, .{});
    while (rows.next()) |row| _ = row.line.printAt(.{ .column = @intCast(row.index) }, "x", row.style);

    try expectText(&screen, " x\n  x\n");
}

test "the mouse goes to the part on top, and a drag stays with it" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 5, .columns = 10 });
    defer screen.deinit(testing.allocator);
    var hits: terminal.Hits(enum { under, popup }) = .{};
    hits.add(.under, screen.area());
    hits.add(.popup, screen.area().sub(.{ .row = 1, .column = 1 }, .{ .rows = 2, .columns = 4 }));

    const down = press(2, 3).mouse;
    const hit = hits.route(down).?;
    try testing.expectEqual(.popup, hit.id);
    try testing.expectEqualDeep(terminal.Position{ .row = 1, .column = 2 }, hit.cell.?);
    const away: terminal.Mouse = .{ .position = .{ .row = 4, .column = 9 }, .action = .drag, .button = .left };
    try testing.expectEqual(.popup, hits.route(away).?.id);
    try testing.expectEqual(null, hits.route(away).?.cell);
    var up = away;
    up.action = .release;
    try testing.expectEqual(.popup, hits.route(up).?.id);
    try testing.expectEqual(null, hits.route(away));
    var wheel = away;
    wheel.action = .scroll_down;
    try testing.expectEqual(.under, hits.route(wheel).?.id);
}

test "a palette from hex text makes a theme that a person can read" {
    const palette: terminal.Theme.Palette = try .parse(.{ .text = "#e0e0e0", .background = "#101418", .accent = "#f80" });
    const theme: terminal.Theme = .fromPalette(palette);
    try testing.expectEqual(null, theme.check(4.5));
    try testing.expectEqualDeep(terminal.Colour{ .rgb = palette.background }, theme.selected.foreground);

    const grey: terminal.Theme = .fromPalette(try .parse(.{ .text = "#777", .background = "#666", .accent = "#f80" }));
    try testing.expectEqualStrings("text", grey.check(4.5).?.part);
    try testing.expectError(error.InvalidColour, terminal.Theme.Palette.parse(.{ .text = "red", .background = "#000", .accent = "#fff" }));
    // The built-in themes use the colours that the user of the terminal chose.
    try testing.expectEqual(null, terminal.Theme.dark.check(21));
}

test "a terminal gets the nearest colour that it shows" {
    var environ: std.process.Environ.Map = .init(testing.allocator);
    defer environ.deinit();
    try testing.expectEqual(.full, terminal.ColourDepth.detect(&environ));
    try environ.put("TERM", "xterm");
    try testing.expectEqual(.basic, terminal.ColourDepth.detect(&environ));
    try environ.put("TERM", "xterm-256color");
    try testing.expectEqual(.indexed, terminal.ColourDepth.detect(&environ));
    try environ.put("COLORTERM", "truecolor");
    try testing.expectEqual(.full, terminal.ColourDepth.detect(&environ));

    const orange: terminal.Colour = .{ .rgb = .{ .r = 255, .g = 135, .b = 0 } };
    const expected = [_]struct { terminal.ColourDepth, []const u8 }{
        .{ .full, "38;2;255;135;0" },
        .{ .indexed, "38;5;208" },
        // The nearest of the 16 to this orange is bright red.
        .{ .basic, "91" },
    };
    for (expected) |case| {
        var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 2 });
        defer screen.deinit(testing.allocator);
        screen.colour_depth = case[0];
        screen.area().print("a", .{ .foreground = orange });
        var buffer: [256]u8 = undefined;
        var out: std.Io.Writer = .fixed(&buffer);
        try screen.render(.{ .writer = &out, .mode = .escape_codes });
        try testing.expect(std.mem.find(u8, out.buffered(), case[1]) != null);
    }
}

test "colour codes of a program become styles, also when a code is cut in two" {
    var styled: terminal.StyledText = .{};
    defer styled.deinit(testing.allocator);
    try styled.appendAnsi(testing.allocator, "a\x1b[1;3");
    try styled.appendAnsi(testing.allocator, "1mred\x1b[0m b\r\n\x1b]8;;http://x\x1b\\c\x1b(0mq\x1b(Bm");
    try testing.expectEqualStrings("ared b\nc└─m", styled.text());
    try testing.expectEqual(1, styled.spans.items.len);
    const span = styled.spans.items[0];
    try testing.expectEqualStrings("red", styled.text()[span.start..span.end]);
    try testing.expect(span.style.bold);
    try testing.expectEqualDeep(terminal.Colour{ .basic = .red }, span.style.foreground);

    try styled.appendAnsi(testing.allocator, "\x1b[38;5;208mx\x1b[48;2;1;2;3my");
    const last = styled.spans.items[styled.spans.items.len - 1];
    try testing.expectEqualDeep(terminal.Colour{ .indexed = 208 }, last.style.foreground);
    try testing.expectEqualDeep(terminal.Colour{ .rgb = .{ .r = 1, .g = 2, .b = 3 } }, last.style.background);

    styled.removeStart(2);
    try testing.expectEqualStrings("ed", styled.text()[styled.spans.items[0].start..styled.spans.items[0].end]);
}

test "a text view with no wrap has line numbers, a mark and a sideways scroll" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 10 });
    defer screen.deinit(testing.allocator);
    var view: terminal.TextView = .{};
    const text = "one\ntwo two two two\nthree\nfour\nfive\nsix\nseven";
    const options: terminal.TextView.DrawOptions = .{
        .wrap = false,
        .scrollbar = null,
        .line_numbers = .{},
        .mark = .{ .line = 2, .style = .{ .bold = true } },
    };
    view.draw(screen.area(), text, options);
    try expectText(&screen, "1 one\n2 two two\n3 three\n");

    try testing.expect(view.handle(.{ .key = .{ .code = .right } }));
    screen.clear();
    view.draw(screen.area(), text, options);
    // 15 cells in a view of 8 move by 7 at most.
    try expectText(&screen, "1\n2  two two\n3\n");

    view.show(6);
    screen.clear();
    view.draw(screen.area(), text, options);
    try expectText(&screen, "5 five\n6 six\n7 seven\n");
}

test "a wrapped text view numbers each line of the text one time, far into a long text" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 8 });
    defer screen.deinit(testing.allocator);
    var view: terminal.TextView = .{};
    // More lines than the view keeps starts for, and each wraps to two.
    var text: [600 * 8]u8 = undefined;
    for (0..600) |line| @memcpy(text[line * 8 ..][0..8], "aaa bbb\n");
    const options: terminal.TextView.DrawOptions = .{ .scrollbar = null, .line_numbers = .{} };

    view.show(500);
    view.draw(screen.area(), &text, options);
    try expectText(&screen, "500 aaa\n    bbb\n");
    view.offset = 7;
    screen.clear();
    view.draw(screen.area(), &text, options);
    try expectText(&screen, "    bbb\n  5 aaa\n");
}

test "a menu opens at the click, and chooses with the mouse or the keys" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 6, .columns = 12 });
    defer screen.deinit(testing.allocator);
    const items: []const []const u8 = &.{ "Open", "Delete" };
    var menu: terminal.Menu = .{ .at = .{ .row = 1, .column = 1 } };
    try menu.draw(screen.area(), .{ .items = items });
    try expectText(&screen, "\n ╭────────╮\n │ Open   │\n │ Delete │\n ╰────────╯\n\n");

    try testing.expectEqual(.used, menu.handle(press(1, 1)));
    try testing.expectEqualDeep(terminal.Menu.Result{ .chosen = 1 }, menu.handle(press(3, 4)));
    try testing.expectEqual(.cancelled, menu.handle(press(5, 11)));
    try testing.expectEqual(.used, menu.handle(.{ .key = .{ .code = .up } }));
    try testing.expectEqualDeep(terminal.Menu.Result{ .chosen = 1 }, menu.handle(.{ .key = .{ .code = .enter } }));

    // Near the corner, it opens up and to the left.
    menu = .{ .at = .{ .row = 5, .column = 11 } };
    screen.clear();
    try menu.draw(screen.area(), .{ .items = items });
    try expectText(&screen, "\n\n  ╭────────╮\n  │ Open   │\n  │ Delete │\n  ╰────────╯\n");
}

test "a link and a curly underline reach the terminal once" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 4 });
    defer screen.deinit(testing.allocator);
    var buffer: [512]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    const output: std.Io.Terminal = .{ .writer = &out, .mode = .escape_codes };
    const style: terminal.Style = .{
        .underline = true,
        .underline_style = .curly,
        .underline_colour = .{ .indexed = 1 },
        .link = "file:///a",
    };

    screen.area().print("ab", style);
    try screen.render(output);
    try testing.expect(std.mem.find(u8, out.buffered(), "\x1b]8;id=1;file:///a\x1b\\\x1b[1;1H\x1b[4;4:3;58:5:1mab") != null);
    try testing.expect(std.mem.find(u8, out.buffered(), "\x1b]8;;\x1b\\") != null);

    // The same link in the next frame is no change.
    out.end = 0;
    screen.clear();
    screen.area().print("ab", style);
    try screen.render(output);
    try testing.expectEqualStrings("", out.buffered());

    // A terminal with plain underlines gets one, with no colour.
    screen.styled_underlines = false;
    screen.invalidate();
    try screen.render(output);
    try testing.expect(std.mem.find(u8, out.buffered(), "\x1b[4mab") != null);
    try testing.expect(std.mem.find(u8, out.buffered(), "4:3") == null);
}

test "codes of a program set the shape and colour of an underline" {
    var styled: terminal.StyledText = .{};
    defer styled.deinit(testing.allocator);
    try styled.appendAnsi(testing.allocator, "\x1b[4:3;58:2::1:2:3mx\x1b[0m");
    const style = styled.spans.items[0].style;
    try testing.expectEqual(.curly, style.underline_style);
    try testing.expect(!style.italic);
    try testing.expectEqualDeep(terminal.Colour{ .rgb = .{ .r = 1, .g = 2, .b = 3 } }, style.underline_colour);
}

test "the answers of a terminal set what it can do, and typed keys stay" {
    var capabilities: terminal.Capabilities = .{ .colour_depth = .basic };
    var replies = ("q\x1bP>|kitty(0.40)\x1b\\\x1bP1$r0;48:2:1:2:3m\x1b\\\x1b[?2026;2$y" ++
        "\x1b[?2027;0$y\x1b[?0u\x1b[?62;22c\x1b[A").*;

    try testing.expect(!capabilities.read(replies[0..20]));
    try testing.expect(capabilities.read(&replies));
    try testing.expectEqualStrings("kitty(0.40)", capabilities.name());
    try testing.expectEqual(.full, capabilities.colour_depth);
    try testing.expectEqual(.kitty, capabilities.notifications);
    try testing.expect(capabilities.styled_underlines);
    try testing.expect(capabilities.synchronized_output);
    try testing.expect(capabilities.kitty_keyboard);
    try testing.expect(!capabilities.graphemes);
    const len = terminal.Capabilities.keepTyped(&replies);
    try testing.expectEqualStrings("q\x1b[A", replies[0..len]);
}

test "an answer that comes late is not a key" {
    var buffer: [64]u8 = undefined;
    var input: terminal.Input = .init(.stdin(), &buffer);
    const reply = "\x1bP>|kitty\x1b\\";
    const parsed = input.parser.parse(reply).?;
    try testing.expectEqual(reply.len, parsed.len);
    try testing.expectEqualStrings(reply, parsed.event.?.unknown);

    // Alt with Shift and P stays a key.
    try testing.expect(input.parser.parse("\x1bPa").?.event.?.key.mods.alt);
}

test "fuzz the answers of a terminal" {
    try testing.fuzz({}, fuzzReplies, .{});
}

fn fuzzReplies(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    const bytes = buffer[0..smith.slice(&buffer)];
    var capabilities: terminal.Capabilities = .{};
    _ = capabilities.read(bytes);
    try testing.expect(terminal.Capabilities.keepTyped(bytes) <= bytes.len);
}

test "a file link and a notification have no bytes that end their code" {
    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try terminal.writeFileUri(&out, "/a b/é.zig");
    try testing.expectEqualStrings("file:///a%20b/%C3%A9.zig", out.buffered());

    out.end = 0;
    const output: std.Io.Terminal = .{ .writer = &out, .mode = .escape_codes };
    try terminal.notify(output, .rxvt, "check", "2 errors\x1b\\\x07");
    try testing.expectEqualStrings("\x1b]777;notify;check;2 errors\\\x1b\\", out.buffered());
}

test "fuzz a text view with any text" {
    try testing.fuzz({}, fuzzView, .{});
}

fn fuzzView(_: void, smith: *testing.Smith) !void {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 5 });
    defer screen.deinit(testing.allocator);
    var buffer: [128]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var styled: terminal.StyledText = .{};
    defer styled.deinit(testing.allocator);
    try styled.appendAnsi(testing.allocator, text);
    var view: terminal.TextView = .{ .offset = smith.value(u8), .column = smith.value(u8) };
    view.show(smith.value(u8));
    view.draw(screen.area(), styled.text(), .{
        .spans = styled.spans.items,
        .wrap = smith.value(bool),
        .line_numbers = .{},
        .mark = .{ .line = smith.value(u8), .style = .{ .bold = true } },
    });
    try testing.expect(view.offset <= view.total);
    // A line drawing character is longer than its letter.
    try testing.expect(view.total <= styled.text().len);
}
