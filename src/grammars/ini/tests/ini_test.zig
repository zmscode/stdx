//! Tests of `stdx.grammars.ini`.

const std = @import("std");
const testing = std.testing;
const ini = @import("../ini.zig");
const syntax = @import("../../../syntax/syntax.zig");

const Size = enum { small, large };
const Server = struct { host: []const u8 = "localhost", port: u16 = 80, wait: ?std.Io.Duration = .zero };
const Settings = struct {
    name: []const u8,
    note: ?[]const u8 = "none",
    size: Size = .small,
    server: Server = .{},
    log: ?struct { level: u8 } = null,
};

fn parse(arena: *std.heap.ArenaAllocator, text: []const u8) !Settings {
    return ini.parse(Settings, arena.allocator(), text, .{});
}

test "a byte order mark has no column, and an f80 reads back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostic: @import("../../../syntax/syntax.zig").Diagnostic = .{};
    const Wide = struct { x: f80 = 0 };
    try testing.expectError(error.UnknownKey, ini.parse(Wide, arena.allocator(), "\xEF\xBB\xBFzz=1", .{ .diagnostic = &diagnostic }));
    try testing.expectEqual(1, diagnostic.place.column);

    var prng: std.Random.DefaultPrng = .init(0x5eed);
    var buffer: [128]u8 = undefined;
    for (0..2_000) |_| {
        const bits = prng.random().int(u63);
        const x: f80 = 1 + @as(f80, @floatFromInt(bits)) / (1 << 63);
        var out: std.Io.Writer = .fixed(&buffer);
        try ini.write(&out, Wide{ .x = x });
        try testing.expectEqual(x, (try ini.parse(Wide, arena.allocator(), out.buffered(), .{})).x);
    }
}

test "parse reads keys, sections and comments" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const settings = try parse(&arena, "\xEF\xBB\xBF" ++
        \\; a comment
        \\  name = Ada # not a comment
        \\note="  a\tb\n\"c\"\\  "  
        \\# another
        \\size=large
        \\
        \\ [ server ]
        \\host = example.org
        \\port =
        \\wait =
    );
    try testing.expectEqualStrings("Ada # not a comment", settings.name);
    try testing.expectEqualStrings("  a\tb\n\"c\"\\  ", settings.note.?);
    try testing.expectEqual(.large, settings.size);
    try testing.expectEqualStrings("example.org", settings.server.host);
    // A key with no value gives the default, and `null` to an optional.
    try testing.expectEqual(80, settings.server.port);
    try testing.expectEqual(null, settings.server.wait);
    try testing.expectEqual(null, settings.log);
}

test "parse gives defaults to what the text does not have" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const settings = try parse(&arena, "name=\r\n[log]\r\nlevel = 3");
    try testing.expectEqualStrings("", settings.name);
    try testing.expectEqualStrings("none", settings.note.?);
    try testing.expectEqual(80, settings.server.port);
    try testing.expectEqual(3, settings.log.?.level);
}

test "parse tells the line and the column of an error" {
    const cases = [_]struct { []const u8, ini.ParseError, u64, u64, []const u8 }{
        .{ "name", error.UnexpectedToken, 1, 5, "" },
        .{ "name\nx=1", error.UnexpectedToken, 1, 5, "" },
        .{ "= 1", error.UnknownByte, 1, 1, "" },
        .{ "name=a\n[server", error.UnexpectedToken, 2, 8, "" },
        .{ "name=a\n[server\n]", error.UnknownByte, 2, 8, "" },
        .{ "name=a\n[]", error.UnexpectedToken, 2, 2, "" },
        .{ "name=a\n[server] x", error.UnknownByte, 2, 10, "" },
        .{ "name=\"a", error.Unterminated, 1, 6, "" },
        .{ "name=\"a\" b", error.UnknownByte, 1, 10, "" },
        .{ "name=\"a\\q\"", error.InvalidEscape, 1, 8, "" },
        .{ "name=\"a\nb\"", error.InvalidEscape, 1, 8, "" },
        .{ "name=a\xff", error.InvalidUtf8, 1, 7, "" },
        .{ "name=a\n[none]", error.UnknownSection, 2, 2, "" },
        .{ "name=a\nnone=1", error.UnknownKey, 2, 1, "" },
        .{ "name=a\n[server]\n[server]", error.DuplicateSection, 3, 1, "server" },
        .{ "name=a\nname=b", error.DuplicateKey, 2, 1, "name" },
        .{ "size=large", error.MissingKey, 1, 11, "name" },
        .{ "name=a\n[log]", error.MissingKey, 2, 6, "level" },
        .{ "name=a\n[server]\nport = many", error.InvalidValue, 3, 8, "port" },
    };
    for (cases) |case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var diagnostic: syntax.Diagnostic = .{};
        const found = ini.parse(Settings, arena.allocator(), case[0], .{ .diagnostic = &diagnostic });

        try testing.expectError(case[1], found);
        try testing.expectEqual(case[2], diagnostic.place.line);
        try testing.expectEqual(case[3], diagnostic.place.column);
        try testing.expectEqualStrings(case[4], diagnostic.name);
        try testing.expect(diagnostic.expected.len > 0);
    }
}

test "parse skips unknown names when it may" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const settings = try ini.parse(Settings, arena.allocator(), "x=1\nname=a\n[none]\nname=b\n[server]\ny=\nport=81", .{ .allow_unknown = true });
    try testing.expectEqualStrings("a", settings.name);
    try testing.expectEqual(81, settings.server.port);
}

test "write gives keys, then sections" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try ini.write(&out.writer, Settings{
        .name = "Ada Lovelace",
        .note = "",
        .server = .{ .host = " a\n", .wait = null },
        .log = .{ .level = 2 },
    });
    try testing.expectEqualStrings(
        \\name = Ada Lovelace
        \\note = ""
        \\size = small
        \\
        \\[server]
        \\host = " a\n"
        \\port = 80
        \\wait =
        \\
        \\[log]
        \\level = 2
        \\
    , out.written());
}

test "write refuses a value that parse does not accept, and writes nothing" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();

    try testing.expectError(error.InvalidUtf8, ini.write(&out.writer, .{ .a = 1, .s = .{ .b = @as([]const u8, "\xff") } }));
    try testing.expectError(error.InvalidValue, ini.write(&out.writer, .{ .a = @as(f32, std.math.nan(f32)) }));
    try testing.expectEqualStrings("", out.written());
}

/// Writes settings, reads them back, and expects the same.
fn expectRoundTrip(settings: Settings) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(arena.allocator());
    try ini.write(&out.writer, settings);
    const found = try parse(&arena, out.written());

    try testing.expectEqualDeep(settings, found);
}

test "write and parse give the same settings" {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const alphabet = "a \t\"\\\r\n;#[]=\xc3";
    var buffer: [24]u8 = undefined;
    for (0..20_000) |_| {
        const text = buffer[0..random.uintLessThan(usize, buffer.len + 1)];
        for (text) |*byte| byte.* = alphabet[random.uintLessThan(usize, alphabet.len)];
        if (!std.unicode.utf8ValidateSlice(text)) continue;
        try expectRoundTrip(.{
            .name = text,
            .note = if (random.boolean()) text else null,
            .size = random.enumValue(Size),
            .server = .{ .host = text, .port = random.int(u16), .wait = null },
            .log = if (random.boolean()) .{ .level = random.int(u8) } else null,
        });
    }
}

test "fuzz: parse gives settings or an error" {
    try testing.fuzz({}, fuzzParse, .{});
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = parse(&arena, text) catch return;
    try expectRoundTrip(found);
}
