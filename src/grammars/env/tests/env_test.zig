const std = @import("std");
const env = @import("../env.zig");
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
