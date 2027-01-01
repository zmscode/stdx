const std = @import("std");
const strip = @import("../Terminal/escape/strip.zig");

const testing = std.testing;

fn expectPlain(text: []const u8, expected: []const u8) !void {
    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try strip.writeWithoutEscapes(&out, text);

    try testing.expectEqualStrings(expected, out.buffered());
}

test "codes go, and text stays" {
    try expectPlain("plain\né", "plain\né");
    try expectPlain("\x1b[1;38;5;9mred\x1b[0m\n", "red\n");
    try expectPlain("\x1b]8;;https://a.b\x1b\\link\x1b]8;;\x07!", "link!");
    try expectPlain("a\x1b(Bb\x1b7c\x1b[?25l", "abc");
}

test "a code that is cut short does not take the next line" {
    try expectPlain("a\x1b", "a");
    try expectPlain("a\x1b[12", "a");
    try expectPlain("a\x1b]0;title", "a");
    try expectPlain("a\x1b[1\nb", "a\nb");
    try expectPlain("a\x1b\nb", "a\nb");
}
