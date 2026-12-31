const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const Io = std.Io;

/// A terminal that writes to `buffer`.
const Fixed = struct {
    buffer: [256]u8 = undefined,
    writer: Io.Writer = undefined,

    fn start(fixed: *Fixed, mode: Io.Terminal.Mode) Io.Terminal {
        fixed.writer = .fixed(&fixed.buffer);

        return .{ .writer = &fixed.writer, .mode = mode };
    }
};

fn expectStyled(style: terminal.Style, expected: []const u8) !void {
    var fixed: Fixed = .{};

    try terminal.writeStyled(fixed.start(.escape_codes), style, "x");

    try testing.expectEqualStrings(expected, fixed.writer.buffered());
}

test "writeStyled" {
    try expectStyled(.{}, "x");
    try expectStyled(.{ .bold = true }, "\x1b[0;1mx\x1b[0m");
    try expectStyled(
        .{ .dim = true, .italic = true, .underline = true, .strikethrough = true },
        "\x1b[0;2;3;4;9mx\x1b[0m",
    );
    try expectStyled(.{ .foreground = .{ .basic = .red } }, "\x1b[0;31mx\x1b[0m");
    try expectStyled(.{ .foreground = .{ .basic = .bright_white } }, "\x1b[0;97mx\x1b[0m");
    try expectStyled(.{ .background = .{ .basic = .black } }, "\x1b[0;40mx\x1b[0m");
    try expectStyled(.{ .background = .{ .basic = .bright_black } }, "\x1b[0;100mx\x1b[0m");
    try expectStyled(.{ .foreground = .{ .indexed = 208 } }, "\x1b[0;38;5;208mx\x1b[0m");
    try expectStyled(
        .{ .background = .{ .rgb = .{ .r = 1, .g = 2, .b = 255 } } },
        "\x1b[0;48;2;1;2;255mx\x1b[0m",
    );
}

test "writeStyled without colour writes the text only" {
    var fixed: Fixed = .{};

    try terminal.writeStyled(fixed.start(.no_color), .{ .bold = true }, "x");

    try testing.expectEqualStrings("x", fixed.writer.buffered());
}

test "writeHyperlink" {
    var fixed: Fixed = .{};

    try terminal.writeHyperlink(fixed.start(.escape_codes), "https://ziglang.org/", "Zig");

    try testing.expectEqualStrings(
        "\x1b]8;;https://ziglang.org/\x1b\\Zig\x1b]8;;\x1b\\",
        fixed.writer.buffered(),
    );
}

test "writeHyperlink without escape codes writes the text only" {
    var fixed: Fixed = .{};

    try terminal.writeHyperlink(fixed.start(.no_color), "https://ziglang.org/", "Zig");

    try testing.expectEqualStrings("Zig", fixed.writer.buffered());
}

test "writeHyperlink refuses a URI that can end the escape code" {
    for ([_]terminal.HyperlinkError![]const u8{ "", "a\x1b\\b", "a\x07", "a\nb", "a\x7f", "é" }) |item| {
        const uri = try item;
        var fixed: Fixed = .{};

        try testing.expectError(
            error.InvalidUri,
            terminal.writeHyperlink(fixed.start(.escape_codes), uri, "text"),
        );
        try testing.expectEqualStrings("", fixed.writer.buffered());
    }
}

test "copyToClipboard" {
    var fixed: Fixed = .{};

    try terminal.copyToClipboard(fixed.start(.escape_codes), "hello");

    try testing.expectEqualStrings("\x1b]52;c;aGVsbG8=\x07", fixed.writer.buffered());
}

test "copyToClipboard failures write nothing" {
    var fixed: Fixed = .{};
    const long: [terminal.clipboard_size_max + 1]u8 = @splat('a');

    try testing.expectError(
        error.NotSupported,
        terminal.copyToClipboard(fixed.start(.no_color), "hello"),
    );
    try testing.expectError(
        error.TooLong,
        terminal.copyToClipboard(fixed.start(.escape_codes), &long),
    );
    try testing.expectEqualStrings("", fixed.writer.buffered());
}

test "windowSize of a regular file is null" {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    const file = try directory.dir.createFile(testing.io, "plain", .{});
    defer file.close(testing.io);

    try testing.expectEqual(null, try terminal.windowSize(testing.io, file));
}
