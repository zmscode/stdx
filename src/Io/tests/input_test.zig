const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const corpus = @import("../../testing/testing.zig").corpus;

const testing = std.testing;
const Key = terminal.Key;
const Mouse = terminal.Mouse;

fn expectKey(bytes: []const u8, expected: Key) !void {
    var parser: terminal.Parser = .{};
    const parsed = parser.parse(bytes) orelse parser.finish(bytes);

    try testing.expectEqualDeep(terminal.Event{ .key = expected }, parsed.event.?);
    try testing.expectEqual(bytes.len, parsed.len);
}

fn expectUnknown(bytes: []const u8) !void {
    var parser: terminal.Parser = .{};
    const parsed = parser.parse(bytes) orelse parser.finish(bytes);

    try testing.expectEqualStrings(bytes, parsed.event.?.unknown);
}

test "characters and control bytes" {
    try expectKey("a", .char('a'));
    try expectKey("A", .char('A'));
    try expectKey("\u{e9}", .char(0xe9));
    try expectKey("\u{1F600}", .char(0x1F600));
    try expectKey("\r", .enter);
    try expectKey("\t", .tab);
    try expectKey("\x7f", .backspace);
    try expectKey("\x00", .ctrl(' '));
    try expectKey("\x01", .ctrl('a'));
    try expectKey("\x03", .ctrl('c'));
    try expectKey("\n", .ctrl('j'));
    try expectKey("\x1a", .ctrl('z'));
    try expectKey("\x1c", .ctrl('\\'));
    try expectKey("\x1f", .ctrl('_'));
}

test "Escape and Alt" {
    try expectKey("\x1b", .escape);
    try expectKey("\x1bb", .alt('b'));
    try expectKey("\x1b[", .alt('['));
    try expectKey("\x1bO", .alt('O'));
    try expectKey("\x1b\u{e9}", .alt(0xe9));
    try expectKey("\x1b\r", .with(.enter, .{ .alt = true }));
    try expectKey("\x1b\x03", .with(.{ .char = 'c' }, .{ .alt = true, .ctrl = true }));
}

test "arrows, editing keys and function keys" {
    try expectKey("\x1b[A", .up);
    try expectKey("\x1b[B", .down);
    try expectKey("\x1b[C", .right);
    try expectKey("\x1b[D", .left);
    try expectKey("\x1bOA", .up);
    try expectKey("\x1bOM", .enter);
    try expectKey("\x1b[H", .home);
    try expectKey("\x1b[F", .end);
    try expectKey("\x1b[1~", .home);
    try expectKey("\x1b[2~", .insert);
    try expectKey("\x1b[3~", .delete);
    try expectKey("\x1b[4~", .end);
    try expectKey("\x1b[5~", .page_up);
    try expectKey("\x1b[6~", .page_down);
    try expectKey("\x1bOP", .function(1));
    try expectKey("\x1bOR", .function(3));
    try expectKey("\x1b[15~", .function(5));
    try expectKey("\x1b[17~", .function(6));
    try expectKey("\x1b[21~", .function(10));
    try expectKey("\x1b[24~", .function(12));
    try expectKey("\x1b[Z", .with(.tab, .{ .shift = true }));
}

test "modifiers" {
    try expectKey("\x1b[1;2A", .with(.up, .{ .shift = true }));
    try expectKey("\x1b[1;3A", .with(.up, .{ .alt = true }));
    try expectKey("\x1b[1;5A", .with(.up, .{ .ctrl = true }));
    try expectKey("\x1b[1;9A", .with(.up, .{ .super = true }));
    try expectKey("\x1b[3;16~", .with(.delete, .{ .shift = true, .alt = true, .ctrl = true, .super = true }));
    try expectKey("\x1b[1;5P", .with(.{ .function = 1 }, .{ .ctrl = true }));
}

test "extended keys" {
    try expectKey("\x1b[107;9u", .super('k'));
    try expectKey("\x1b[105;5u", .ctrl('i'));
    try expectKey("\x1b[27u", .escape);
    try expectKey("\x1b[13;2u", .with(.enter, .{ .shift = true }));
    // Caps Lock is on, which is not a modifier.
    try expectKey("\x1b[99;69u", .ctrl('c'));
    try expectKey("\x1b[97:65;5:1u", .ctrl('a'));
    try expectUnknown("\x1b[57358u");
    try expectUnknown("\x1b[1114112u");
}

test "codes and bytes that are not known" {
    try expectUnknown("\x1b[9999999999A");
    try expectUnknown("\x1b[?1;2c");
    try expectUnknown("\x1b[12;40R");
    try expectUnknown("\x1b[99~");
    try expectUnknown("\x1bOx");
    try expectUnknown("\x80");
    try expectUnknown("\xff");
    try expectUnknown("\xc3");
}

test "parse waits for the rest" {
    var parser: terminal.Parser = .{};

    for ([_][]const u8{ "", "\x1b", "\x1b[", "\x1b[1;5", "\x1bO", "\xf0\x9f\x98", "\x1b\xc3" }) |bytes| {
        try testing.expectEqual(null, parser.parse(bytes));
    }
}

fn expectMouse(bytes: []const u8, expected: Mouse) !void {
    var parser: terminal.Parser = .{};
    const parsed = parser.parse(bytes).?;

    try testing.expectEqualDeep(terminal.Event{ .mouse = expected }, parsed.event.?);
}

test "mouse" {
    const position: terminal.Position = .{ .row = 4, .column = 9 };

    try expectMouse("\x1b[<0;10;5M", .{ .position = position, .action = .press, .button = .left });
    try expectMouse("\x1b[<2;10;5m", .{ .position = position, .action = .release, .button = .right });
    try expectMouse("\x1b[<33;10;5M", .{ .position = position, .action = .drag, .button = .middle });
    try expectMouse("\x1b[<35;10;5M", .{ .position = position, .action = .move, .button = .none });
    try expectMouse("\x1b[<64;10;5M", .{ .position = position, .action = .scroll_up, .button = .none });
    try expectMouse("\x1b[<65;10;5M", .{ .position = position, .action = .scroll_down, .button = .none });
    try expectMouse("\x1b[<28;10;5M", .{
        .position = position,
        .action = .press,
        .button = .left,
        .mods = .{ .shift = true, .alt = true, .ctrl = true },
    });
    try expectUnknown("\x1b[<0;0;5M");
    try expectUnknown("\x1b[<66;1;1M");
    try expectUnknown("\x1b[<128;1;1M");
}

/// A file with `bytes`, which `Input` reads to its end.
fn readAll(bytes: []const u8, keys: []Key, text: *std.Io.Writer) !usize {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    try directory.dir.writeFile(testing.io, .{ .sub_path = "input", .data = bytes });
    const file = try directory.dir.openFile(testing.io, "input", .{});
    defer file.close(testing.io);

    var buffer: [terminal.Input.buffer_len_min]u8 = undefined;
    var input: terminal.Input = .init(file, &buffer);
    var count: usize = 0;
    while (try input.next(testing.io)) |event| switch (event) {
        .key => |key| {
            keys[count] = key;
            count += 1;
        },
        .text => |part| try text.writeAll(part),
        .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => return error.TestUnexpectedResult,
    };

    return count;
}

test "Input reads codes that are on two reads, and pasted text" {
    // The buffer is short, so codes and the paste cross its end.
    const pasted = "a pasted line\r\x1b[A and more than one buffer of text \x1b[20";
    const up = "\x1b[1;5A";
    const bytes = up ++ up ++ up ++ up ++ up ++ up ++ up ++ "\x1b[200~" ++ pasted ++ "\x1b[201~" ++ "q\x1b";
    var keys: [16]Key = undefined;
    var text_buffer: [128]u8 = undefined;
    var text: std.Io.Writer = .fixed(&text_buffer);

    const count = try readAll(bytes, &keys, &text);

    try testing.expectEqual(9, count);
    for (keys[0..7]) |key| try testing.expect(key.is(.with(.up, .{ .ctrl = true })));
    try testing.expect(keys[7].is(.char('q')));
    try testing.expect(keys[8].is(.escape));
    try testing.expectEqualStrings(pasted, text.buffered());
}

fn fuzzParser(context: void, smith: *testing.Smith) !void {
    _ = context;
    var storage: [128]u8 = undefined;
    const bytes = storage[0..smith.slice(&storage)];
    var parser: terminal.Parser = .{};
    var start: usize = 0;

    while (start < bytes.len) {
        const rest = bytes[start..];
        const parsed = parser.parse(rest) orelse parser.finish(rest);
        try testing.expect(parsed.len > 0 and parsed.len <= rest.len);
        start += parsed.len;
    }
}

test "fuzz: each step of the parser uses some bytes" {
    try testing.fuzz({}, fuzzParser, .{ .corpus = corpus(&.{
        "\x1b[1;5A\x1b[<0;1;1M",
        "\x1b[200~text\x1b[201~",
        "\x1b\x1b\xf0\x9f",
    }) });
}

test "fuzz: random input" {
    var random: std.Random.DefaultPrng = .init(testing.random_seed);
    const alphabet = "\x1b\x1b\x1b[[O<;:~uMm0123459A \xc3\xa9\x80\r";

    for (0..2000) |_| {
        var bytes: [48]u8 = undefined;
        for (&bytes) |*byte| byte.* = alphabet[random.random().uintLessThan(usize, alphabet.len)];
        var parser: terminal.Parser = .{};
        var start: usize = 0;
        while (start < bytes.len) {
            const rest = bytes[start..];
            const parsed = parser.parse(rest) orelse parser.finish(rest);
            try testing.expect(parsed.len > 0 and parsed.len <= rest.len);
            start += parsed.len;
        }
    }
}
