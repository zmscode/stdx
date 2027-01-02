const std = @import("std");
const env = @import("../env.zig");
const stdx_mem = @import("../../../mem/mem.zig");
const syntax = @import("../../../syntax/syntax.zig");
const Map = std.process.Environ.Map;
const testing = std.testing;

const Settings = struct {
    database_url: []const u8,
    port: u16 = 8080,
    debug: bool = false,
    name: ?[]const u8 = null,
    workers: ?u8,
};

fn expectValue(text: []const u8, expected: []const u8) !void {
    var map: Map = .init(testing.allocator);
    defer map.deinit();
    try env.parse(testing.allocator, text, &map, null);
    try testing.expectEqualStrings(expected, map.get("A").?);
}

test "load accepts a file of exactly size_max bytes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try folder.dir.writeFile(testing.io, .{ .sub_path = ".env", .data = "A=1\n" });
    var map: std.process.Environ.Map = .init(testing.allocator);
    defer map.deinit();
    const Small = struct { A: u8 };

    const exact = try env.load(Small, arena.allocator(), testing.io, &map, .{ .file = ".env", .dir = folder.dir, .size_max = 4 });
    try testing.expectEqual(1, exact.A);
    try testing.expectError(error.StreamTooLong, env.load(Small, arena.allocator(), testing.io, &map, .{ .file = ".env", .dir = folder.dir, .size_max = 3 }));
}

test "a # with no blank before it stays in the value, and export takes a tab" {
    var entries: env.Entries = .init("A=#ff8800\nexport\tB= # none\nC=\t#x\nD=a#b #c\nexported=1\n");
    defer entries.deinit(testing.allocator);
    const expected = [_][2][]const u8{ .{ "A", "#ff8800" }, .{ "B", "" }, .{ "C", "" }, .{ "D", "a#b" }, .{ "exported", "1" } };
    for (expected) |pair| {
        const entry = (try entries.next(testing.allocator)).?;
        try testing.expectEqualStrings(pair[0], entry.name);
        try testing.expectEqualStrings(pair[1], entry.value);
    }
    try testing.expectEqual(null, try entries.next(testing.allocator));
}

test "parse reads plain values, comments and export" {
    try expectValue("A=1", "1");
    try expectValue("\xEF\xBB\xBFexport A = two words \r\n", "two words");
    try expectValue("# no\n\n  A=x#y # comment\n", "x#y");
    try expectValue("A= # comment", "");
    try expectValue("A=1\nA=2\n", "2");
}

test "parse reads quotes" {
    try expectValue("A='a # \\n \"b\"' # c", "a # \\n \"b\"");
    try expectValue("A=\"a\\tb\\\"c\\q\\$\"", "a\tb\"c\\q$");
    try expectValue("A=\"one\r\ntwo\"\n", "one\ntwo");
}

test "parse tells the line and the column of a wrong one" {
    const cases = [_]struct { []const u8, env.SyntaxError, u64, u64 }{
        .{ "A=1\nB\r\n", error.MissingEquals, 2, 2 },
        // The `=` of the next line does not belong to `export`.
        .{ "export \n=1", error.MissingEquals, 1, 8 },
        .{ "1A=1", error.InvalidName, 1, 1 },
        .{ "  export =1", error.InvalidName, 1, 10 },
        .{ "A=\"x\ny\"\nB C=1", error.InvalidName, 3, 2 },
        .{ "\nA='open", error.UnterminatedQuote, 2, 3 },
        .{ "A=\"x\\", error.UnterminatedQuote, 1, 3 },
        .{ "A='x' y", error.TrailingText, 1, 7 },
        // The text is on a later line than the name of the variable.
        .{ "A=\"x\ny\" z", error.TrailingText, 2, 4 },
        // The mark at the start of a file has no column.
        .{ "\xEF\xBB\xBF1A=1", error.InvalidName, 1, 1 },
    };
    for (cases) |case| {
        var map: Map = .init(testing.allocator);
        defer map.deinit();
        var diagnostic: syntax.Diagnostic = .{};
        try testing.expectError(case[1], env.parse(testing.allocator, case[0], &map, &diagnostic));
        try testing.expectEqual(case[2], diagnostic.place.line);
        try testing.expectEqual(case[3], diagnostic.place.column);
        try testing.expect(diagnostic.expected.len > 0);
        try testing.expectEqualStrings("", diagnostic.name);
    }
}

test "parse takes escapes and line ends in quotes" {
    try expectValue("A=\"\\n\\r\\\\\\x\"", "\n\r\\\\x");
    try expectValue("A='one\r\ntwo\rthree\\'", "one\ntwo\rthree\\");
    try expectValue("A=\"a\\\r\nb\"", "a\\\nb");
}

test "read takes each field from its variable" {
    var map: Map = .init(testing.allocator);
    defer map.deinit();
    try map.put("DATABASE_URL", "");
    try map.put("PORT", "");
    try map.put("DEBUG", "true");
    try map.put("NAME", "");

    const settings = try env.read(Settings, &map, null);
    try testing.expectEqualStrings("", settings.database_url);
    try testing.expectEqual(8080, settings.port);
    try testing.expectEqual(true, settings.debug);
    try testing.expectEqual(null, settings.name);
    try testing.expectEqual(null, settings.workers);
}

test "read names the variable of an error" {
    var map: Map = .init(testing.allocator);
    defer map.deinit();
    var diagnostic: syntax.Diagnostic = .{};

    try testing.expectError(error.MissingVariable, env.read(Settings, &map, &diagnostic));
    try testing.expectEqualStrings("DATABASE_URL", diagnostic.name);

    try map.put("DATABASE_URL", "x");
    try map.put("PORT", "many");
    try testing.expectError(error.InvalidValue, env.read(Settings, &map, &diagnostic));
    try testing.expectEqualStrings("PORT", diagnostic.name);
}

test "load puts the environment over the file" {
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try folder.dir.writeFile(testing.io, .{ .sub_path = ".env", .data = "DATABASE_URL=file\nPORT=1\n" });

    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var map: Map = .init(arena.allocator());
    try map.put("PORT", "2");

    const options: env.LoadOptions = .{ .file = ".env", .dir = folder.dir };
    const settings = try env.load(Settings, arena.allocator(), testing.io, &map, options);
    try testing.expectEqualStrings("file", settings.database_url);
    try testing.expectEqual(2, settings.port);
}

test "load gives the line of a wrong value, and permits no file" {
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try folder.dir.writeFile(testing.io, .{ .sub_path = ".env", .data = "DATABASE_URL=x\n\nPORT=many\n" });

    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var map: Map = .init(arena.allocator());
    var diagnostic: syntax.Diagnostic = .{};
    var options: env.LoadOptions = .{ .file = ".env", .dir = folder.dir, .diagnostic = &diagnostic };

    try testing.expectError(error.InvalidValue, env.load(Settings, arena.allocator(), testing.io, &map, options));
    try testing.expectEqualStrings("PORT", diagnostic.name);
    try testing.expectEqual(3, diagnostic.place.line);

    options.file = "absent";
    try testing.expectError(error.MissingVariable, env.load(Settings, arena.allocator(), testing.io, &map, options));
    try testing.expectEqual(0, diagnostic.place.line);
}

test "fuzz: parse gives variables or an error" {
    try testing.fuzz({}, fuzzParse, .{});
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    var map: Map = .init(testing.allocator);
    defer map.deinit();
    env.parse(testing.allocator, buffer[0..smith.slice(&buffer)], &map, null) catch return;
}

test "read takes an IP address" {
    var map: Map = .init(testing.allocator);
    defer map.deinit();
    try map.put("BIND", "127.0.0.1:80");

    const settings = try env.read(struct { bind: std.Io.net.IpAddress }, &map, null);
    try testing.expectEqual(80, settings.bind.getPort());
}

const Level = enum(u8) { low, high, _ };
const Written = struct {
    name: []const u8,
    port: u16,
    ratio: f64,
    on: bool,
    level: Level,
    wait: std.Io.Duration,
    limit: stdx_mem.ByteSize,
    bind: std.Io.net.IpAddress,
    note: ?[]const u8 = null,
};

/// Writes settings, reads them back, and expects the same.
fn expectRoundTrip(settings: Written) !void {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try env.write(&out.writer, settings);

    var map: Map = .init(testing.allocator);
    defer map.deinit();
    try env.parse(testing.allocator, out.written(), &map, null);
    const found = try env.read(Written, &map, null);

    try testing.expectEqualStrings(settings.name, found.name);
    try testing.expectEqual(settings.port, found.port);
    try testing.expectEqual(settings.ratio, found.ratio);
    try testing.expectEqual(settings.on, found.on);
    try testing.expectEqual(settings.level, found.level);
    try testing.expectEqual(settings.wait, found.wait);
    try testing.expectEqual(settings.limit, found.limit);
    try testing.expectEqual(settings.bind.getPort(), found.bind.getPort());
    // The empty text of an optional reads back as `null`.
    const note = settings.note orelse "";
    try testing.expectEqualStrings(note, found.note orelse "");
    try testing.expectEqual(note.len == 0, found.note == null);
}

const sample: Written = .{
    .name = "",
    .port = 0,
    .ratio = 0,
    .on = false,
    .level = .low,
    .wait = .zero,
    .limit = .{ .bytes = 0 },
    .bind = .{ .ip4 = .loopback(80) },
};

test "write gives quotes only to a value that needs them" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try env.write(&out.writer, .{
        .url = "db://u:p@host:5/x",
        .empty = "",
        .name = "Ada Lovelace",
        .money = "$5 #1",
        .quote = "it's \"$x\"\n\t\\",
        .gone = @as(?u8, null),
        .none = null,
        .count = 3,
    });
    try testing.expectEqualStrings(
        \\URL=db://u:p@host:5/x
        \\EMPTY=
        \\NAME='Ada Lovelace'
        \\MONEY='$5 #1'
        \\QUOTE="it's \"\$x\"\n\t\\"
        \\COUNT=3
        \\
    , out.written());

    out.clearRetainingCapacity();
    try env.write(&out.writer, .{ .wait = std.Io.Duration.fromSeconds(90), .none = std.Io.Duration.zero });
    try testing.expectEqualStrings("WAIT=90s\nNONE=0ns\n", out.written());
}

test "write and read give the same settings" {
    try expectRoundTrip(sample);
    try expectRoundTrip(.{
        .name = " #'\"\\\r\n\t$`\x00\xEF\xBB\xBF ",
        .port = 65535,
        .ratio = -1.5e-300,
        .on = true,
        .level = .high,
        .wait = .{ .nanoseconds = -90_061_000_000_007 },
        .limit = .{ .bytes = std.math.maxInt(u64) },
        .bind = .{ .ip4 = .loopback(65535) },
        .note = "a",
    });

    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const alphabet = "a \t#'\"\\$=\r\n\xEF\xBB\xBF";
    var buffer: [24]u8 = undefined;
    for (0..5_000) |_| {
        const text = buffer[0..random.uintLessThan(usize, buffer.len + 1)];
        for (text) |*byte| byte.* = alphabet[random.uintLessThan(usize, alphabet.len)];
        var settings = sample;
        settings.name = text;
        settings.note = text;
        settings.port = random.int(u16);
        settings.wait = .{ .nanoseconds = random.int(i64) };
        settings.limit = .{ .bytes = random.int(u64) >> random.int(u6) };
        const ratio: f64 = @bitCast(random.int(u64));
        settings.ratio = if (std.math.isFinite(ratio)) ratio else 1;
        try expectRoundTrip(settings);
    }
}

test "write refuses a value that read does not accept, and writes nothing" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    const Row = struct { first: u8 = 1, ratio: f32 = 0, level: Level = .low };

    for ([_]Row{
        .{ .ratio = std.math.nan(f32) },
        .{ .ratio = -std.math.inf(f32) },
        .{ .level = @fromBackingInt(7) },
    }) |row| {
        try testing.expectError(error.InvalidValue, env.write(&out.writer, row));
    }
    const Wide = struct {
        pub fn format(_: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
            try writer.splatByteAll('x', env.value_len_max + 1);
        }
    };
    try testing.expectError(error.ValueTooLong, env.write(&out.writer, .{ .a = 1, .wide = Wide{} }));
    try testing.expectEqualStrings("", out.written());
}

test "fuzz: write and parse give the same text" {
    try testing.fuzz({}, fuzzWrite, .{});
}

fn fuzzWrite(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    var settings = sample;
    settings.name = buffer[0..smith.slice(&buffer)];
    try expectRoundTrip(settings);
}
