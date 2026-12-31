const std = @import("std");
const shell = @import("../shell.zig");

const testing = std.testing;
const Io = std.Io;
const quote = shell.quote;

test quote {
    var buffer: [32]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try quote(.posix, &out, "it's");

    try std.testing.expectEqualStrings("'it'\\''s'", out.buffered());
}

fn expectQuote(dialect: shell.Dialect, input: []const u8, expected: []const u8) !void {
    var buffer: [128]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try shell.quote(dialect, &out, input);
    try testing.expectEqualStrings(expected, out.buffered());
}

test "an empty value is an empty word" {
    for ([_]shell.Dialect{ .posix, .bash, .fish }) |dialect| {
        try expectQuote(dialect, "", "''");
    }
}

test "posix" {
    try expectQuote(.posix, "ABC_0123-@%+=:,./", "ABC_0123-@%+=:,./");
    // zsh expands a leading `=`. A later one is safe.
    try expectQuote(.posix, "=ls", "'=ls'");
    try expectQuote(.posix, "=", "'='");
    try expectQuote(.posix, "a=ls", "a=ls");
    try expectQuote(.posix, "a b", "'a b'");
    try expectQuote(.posix, "$HOME", "'$HOME'");
    try expectQuote(.posix, "~", "'~'");
    try expectQuote(.posix, "a\nb", "'a\nb'");
    try expectQuote(.posix, "it's", "'it'\\''s'");
}

test "bash" {
    try expectQuote(.bash, "@,./_AZ", "@,./_AZ");
    try expectQuote(.bash, "=ls", "$'=ls'");
    try expectQuote(.bash, "bar", "$'bar'");
    try expectQuote(.bash, "a'b\\c", "$'a\\'b\\\\c'");
    try expectQuote(.bash, "a\tb\nc\r", "$'a\\tb\\nc\\r'");
    try expectQuote(.bash, "\x01\x7f\xc3\xa9", "$'\\x01\\x7f\\xc3\\xa9'");
}

test "fish" {
    try expectQuote(.fish, "ABC", "'ABC'");
    try expectQuote(.fish, "=ls", "'=ls'");
    try expectQuote(.fish, "it's a\\b", "'it\\'s a\\\\b'");
    try expectQuote(.fish, "one\ntwo", "'one'\\n'two'");
    try expectQuote(.fish, "\x01", "''\\X01''");
    try expectQuote(.fish, "\xc3\xa9", "''\\Xc3''\\Xa9''");
}

test "a full writer reports WriteFailed" {
    var buffer: [2]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try testing.expectError(error.WriteFailed, shell.quote(.bash, &out, "abc"));
}
