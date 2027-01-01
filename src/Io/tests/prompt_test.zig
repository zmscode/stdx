const std = @import("std");
const prompt = @import("../prompt.zig");

const testing = std.testing;
const Io = std.Io;

fn confirm(text: []const u8, default: prompt.Default) !bool {
    var in: Io.Reader = .fixed(text);
    var buffer: [512]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    return prompt.confirmFrom(&in, &out, "Go?", default);
}

test "ask reads one line at a time" {
    var in: Io.Reader = .fixed("Ana\r\nlast");
    var out_buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&out_buffer);
    var buffer: [8]u8 = undefined;

    try testing.expectEqualStrings("Ana", try prompt.askFrom(&in, &out, &buffer, "Name?"));
    try testing.expectEqualStrings("Name? ", out.buffered());
    try testing.expectEqualStrings("last", try prompt.askFrom(&in, &out, &buffer, "Name?"));
    try testing.expectError(error.EndOfInput, prompt.askFrom(&in, &out, &buffer, "Name?"));
}

test "ask drops the rest of a line that is too long" {
    var in: Io.Reader = .fixed("123456\nok\n");
    var out_buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&out_buffer);
    var buffer: [4]u8 = undefined;

    try testing.expectError(error.AnswerTooLong, prompt.askFrom(&in, &out, &buffer, "?"));
    try testing.expectEqualStrings("ok", try prompt.askFrom(&in, &out, &buffer, "?"));
}

test "confirm" {
    try testing.expect(try confirm("y\n", .no));
    try testing.expect(try confirm(" YES \n", .no));
    try testing.expect(!try confirm("n\n", .yes));
    try testing.expect(try confirm("\n", .yes));
    try testing.expect(!try confirm("\n", .no));
    try testing.expect(try confirm("what\ny\n", .no));
    try testing.expectError(error.EndOfInput, confirm("", .yes));
    try testing.expectError(error.InvalidAnswer, confirm("a\nb\nc\n", .yes));
}

test "choose" {
    var in: Io.Reader = .fixed("0\nx\n2\n");
    var out_buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&out_buffer);

    try testing.expectEqual(1, try prompt.chooseFrom(&in, &out, "Colour?", &.{ "red", "green" }));
    try testing.expect(std.mem.startsWith(u8, out.buffered(), "Colour?\n  1) red\n  2) green\n"));
}

test "a secret takes keys, and removes a whole character" {
    var buffer: [8]u8 = undefined;
    var secret: prompt.Secret = .{ .buffer = &buffer };

    for ([_]u21{ 'a', 0xe9 }) |point| try secret.take(.{ .key = .char(point) });
    try secret.take(.{ .key = .backspace });
    try secret.take(.{ .key = .up });
    try secret.take(.{ .text = "bc" });
    try secret.take(.{ .key = .enter });

    try testing.expect(secret.is_done);
    try testing.expectEqualStrings("abc", buffer[0..secret.len]);
    try testing.expectError(error.Interrupted, secret.take(.{ .key = .ctrl('c') }));
    try testing.expectError(error.AnswerTooLong, secret.take(.{ .text = "123456" }));
    try secret.take(.{ .key = .ctrl('u') });
    try testing.expectError(error.EndOfInput, secret.take(.{ .key = .ctrl('d') }));
}
