//! Tests for the answer of a terminal with its clipboard.

const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;

/// Gives the parser `bytes` in parts of `step` bytes, as a slow terminal does, and
/// collects the text.
fn read(parser: *terminal.Parser, bytes: []const u8, step: usize, out: *std.Io.Writer) !void {
    var start: usize = 0;
    var end: usize = 0;
    while (start < bytes.len) {
        const rest = bytes[start..end];
        const parsed = parser.parse(rest) orelse more: {
            if (end < bytes.len) {
                end = @min(bytes.len, end + step);
                continue;
            }
            break :more parser.finish(rest);
        };
        try testing.expect(parsed.len > 0 and parsed.len <= rest.len);
        start += parsed.len;
        const event = parsed.event orelse continue;
        switch (event) {
            .text => |text| {
                try testing.expect(std.unicode.utf8ValidateSlice(text));
                try out.writeAll(text);
            },
            .key => |key| try out.print("<{t}>", .{key.code}),
            .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => try out.writeByte('?'),
        }
    }
}

fn expectText(answer: []const u8, expected: []const u8) !void {
    for ([_]usize{ 1, 3, 7, 4096 }) |step| {
        var buffer: [2048]u8 = undefined;
        var out: std.Io.Writer = .fixed(&buffer);
        var parser: terminal.Parser = .{};
        parser.expectClipboard();
        try read(&parser, answer, step, &out);
        try testing.expectEqualStrings(expected, out.buffered());
    }
}

test "the answer with the clipboard becomes text" {
    // "héllo" in base64, with both ends that a terminal can use, and no padding.
    try expectText("\x1b]52;c;aMOpbGxv\x07q", "héllo<char>");
    try expectText("\x1b]52;c;aMOpbGxv\x1b\\", "héllo");
    try expectText("\x1b]52;;aGk=\x07", "hi");
    try expectText("\x1b]52;c;aGk\x07", "hi");
    try expectText("\x1b]52;c;\x07q", "<char>");
}

test "a long clipboard comes in whole characters" {
    // The `a` puts the ends of the chunks inside characters.
    const pairs: [150]*const [5]u8 = @splat("é€");
    var text_buffer: [1 + pairs.len * 5]u8 = undefined;
    var text_writer: std.Io.Writer = .fixed(&text_buffer);
    try text_writer.writeByte('a');
    for (pairs) |pair| try text_writer.writeAll(pair);
    const text = text_buffer[0..];
    var encoded: [std.base64.standard.Encoder.calcSize(1 + 150 * 5)]u8 = undefined;
    var answer: [encoded.len + 16]u8 = undefined;
    const bytes = try std.fmt.bufPrint(&answer, "\x1b]52;c;{s}\x07", .{std.base64.standard.Encoder.encode(&encoded, text)});

    try expectText(bytes, text);
}

test "an answer that is wrong or cut gives no text, and keys go on" {
    // The first byte that is not base64 ends the answer, and is a key.
    try expectText("\x1b]52;c;!q", "<char><char>");
    try expectText("\x1b]52;c;aGk=\rq", "hi<enter><char>");
    try expectText("\x1b]52;c;=a=a\x07q", "<char>");
    try expectText("\x1b]52;c;aGk=\x1b[A", "hi<up>");
    try expectText("\x1b]52;c;aGk", "?");
}

test "without a request, ESC ] is Alt with ]" {
    var parser: terminal.Parser = .{};
    try testing.expect(parser.parse("\x1b]52;c;").?.event.?.key.mods.alt);

    parser.expectClipboard();
    try testing.expect(parser.parse("\x1b]x").?.event.?.key.mods.alt);
    try testing.expect(parser.finish("\x1b]").event.?.key.mods.alt);
}

test "fuzz an answer with the clipboard" {
    try testing.fuzz({}, fuzzAnswer, .{});
}

fn fuzzAnswer(_: void, smith: *testing.Smith) !void {
    var storage: [600]u8 = undefined;
    const start = "\x1b]52;c;";
    @memcpy(storage[0..start.len], start);
    const len = start.len + smith.slice(storage[start.len..]);
    var parser: terminal.Parser = .{};
    parser.expectClipboard();
    var index: usize = 0;
    while (index < len) {
        const rest = storage[index..len];
        const parsed = parser.parse(rest) orelse parser.finish(rest);
        try testing.expect(parsed.len > 0 and parsed.len <= rest.len);
        index += parsed.len;
    }
}

test "an answer that stops does not keep the keys" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    const handles = try std.Io.Threaded.pipe2(.{});
    const reading: std.Io.File = .{ .handle = handles[0], .flags = .{ .nonblocking = false } };
    const writing: std.Io.File = .{ .handle = handles[1], .flags = .{ .nonblocking = false } };
    defer reading.close(testing.io);
    defer writing.close(testing.io);

    var buffer: [64]u8 = undefined;
    var input: terminal.Input = .init(reading, &buffer);
    input.clipboard_timeout = .fromMilliseconds(20);
    input.parser.expectClipboard();
    try writing.writeStreamingAll(testing.io, "\x1b]52;c;aGk=");
    try testing.expectEqualStrings("hi", (try input.next(testing.io)).?.text);
    // Nothing more comes for longer than the limit. Then a key is a key.
    try testing.expectError(error.Timeout, input.nextTimeout(testing.io, .fromMilliseconds(100)));
    try writing.writeStreamingAll(testing.io, "q");
    try testing.expectEqual('q', (try input.next(testing.io)).?.key.code.char);
}
