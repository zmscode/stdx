const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const select = @import("../select.zig");
const draw = terminal.draw;

const testing = std.testing;
const Io = std.Io;

/// A terminal that writes to `buffer`.
const Fixed = struct {
    buffer: [4096]u8 = undefined,
    writer: Io.Writer = undefined,

    fn start(fixed: *Fixed, mode: Io.Terminal.Mode) Io.Terminal {
        fixed.writer = .fixed(&fixed.buffer);

        return .{ .writer = &fixed.writer, .mode = mode };
    }

    fn expect(fixed: *Fixed, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, fixed.writer.buffered());
    }
};

test "writeDivergingBar goes left and right from the centre" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    const options: draw.DivergingOptions = .{ .width = 10, .max = 4 };

    for ([_]f64{ -2, 2, 0.1, 9, -9, std.math.nan(f64) }) |value| {
        try draw.writeDivergingBar(out, value, options);
        try out.writer.writeByte('\n');
    }
    try draw.writeDivergingBar(out, 1, .{ .width = 0, .max = 1 });
    try draw.writeDivergingBar(out, 1, .{ .width = 1, .max = 1 });
    try draw.writeDivergingBar(out, 1, .{ .width = 5, .max = 0, .glyphs = .ascii });

    try fixed.expect(
        \\  ━━│     
        \\    │━━   
        \\    │     
        \\    │━━━▶ 
        \\◀━━━│     
        \\    │     
        \\│  |  
    );
}

test "bin counts samples in equal bins" {
    var counts: [4]u64 = undefined;

    const bins = draw.bin(&.{ 0, 1, 2, 7.9, 8, std.math.inf(f64) }, &counts, .{});
    try testing.expectEqualSlices(u64, &.{ 2, 1, 0, 2 }, bins.counts);
    try testing.expectEqual(6, bins.edge(3));

    const equal = draw.bin(&.{ 5, 5 }, &counts, .{});
    try testing.expectEqualSlices(u64, &.{ 2, 0, 0, 0 }, equal.counts);

    const fixed = draw.bin(&.{ -1, 3, 100 }, &counts, .{ .min = 0, .max = 8 });
    try testing.expectEqualSlices(u64, &.{ 1, 1, 0, 1 }, fixed.counts);

    const none = draw.bin(&.{}, &counts, .{});
    try testing.expectEqualSlices(u64, &.{ 0, 0, 0, 0 }, none.counts);
    try testing.expectEqual(0, draw.bin(&.{1}, counts[0..0], .{}).counts.len);
}

test "writeHistogram shows each bin with its count" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    var counts: [3]u64 = undefined;
    const bins = draw.bin(&.{ 1, 1, 1, 1, 4 }, &counts, .{ .min = 1, .max = 4 });

    try draw.writeHistogram(out, bins, .{ .width = 16 });

    try fixed.expect(
        \\1.0 │▇▇▇▇▇▇▇▇  4
        \\2.0 │          0
        \\3.0 │▇▇        1
        \\
    );
}

test "writeRange and writeAxis share a scale" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    const options: draw.RangeOptions = .{ .width = 21, .from = 0, .to = 20, .unit = " ms" };

    try draw.writeRange(out, .{ .min = 2, .low = 5, .middle = 8, .high = 10, .max = 14 }, options);
    try out.writer.writeByte('\n');
    try draw.writeRange(out, .{ .min = -5, .low = 99, .middle = 99, .high = 99, .max = 99 }, options);
    try out.writer.writeByte('\n');
    try draw.writeAxis(out, options);

    try fixed.expect(
        \\  ├──▒▒▒┃▒▒───┤      
        \\├───────────────────┃
        \\┴─────────┴─────────┴
        \\0        10        20 ms
        \\
    );
}

test "writeSparkline with a smallest value and gaps" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeSparkline(out, &.{ 101, 108, 0, 101 }, .{ .min = 101, .gap = 0 });

    try fixed.expect("▁█ ▁");
}

test "a progress bar shows a small fraction" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeProgressBar(out, 0.001, .{ .width = 4, .fill = .line, .percent = true, .show_nonzero = true });

    try fixed.expect("╸───  <1%");
}

const Action = enum { up, open, quit };

const bindings = [_]terminal.Binding(Action){
    .{ .action = .up, .keys = &.{ .up, .char('k') }, .show = "k", .label = "move" },
    .{ .action = .open, .keys = &.{.enter}, .show = "enter", .label = "open" },
    .{ .action = .quit, .keys = &.{.char('q')}, .show = "q", .label = "quit" },
};

test "findAction gives the action of an enabled key" {
    var off = bindings;
    off[0].is_enabled = false;

    try testing.expectEqual(.up, terminal.findAction(Action, &bindings, .char('k')));
    try testing.expectEqual(null, terminal.findAction(Action, &off, .up));
    try testing.expectEqual(null, terminal.findAction(Action, &bindings, .ctrl('q')));
}

test "writeHints drops hints before the last one" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    for ([_]u16{ 40, 16, 6, 3, 0 }) |width| {
        try draw.writeHints(out, &bindings, .{ .width = width });
        try out.writer.writeByte('\n');
    }
    try draw.writeKeyHelp(out, &bindings, .{});

    try fixed.expect(
        \\k move   enter open   q quit
        \\k move   q quit
        \\q quit
        \\q …
        \\
        \\k       move
        \\enter   open
        \\q       quit
        \\
    );
}

test "Choices toggles items and leaves disabled ones" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 30 });
    defer screen.deinit(testing.allocator);
    const items = [_]terminal.Choices.Item{
        .{ .label = "fmt" },
        .{ .label = "names", .disabled = "later" },
    };
    var chosen: [2]bool = @splat(false);
    var choices: terminal.Choices = .{ .kind = .many, .chosen = &chosen };

    try testing.expectEqual(.handled, choices.handle(.char(' '), &items));
    try testing.expectEqual(.handled, choices.handle(.down, &items));
    try testing.expectEqual(.handled, choices.handle(.char(' '), &items));
    try testing.expectEqual(.accept, choices.handle(.enter, &items));
    try testing.expectEqual(.ignored, choices.handle(.char('x'), &items));
    try testing.expectEqualSlices(bool, &.{ true, false }, &chosen);

    choices.draw(screen.area(), &items, .{});
    var text: Fixed = .{};
    _ = text.start(.no_color);
    try screen.writeText(&text.writer);
    try text.expect("  [x] fmt\n> [-] names  later\n\n\n");

    var one: terminal.Choices = .{ .kind = .one, .chosen = &chosen };
    one.toggle(0, &items);
    one.toggle(0, &items);
    try testing.expectEqualSlices(bool, &.{ true, false }, &chosen);
}

test "Filter keeps the selected item while the query changes" {
    const names = [_][]const u8{ "src/trace.zig", "build.zig", "src/Trace/stats.zig" };
    var matches: [8]u32 = undefined;
    var filter: terminal.Filter = .{ .matches = &matches };

    filter.update(&names, "");
    try testing.expectEqual(3, filter.count);
    filter.list.select(2, filter.count);
    filter.update(&names, "trace");
    try testing.expectEqual(2, filter.count);
    try testing.expectEqual(2, filter.selectedItem());
    filter.update(&names, "none");
    try testing.expectEqual(null, filter.selectedItem());

    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 24 });
    defer screen.deinit(testing.allocator);
    filter.update(&names, "trace");
    filter.draw(screen.area(), &names, "trace", .{});
    var text: Fixed = .{};
    _ = text.start(.no_color);
    try screen.writeText(&text.writer);
    try text.expect("/ trace           2 of 3\n> src/trace.zig\n  src/Trace/stats.zig\n\n");
}

test "InlineView writes changed rows only and keeps lines above" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 10 });
    defer screen.deinit(testing.allocator);
    var fixed: Fixed = .{};
    var view: draw.InlineView = .{ .terminal = fixed.start(.escape_codes), .screen = &screen };

    screen.area().print("a", .{});
    try view.show();
    try fixed.expect("\x1b[2Ka\n\x1b[2K\n");

    fixed.writer.end = 0;
    _ = screen.area().printAt(.{ .row = 1 }, "b", .{});
    try view.show();
    try fixed.expect("\x1b[2F\n\x1b[2Kb\n");

    fixed.writer.end = 0;
    try view.printAbove("ok", .{});
    try fixed.expect("\x1b[2F\x1b[Jok\n\x1b[2Ka\n\x1b[2Kb\n");

    fixed.writer.end = 0;
    try view.finish(.remove);
    try view.finish(.remove);
    try fixed.expect("\x1b[2F\x1b[J");
}

test "Picker moves, toggles, cancels and leaves one line" {
    const items = [_]terminal.Choices.Item{ .{ .label = "main" }, .{ .label = "next", .disabled = "gone" } };
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    var picker: select.Picker = .{ .question = "Branch", .items = &items };

    try picker.write(out, .{ .rows = 24, .columns = 60 });
    try fixed.expect("? Branch\n> main\n  next  gone\n  ↑↓ move   enter choose   esc cancel\n");

    try testing.expect(!try picker.take(.{ .key = .down }));
    try testing.expect(!try picker.take(.{ .key = .enter }));
    try testing.expect(!try picker.take(.{ .key = .up }));
    try testing.expect(try picker.take(.{ .key = .enter }));
    try testing.expectError(error.Interrupted, picker.take(.{ .key = .escape }));
    try testing.expectError(error.EndOfInput, picker.take(.{ .key = .ctrl('d') }));

    fixed.writer.end = 0;
    try picker.finish(out, 60);
    try fixed.expect("\x1b[4F\x1b[J✓ Branch  main\n");

    var chosen: [2]bool = .{ false, false };
    var many: select.Picker = .{ .question = "Rules", .items = &items, .chosen = &chosen };
    try testing.expect(!try many.take(.{ .key = .char(' ') }));
    try testing.expect(try many.take(.{ .key = .enter }));
    try testing.expectEqualSlices(bool, &.{ true, false }, &chosen);
}

test "Picker keeps its list shorter than the window" {
    var items: [10]terminal.Choices.Item = @splat(.{ .label = "x" });
    var fixed: Fixed = .{};
    var picker: select.Picker = .{ .question = "Q", .items = &items };

    try picker.write(fixed.start(.no_color), .{ .rows = 6, .columns = 40 });

    try testing.expectEqual(5, picker.lines);
}

test "Filter keeps the end of a long query in view" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 16 });
    defer screen.deinit(testing.allocator);
    var matches: [1]u32 = undefined;
    var filter: terminal.Filter = .{ .matches = &matches };

    filter.draw(screen.area(), &.{}, "abcdefghijklmnop", .{});

    var text: Fixed = .{};
    _ = text.start(.no_color);
    try screen.writeText(&text.writer);
    try text.expect("/ …klmnop 0 of 0\n");
}

test "Screen.writeLines keeps the columns beside large text" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 10 });
    defer screen.deinit(testing.allocator);
    screen.text_scaling = true;
    _ = screen.area().printScaled("AB", 2, .{});
    _ = screen.area().printAt(.{ .column = 8 }, "|", .{});
    _ = screen.area().printAt(.{ .row = 1, .column = 8 }, "|", .{});

    var text: Fixed = .{};
    try screen.writeLines(text.start(.no_color));

    try text.expect("A B     |\n        |\n");
}
