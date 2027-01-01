const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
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

test "writeSafe replaces controls and bytes that are not UTF-8" {
    var fixed: Fixed = .{};
    _ = fixed.start(.no_color);

    try terminal.writeSafe(&fixed.writer, "evil\x1b[2J\tname\x7f\u{9b}\xff é世");

    try fixed.expect("evil?[2J?name??? é世");
}

test "truncate keeps whole characters" {
    var buffer: [64]u8 = undefined;
    const path = "src/trace/report.zig";

    try testing.expectEqualStrings(path, draw.truncate(&buffer, path, 20, .{}));
    try testing.expectEqualStrings("src/trace/…", draw.truncate(&buffer, path, 11, .{}));
    try testing.expectEqualStrings("…/report.zig", draw.truncate(&buffer, path, 12, .{ .cut = .start }));
    try testing.expectEqualStrings("src/t…rt.zig", draw.truncate(&buffer, path, 12, .{ .cut = .middle }));
    try testing.expectEqualStrings("src/..", draw.truncate(&buffer, path, 6, .{ .mark = ".." }));
    try testing.expectEqualStrings("", draw.truncate(&buffer, path, 0, .{}));
    try testing.expectEqualStrings("…", draw.truncate(&buffer, path, 1, .{}));
    try testing.expectEqualStrings("s", draw.truncate(&buffer, path, 1, .{ .mark = ".." }));
    // A wide character that does not fit leaves its cell empty.
    try testing.expectEqualStrings("世…", draw.truncate(&buffer, "世世世", 4, .{}));
    try testing.expectEqualStrings("…世", draw.truncate(&buffer, "世世世", 4, .{ .cut = .start }));
    try testing.expectEqualStrings("a?b", draw.truncate(&buffer, "a\nb", 3, .{}));
    // A buffer that is too small takes whole characters only.
    try testing.expectEqualStrings("世", draw.truncate(buffer[0..5], "世世世", 10, .{}));
}

test "Columns lines up cells and pads nothing after the last one" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    const table: draw.Columns = .{ .widths = &.{ 6, 5, 4 }, .alignments = &.{ .left, .right, .centre } };

    try table.header(out, &.{ "span", "self", "n" });
    try table.row(out, &.{ .{ .text = "sort" }, .{ .text = "66.6" }, .{ .text = "60" } });
    try table.row(out, &.{ .{ .text = "sort all" }, .{ .text = "" }, .{ .text = "1" } });
    try table.row(out, &.{.{ .text = "fill" }});
    try table.row(out, &.{});

    try fixed.expect(
        \\span     self   n
        \\sort     66.6   60
        \\sort …          1
        \\fill
        \\
        \\
    );
}

test "Columns styles a cell and leaves room for a drawing" {
    var fixed: Fixed = .{};
    const out = fixed.start(.escape_codes);
    const table: draw.Columns = .{ .widths = &.{ 3, 0, 4 }, .gap = 1 };

    try table.row(out, &.{ .{ .text = "a", .style = .{ .bold = true } }, .{ .text = "hidden" }, .{ .text = "b" } });
    try table.begin(out, &.{.{ .text = "a" }});
    try out.writer.writeByte('|');

    try fixed.expect("\x1b[0;1ma\x1b[0m   b\na   |");
}

test "fitWidths drops columns and then makes them narrower" {
    const rows: []const []const draw.Columns.Cell = &.{
        &.{ .{ .text = "sort all batches" }, .{ .text = "158.7 ms" }, .{ .text = "60" } },
    };
    var widths: [3]u16 = undefined;
    const may_drop: []const bool = &.{ false, false, true };

    try testing.expectEqual(0, draw.fitWidths(&widths, .{ .rows = rows, .may_drop = may_drop, .width = 80 }));
    try testing.expectEqualSlices(u16, &.{ 16, 8, 2 }, &widths);

    try testing.expectEqual(1, draw.fitWidths(&widths, .{ .rows = rows, .may_drop = may_drop, .width = 26 }));
    try testing.expectEqualSlices(u16, &.{ 16, 8, 0 }, &widths);

    try testing.expectEqual(0, draw.fitWidths(&widths, .{ .rows = rows, .width = 20 }));
    try testing.expectEqual(20, widths[0] + widths[1] + widths[2] + 4);

    try testing.expectEqual(2, draw.fitWidths(&widths, .{ .rows = rows, .width = 1 }));
    try testing.expectEqualSlices(u16, &.{ 1, 0, 0 }, &widths);

    try testing.expectEqual(2, draw.fitWidths(&widths, .{ .rows = rows, .width = 0 }));
}

test "writeBars scales from zero and shows small values" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeBars(out, &.{
        .{ .label = "sort", .value = 400, .text = "400 ms" },
        .{ .label = "fill", .value = 100, .text = "100 ms" },
        .{ .label = "batch", .value = 0.1, .text = "0.1 ms" },
        .{ .label = "none", .value = 0, .text = "0 ms" },
        .{ .label = "bad", .value = std.math.nan(f64), .text = "" },
    }, .{ .width = 24, .indent = 1 });

    try fixed.expect(
        \\ sort  ━━━━━━━━━━ 400 ms
        \\ fill  ━━╸        100 ms
        \\ batch ╸          0.1 ms
        \\ none               0 ms
        \\ bad
        \\
    );
}

test "writeBars drops the bar in a narrow space" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    const bars: []const draw.Bar = &.{.{ .label = "sort all batches", .value = 1e300, .text = "9 ms" }};

    try draw.writeBars(out, bars, .{ .width = 12 });
    try draw.writeBars(out, bars, .{ .width = 0 });
    try draw.writeBars(out, &.{}, .{ .width = 12 });

    try fixed.expect("sort a… 9 ms\n\n");
}

test "writeBars in ASCII with equal values and a max" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeBars(out, &.{ .{ .label = "a", .value = 5 }, .{ .label = "世", .value = 20 } }, .{
        .width = 7,
        .fill = .ascii,
        .max = 10,
        .mark = "..",
    });

    try fixed.expect(
        \\a  ##
        \\世 ####
        \\
    );
}

test "Tree draws the guides of each level" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    var tree: draw.Tree = .{};
    const nodes = [_]struct { usize, bool, []const u8 }{
        .{ 0, true, "batch" },
        .{ 1, false, "sort" },
        .{ 2, false, "partition" },
        .{ 2, true, "insert" },
        .{ 1, true, "fill" },
        .{ 2, true, "deep" },
        .{ 0, true, "next" },
    };
    for (nodes) |node| {
        try tree.guide(out, node[0], node[1]);
        try out.writer.print("{s}\n", .{node[2]});
    }

    try fixed.expect(
        \\batch
        \\├─ sort
        \\│  ├─ partition
        \\│  └─ insert
        \\└─ fill
        \\   └─ deep
        \\next
        \\
    );
}

test "Tree in ASCII and deeper than its limit" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    var tree: draw.Tree = .{ .guides = .ascii };

    try tree.guide(out, 1, false);
    try tree.guide(out, 1, true);
    try fixed.expect("|- `- ");

    var deep: Fixed = .{};
    try tree.guide(deep.start(.no_color), 1000, true);
    try testing.expectEqual(draw.Tree.depth_max * 3 + 2, draw.textWidth(deep.writer.buffered()));
}

test "LiveLine cuts, replaces and removes its line" {
    var fixed: Fixed = .{};
    var live: draw.LiveLine = .init(fixed.start(.escape_codes), .{ .width = 10, .is_enabled = true });

    try live.clear();
    try live.set("run {d}", .{1});
    try live.set("{s}", .{"a long\nname here"});
    try live.clear();
    try live.clear();

    try fixed.expect("\r\x1b[2Krun 1\r\x1b[2Ka long?n…\r\x1b[2K");
}

test "LiveLine that is not enabled writes nothing" {
    var fixed: Fixed = .{};
    var live: draw.LiveLine = .init(fixed.start(.escape_codes), .{ .width = 0, .is_enabled = false });

    try live.set("x", .{});
    try live.clear();

    try fixed.expect("");
}

test "writeFields lines up the values and wraps them" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeFields(out, &.{
        .{ .name = "elapsed", .value = "158.7 ms" },
        .{ .name = "n", .value = "4 threads, 3.8 busy" },
        .{ .name = "empty", .value = "" },
        .{ .name = "bad", .value = "a\x1bb" },
    }, .{ .indent = 2, .width = 22 });

    try fixed.expect(
        \\  elapsed  158.7 ms
        \\  n        4 threads,
        \\           3.8 busy
        \\  empty
        \\  bad      a?b
        \\
    );
}

test "writeFields with no width and with no room" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeFields(out, &.{}, .{});
    try draw.writeFields(out, &.{.{ .name = "a", .value = "bc d" }}, .{});
    try draw.writeFields(out, &.{.{ .name = "a", .value = "bc" }}, .{ .width = 0 });

    try fixed.expect("a  bc d\na  b\n   c\n");
}

test "Lines hang after the first line" {
    var lines: terminal.Lines = .{ .text = "one two three four", .width = 9, .hang = 3 };

    try testing.expectEqualStrings("one two", lines.next().?);
    try testing.expectEqual(0, lines.indent);
    try testing.expectEqualStrings("three", lines.next().?);
    try testing.expectEqual(3, lines.indent);
    try testing.expectEqualStrings("four", lines.next().?);
    try testing.expectEqual(null, lines.next());
}

test "a box wraps its long rows" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    const box: draw.Box = .{ .width = 9, .wrap = true, .line = .ascii };

    try draw.writeBox(out, &.{ "one two", "three", "" }, .{ .width = 9, .wrap = true, .line = .ascii });
    try box.row(out, "abc defgh");

    try fixed.expect(
        \\+-------+
        \\| one   |
        \\| two   |
        \\| three |
        \\|       |
        \\+-------+
        \\| abc   |
        \\| defgh |
        \\
    );
}

test "Screen.writeLines gives styled lines with no cursor codes" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 10 });
    defer screen.deinit(testing.allocator);
    const area = screen.area();
    area.print("a", .{ .bold = true });
    _ = area.printAt(.{ .column = 1 }, "b 世", .{});
    _ = area.printAt(.{ .row = 2, .column = 2 }, "x", .{ .foreground = .{ .rgb = .{ .r = 255, .g = 0, .b = 0 } } });

    var plain: Fixed = .{};
    try screen.writeLines(plain.start(.no_color));
    try plain.expect("ab 世\n\n  x\n");

    var colour: Fixed = .{};
    screen.colour_depth = .indexed;
    try screen.writeLines(colour.start(.escape_codes));
    try colour.expect("\x1b[0;1ma\x1b[0mb 世\n\n  \x1b[0;38;5;196mx\x1b[0m\n");
}
