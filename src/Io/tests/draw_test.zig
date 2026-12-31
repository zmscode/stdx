const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const draw = terminal.draw;

const testing = std.testing;
const Io = std.Io;

/// A terminal that writes to `buffer`.
const Fixed = struct {
    buffer: [2048]u8 = undefined,
    writer: Io.Writer = undefined,

    fn start(fixed: *Fixed, mode: Io.Terminal.Mode) Io.Terminal {
        fixed.writer = .fixed(&fixed.buffer);

        return .{ .writer = &fixed.writer, .mode = mode };
    }

    fn expect(fixed: *Fixed, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, fixed.writer.buffered());
    }
};

const black: terminal.Rgb = .{ .r = 0, .g = 0, .b = 0 };
const white: terminal.Rgb = .{ .r = 255, .g = 255, .b = 255 };

test "textWidth counts cells" {
    try testing.expectEqual(0, draw.textWidth(""));
    try testing.expectEqual(10, draw.textWidth("héllo 世界"));
    try testing.expectEqual(1, draw.textWidth("e\u{301}"));
    try testing.expectEqual(3, draw.textWidth("\x1b\xff\n"));
}

test "writeRepeated with and without a style" {
    var fixed: Fixed = .{};
    const out = fixed.start(.escape_codes);

    try draw.writeRepeated(out, "=", 3, .{});
    try draw.writeRepeated(out, "=", 2, .{ .bold = true });
    try draw.writeRepeated(out, "=", 0, .{ .bold = true });

    try fixed.expect("===\x1b[0;1m==\x1b[0m");
}

test "writeRepeated more than one buffer of copies" {
    var fixed: Fixed = .{};

    try draw.writeRepeated(fixed.start(.no_color), "─", 100, .{});

    try testing.expectEqual(100, draw.textWidth(fixed.writer.buffered()));
}

test "writeRule places the title" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeRule(out, 12, .{});
    try draw.writeRule(out, 12, .{ .title = "ab" });
    try draw.writeRule(out, 12, .{ .title = "ab", .alignment = .centre });
    try draw.writeRule(out, 12, .{ .title = "ab", .alignment = .right, .line = .ascii });
    try draw.writeRule(out, 8, .{ .title = "abcdefgh" });
    try draw.writeRule(out, 4, .{ .title = "ab" });
    try draw.writeRule(out, 7, .{ .title = "a世" });
    try draw.writeRule(out, 6, .{ .title = "a世" });

    try fixed.expect(
        \\────────────
        \\─ ab ───────
        \\──── ab ────
        \\------- ab -
        \\─ abcd ─
        \\────
        \\─ a世 ─
        \\─ a ──
        \\
    );
}

test "writeBox fits the text and the title" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeBox(out, &.{ "one", "世界!" }, .{});
    try draw.writeBox(out, &.{"x"}, .{ .title = "Result", .line = .double });
    try draw.writeBox(out, &.{}, .{ .line = .ascii, .padding = 0 });

    try fixed.expect(
        \\╭───────╮
        \\│ one   │
        \\│ 世界! │
        \\╰───────╯
        \\╔═ Result ═╗
        \\║ x        ║
        \\╚══════════╝
        \\++
        \\++
        \\
    );
}

test "writeBox cuts and aligns in a fixed width" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeBox(out, &.{ "ab", "abcdefgh", "a\nb", "abc世" }, .{ .width = 8, .alignment = .right });
    try draw.writeBox(out, &.{"abc"}, .{ .width = 1 });

    try fixed.expect(
        \\╭──────╮
        \\│   ab │
        \\│ abcd │
        \\│  a b │
        \\│ abc  │
        \\╰──────╯
        \\
    );
}

test "writeBox at a cell moves the cursor for each line" {
    var fixed: Fixed = .{};

    try draw.writeBox(fixed.start(.escape_codes), &.{"x"}, .{ .at = .{ .row = 1, .column = 2 }, .line = .ascii });

    try fixed.expect("\x1b[2;3H+---+\x1b[3;3H| x |\x1b[4;3H+---+");
}

test "Box writes dividers between rows" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    const box: draw.Box = .{ .width = 7, .line = .light };

    try box.top(out, "");
    try box.row(out, "a");
    try box.divider(out);
    try box.row(out, "b");
    try box.bottom(out);

    try fixed.expect(
        \\┌─────┐
        \\│ a   │
        \\├─────┤
        \\│ b   │
        \\└─────┘
        \\
    );
}

test "writeProgressBar" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    for ([_]f64{ 0, 0.5625, 0.999, 1, 2, -1, std.math.nan(f64) }) |fraction| {
        try draw.writeProgressBar(out, fraction, .{ .width = 4, .percent = true });
        try out.writer.writeByte('\n');
    }
    try draw.writeProgressBar(out, 0.5, .{ .width = 5, .fill = .ascii });

    try fixed.expect(
        \\       0%
        \\██▎   56%
        \\███▉  99%
        \\████ 100%
        \\████ 100%
        \\       0%
        \\       0%
        \\##---
    );
}

test "writeProgressBar colours the cells along its full width" {
    var fixed: Fixed = .{};

    try draw.writeProgressBar(fixed.start(.escape_codes), 0.5, .{
        .width = 4,
        .fill = .ascii,
        .gradient = .{ .stops = &.{ black, white } },
    });

    try fixed.expect("\x1b[0;38;2;0;0;0m#\x1b[0m\x1b[0;38;2;85;85;85m#\x1b[0m--");
}

test "Gradient passes through each stop" {
    const gradient: draw.Gradient = .{ .stops = &.{ black, white, black } };

    try testing.expectEqual(black, gradient.at(0, 5));
    try testing.expectEqual(128, gradient.at(1, 5).r);
    try testing.expectEqual(white, gradient.at(2, 5));
    try testing.expectEqual(black, gradient.at(4, 5));
    try testing.expectEqual(black, gradient.at(9, 5));
    try testing.expectEqual(black, gradient.at(0, 1));
    try testing.expectEqual(white, (draw.Gradient{ .stops = &.{white} }).at(3, 5));
}

test "writeGradient" {
    var fixed: Fixed = .{};

    try draw.writeGradient(fixed.start(.escape_codes), "ab", .{ .stops = &.{ black, white } }, .{});

    try fixed.expect("\x1b[0;38;2;0;0;0ma\x1b[0m\x1b[0;38;2;255;255;255mb\x1b[0m");
}

test "writeSparkline" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try draw.writeSparkline(out, &.{ 0, 1, 3, 7 }, .{});
    try draw.writeSparkline(out, &.{ 0, 14, 99 }, .{ .max = 14, .levels = .ascii });
    try draw.writeSparkline(out, &.{ 0, 0 }, .{});
    try draw.writeSparkline(out, &.{std.math.maxInt(u64)}, .{});

    try fixed.expect("▁▂▄█_@@▁▁█");
}

test "Spinner repeats its frames" {
    try testing.expectEqualStrings("/", draw.Spinner.ascii.frame(1));
    try testing.expectEqualStrings("|", draw.Spinner.ascii.frame(4));
}
