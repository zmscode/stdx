const std = @import("std");
const json = @import("../json.zig");
const testing = std.testing;

fn expectBlank(text: []const u8, expected: []const u8) !void {
    const copy = try testing.allocator.dupe(u8, text);
    defer testing.allocator.free(copy);
    try json.blankComments(copy, null);
    try testing.expectEqualStrings(expected, copy);
}

test "blankComments replaces comments and keeps line breaks" {
    try expectBlank("1 // a\n2", "1     \n2");
    try expectBlank("1 // a\r\n2", "1     \r\n2");
    try expectBlank("[/* a\r\nb */1]", "[    \r\n    1]");
    try expectBlank("// only", "       ");
    try expectBlank("/**/1/***/", "    1     ");
    try expectBlank("\xEF\xBB\xBF{}", "   {}");
}

test "blankComments keeps strings" {
    try expectBlank("\"// no\"", "\"// no\"");
    try expectBlank("\"/* no */\"", "\"/* no */\"");
    try expectBlank("\"a\\\" // no\"", "\"a\\\" // no\"");
    try expectBlank("\"a\\\\\" // yes", "\"a\\\\\"       ");
    try expectBlank("\",]\"", "\",]\"");
    try expectBlank("\"open // no", "\"open // no");
    try expectBlank("\"open\\", "\"open\\");
}

test "blankComments removes only a comma after a value" {
    try expectBlank("[1,]", "[1 ]");
    try expectBlank("{\"a\":{},}", "{\"a\":{} }");
    try expectBlank("[\"a\", // b\n]", "[\"a\"      \n]");
    try expectBlank("[true,/* c */]", "[true        ]");
    try expectBlank("[,]", "[,]");
    try expectBlank("{,}", "{,}");
    try expectBlank("[1,,]", "[1,,]");
    try expectBlank("{\"a\":,}", "{\"a\":,}");
    try expectBlank("1,", "1,");
}

test "blankComments tells where a comment has no end" {
    var diagnostic: json.Diagnostic = .{};
    var text = "{\n  /* open *".*;
    try testing.expectError(error.UnterminatedComment, json.blankComments(&text, &diagnostic));
    try testing.expectEqual(2, diagnostic.line);
    try testing.expectEqual(3, diagnostic.column);

    var shortest = "/*/".*;
    try testing.expectError(error.UnterminatedComment, json.blankComments(&shortest, null));
}

const Settings = struct { name: []const u8, port: u16 = 8080, tags: []const []const u8 = &.{} };

test "parse reads JSONC into a struct" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var text =
        \\{
        \\  // The name of the server.
        \\  "name": "lamp",
        \\  "tags": ["a", "b",], /* two */
        \\}
    .*;
    const settings = try json.parse(Settings, arena.allocator(), &text, .{});
    // The result does not point into the text.
    @memset(&text, 0);

    try testing.expectEqualStrings("lamp", settings.name);
    try testing.expectEqual(8080, settings.port);
    try testing.expectEqualStrings("b", settings.tags[1]);
}

test "parse in the json dialect refuses comments and trailing commas" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const options: json.ParseOptions = .{ .dialect = .json };

    try testing.expectError(error.SyntaxError, json.parse(u8, a, "1 // a", options));
    try testing.expectError(error.SyntaxError, json.parse([]u8, a, "[1,]", options));
    try testing.expectError(error.SyntaxError, json.parse([]u8, a, "[,]", .{}));
    try testing.expectError(error.UnexpectedEndOfInput, json.parse(u8, a, "// none", .{}));
}

test "parse gives the line of the original text" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostic: json.Diagnostic = .{};
    const text = "{\n/* one\ntwo */\n\"name\": \"x\",\n\"colour\": 1 }";

    try testing.expectError(error.UnknownField, json.parse(Settings, arena.allocator(), text, .{
        .diagnostic = &diagnostic,
    }));
    try testing.expectEqual(5, diagnostic.line);

    const settings = try json.parse(Settings, arena.allocator(), text, .{ .ignore_unknown_fields = true });
    try testing.expectEqualStrings("x", settings.name);
}

fn expectJson(text: []const u8, expected: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(expected, try json.fromJson5(arena.allocator(), text, null));
}

fn expectRefused(text: []const u8, expected: anyerror) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const options: json.ParseOptions = .{ .dialect = .json5 };
    try testing.expectError(expected, json.parse(std.json.Value, arena.allocator(), text, options));
}

test "fromJson5 translates strings" {
    try expectJson("'a\"b'", "\"a\\\"b\"");
    try expectJson("'\\'\\x41\\v\\0\\q'", "\"'\\u0041\\u000b\\u0000q\"");
    try expectJson("'a\\\nb\\\r\nc\\\u{2028}d'", "\"abcd\"");
    try expectJson("'a\tb'", "\"a\\u0009b\"");
}

test "fromJson5 keeps the spaces of JSON" {
    try expectJson("\t[\r\n 1]\t", "\t[\r\n 1]\t");
    try expectJson("\x0b[1]\x0c", " [1] ");
}

test "fromJson5 translates numbers" {
    try expectJson("[+1,.5,5.,5.e2,-0x1F,+.5E-1]", "[1,0.5,5,5e2,-31,0.5E-1]");
}

test "fromJson5 translates keys, commas, comments and spaces" {
    try expectJson("{a:1,$_b:2,true:3,}", "{\"a\":1,\"$_b\":2,\"true\":3 }");
    try expectJson("{\\u0061 /* c */ :null}", "{\"\\u0061\"   :null}");
    try expectJson("[1,// a\n]\u{a0}", "[1  \n] ");
}

test "fromJson5 ends a line comment at each JSON5 line break" {
    // The separator stays as a space, so the value after it is not in the comment.
    try expectJson("[1,// a\u{2028}2]", "[1,  2]");
    try expectJson("[1,// a\u{2029}2]", "[1,  2]");
    // A trailing comma is one also when such a comment follows it.
    try expectJson("[1,// a\u{2028}]", "[1   ]");
    // Another character that starts with the same byte does not end the comment.
    try expectJson("1 // \u{2013} 2", "1  ");
    // A block comment goes past a separator.
    try expectJson("1/* \u{2028} 2 */", "1 ");
}

test "fromJson5 refuses wrong tokens" {
    const wrong = [_][]const u8{
        "abc",    "[a]", "'open", "\"a\nb\"", "01",     "0x",     "1.2.3",   ".",
        "+",      "1e",  "--1",   "'\\1'",    "'\\01'", "'\\x4'", "{a-b:1}", "/",
        "1/**/2", "[,]", "{,}",   "[1,,]",    "{a}",    "{1a:1}", "a:1",
    };
    for (wrong) |text| try expectRefused(text, error.SyntaxError);
    try expectRefused("[Infinity]", error.NonFiniteNumber);
    try expectRefused("-NaN", error.NonFiniteNumber);
    try expectRefused("/* open", error.UnterminatedComment);
}

test "parse reads JSON5 and gives the place in the original text" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostic: json.Diagnostic = .{};
    const options: json.ParseOptions = .{ .dialect = .json5, .diagnostic = &diagnostic };

    const settings = try json.parse(Settings, a, "{name: 'lamp', port: 0x50}", options);
    try testing.expectEqual(80, settings.port);

    const text = "{ // one\n name: 'a\\\nb',\n colour: 1 }";
    try testing.expectError(error.UnknownField, json.parse(Settings, a, text, options));
    try testing.expectEqual(4, diagnostic.line);
}

test "fromJson5 fuzz" {
    try testing.fuzz({}, fuzzFromJson5, .{});
}

/// No input stops the program, and valid JSON does not change.
fn fuzzFromJson5(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const result = try arena.allocator().dupe(u8, text);
    const translated = json.fromJson5(arena.allocator(), result, null) catch |err| {
        if (err == error.OutOfMemory) return err;
        try testing.expect(!try std.json.validate(testing.allocator, text));
        return;
    };
    if (try std.json.validate(testing.allocator, text)) try testing.expectEqualStrings(text, translated);
}

const Kind = enum { one, two };
const Inner = struct { x: i64 = 0, y: ?f64 = null };
const Every = struct {
    b: bool = false,
    u: u8 = 0,
    i: i32 = 0,
    big: u128 = 0,
    f: f64 = 0,
    s: []const u8 = "",
    kind: Kind = .one,
    list: []const Inner = &.{},
    pair: [2]u16 = .{ 0, 0 },
};

/// `parse` must give the value or the error of `std.json`, by each of its paths.
fn expectAsStd(comptime T: type, text: []const u8, ignore: bool) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]json.Dialect{ .json, .jsonc }) |dialect| {
        const copy = try a.dupe(u8, text);
        if (dialect == .jsonc) json.blankComments(copy, null) catch continue;
        const expected = std.json.parseFromSliceLeaky(T, a, copy, .{ .ignore_unknown_fields = ignore });
        const found = json.parse(T, a, text, .{ .dialect = dialect, .ignore_unknown_fields = ignore });
        const options: json.ParseOptions = .{ .dialect = dialect, .ignore_unknown_fields = ignore };
        const text_copy = try a.dupe(u8, text);
        const borrowed = json.parseBorrowed(T, a, text_copy, options);
        try testing.expectEqualStrings(text, text_copy);
        if (expected) |value| {
            try testing.expectEqualDeep(value, try found);
            try testing.expectEqualDeep(value, try borrowed);
        } else |err| {
            try testing.expectError(err, found);
            try testing.expectError(err, borrowed);
        }
    }
}

fn expectAsStdForEach(text: []const u8) !void {
    inline for (.{ Every, []const Inner, []const f64, []const u64, []const []const u8, f32, u8, bool }) |T| {
        try expectAsStd(T, text, false);
        try expectAsStd(T, text, true);
    }
}

const Shape = union(enum) { none, dot: void, radius: f32, box: Inner, next: ?u8, @"two words": u8 };
const Packed = packed struct { low: u3 = 0, on: bool = false, high: u12 = 0 };
const Rare = struct {
    shape: Shape = .none,
    shapes: []const Shape = &.{},
    pair: struct { u8, []const u8 } = .{ 0, "" },
    id: [4]u8 = @splat('-'),
    empty: [0]u8 = .{},
    one: *const u32 = &0,
    deep: ?*const Inner = null,
    name: [:0]const u8 = "",
    open: [:0]u8 = &sentinel_bytes,
    ended: [:7]const u8 = &.{},
    numbers: [:0]const u16 = &.{},
    vector: @Vector(3, i16) = @splat(0),
    flags: @Vector(2, bool) = @splat(false),
    bits: Packed = .{},
};

var sentinel_bytes: [0:0]u8 = .{};

const rare_texts = [_][]const u8{
    \\{}
    ,
    \\{"shape":{"none":{}},"shapes":[{"dot":{}},{"radius":2.5},{"box":{}},{"next":null},{"two words":4}]}
    ,
    \\{"shape":{"ra\u0064ius":1,},"pair":[1,"a",],"id":"ab\u0063d","empty":""}
    ,
    \\{"id":[97,98,99,100],"empty":[],"one":4,"deep":{"x":2},"name":"ab","open":"c\n"}
    ,
    \\{"ended":"ab","numbers":[1,2],"vector":[1,-2,3],"flags":[true,false],"bits":{"high":4095,"low":7}}
    ,
    \\{"ended":[1,2],"name":[97],"open":[],"id":"\u00e9ab"}
    ,
    "{\"shape\":\"none\"}",
    "{\"shape\":{}}",
    "{\"shape\":{\"none\":1}}",
    "{\"shape\":{\"none\":{\"a\":1}}}",
    "{\"shape\":{\"radius\":1,\"next\":2}}",
    "{\"shape\":{\"other\":1}}",
    "{\"pair\":[1]}",
    "{\"pair\":[1,\"a\",2]}",
    "{\"id\":\"abc\"}",
    "{\"id\":\"abcde\"}",
    "{\"vector\":[1,2]}",
    "{\"vector\":\"abc\"}",
    "{\"empty\":[,]}",
    "{\"one\":null}",
    "{\"bits\":{\"low\":8}}",
};

test "parse gives the same result as std for unions, tuples, pointers and vectors" {
    for (rare_texts) |text| {
        try expectAsStd(Rare, text, false);
        try expectAsStd(Rare, text, true);
    }
}

/// Pieces that damage the text of a `Rare`.
const rare_pieces = [_][]const u8{
    "{",       "}",      "[",        "]",        ",",       ":",       "\"",
    "\\",      " ",      "0",        "7",        "-",       "null",    "true",
    "\"dot\"", "\"id\"", "\"none\"", "\"pair\"", "\"one\"", "\\u0000", "\\u00e9",
    "{}",      "//",     "/*",       "*/",       "\xff",
};

test "damaged texts of these types give the same result as std" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var buffer: [512]u8 = undefined;
    for (0..20_000) |turn| {
        const seed = rare_texts[turn % 6];
        var text: std.ArrayList(u8) = .initBuffer(&buffer);
        text.appendSliceAssumeCapacity(seed);
        for (0..1 + random.uintLessThan(usize, 3)) |_| {
            const at = random.uintAtMost(usize, text.items.len);
            const piece = rare_pieces[random.uintLessThan(usize, rare_pieces.len)];
            const cut = @min(random.uintLessThan(usize, 4), text.items.len - at);
            try text.replaceRangeBounded(at, cut, piece);
        }
        try expectAsStd(Rare, text.items, false);
    }
}

/// Two values are the same when they have the same kinds, order and bytes.
fn expectSameValue(expected: std.json.Value, found: std.json.Value) !void {
    try testing.expectEqual(std.meta.activeTag(expected), std.meta.activeTag(found));
    switch (expected) {
        .null => {},
        .bool => |item| try testing.expectEqual(item, found.bool),
        .integer => |item| try testing.expectEqual(item, found.integer),
        // The bits tell `-0` from `0`.
        .float => |item| try testing.expectEqual(@as(u64, @bitCast(item)), @as(u64, @bitCast(found.float))),
        .number_string => |item| try testing.expectEqualStrings(item, found.number_string),
        .string => |item| try testing.expectEqualStrings(item, found.string),
        .array => |item| {
            try testing.expectEqual(item.items.len, found.array.items.len);
            for (item.items, found.array.items) |a, b| try expectSameValue(a, b);
        },
        .object => |item| {
            try testing.expectEqual(item.count(), found.object.count());
            for (item.keys(), found.object.keys()) |a, b| try testing.expectEqualStrings(a, b);
            for (item.values(), found.object.values()) |a, b| try expectSameValue(a, b);
        },
    }
}

/// Does what `expectAsStd` does, for the two types that `std` parses itself.
fn expectDynamicAsStd(text: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Map = std.json.ArrayHashMap(u16);
    for ([_]json.Dialect{ .json, .jsonc }) |dialect| {
        const copy = try a.dupe(u8, text);
        if (dialect == .jsonc) json.blankComments(copy, null) catch continue;
        const options: json.ParseOptions = .{ .dialect = dialect };
        if (std.json.parseFromSliceLeaky(std.json.Value, a, copy, .{})) |expected| {
            try expectSameValue(expected, try json.parse(std.json.Value, a, text, options));
        } else |err| {
            try testing.expectError(err, json.parse(std.json.Value, a, text, options));
        }
        if (std.json.parseFromSliceLeaky(Map, a, copy, .{})) |expected| {
            const found = try json.parse(Map, a, text, options);
            try testing.expectEqual(expected.map.count(), found.map.count());
            for (expected.map.keys(), found.map.keys()) |x, y| try testing.expectEqualStrings(x, y);
            try testing.expectEqualSlices(u16, expected.map.values(), found.map.values());
        } else |err| {
            try testing.expectError(err, json.parse(Map, a, text, options));
        }
    }
}

const dynamic_texts = [_][]const u8{
    "{}",
    "[]",
    "{\"a\":1,\"b\":2}",
    "[null,true,false,0,-0,1.5,-2e3,1e999,9223372036854775807,9223372036854775808,\"x\\n\"]",
    "{\"a\":{\"b\":[{},[],{\"c\":\"d\"}]},}",
    "[1, // one\n 2 /* two */,]",
    "{\"a\":1,\"a\":2}",
    "[,]",
    "{,}",
    "[-]",
    "[01]",
    "tru",
    "",
};

test "parse gives the same values as std for a value of any type" {
    for (dynamic_texts) |text| try expectDynamicAsStd(text);

    // A text with more open lists than the fast parser takes.
    const deep: [200]u8 = @as([100]u8, @splat('[')) ++ @as([100]u8, @splat(']'));
    try expectDynamicAsStd(&deep);

    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var buffer: [512]u8 = undefined;
    for (0..20_000) |turn| {
        const seed = dynamic_texts[turn % 6];
        var text: std.ArrayList(u8) = .initBuffer(&buffer);
        text.appendSliceAssumeCapacity(seed);
        for (0..1 + random.uintLessThan(usize, 3)) |_| {
            const at = random.uintAtMost(usize, text.items.len);
            const piece = rare_pieces[random.uintLessThan(usize, rare_pieces.len)];
            const cut = @min(random.uintLessThan(usize, 4), text.items.len - at);
            try text.replaceRangeBounded(at, cut, piece);
        }
        try expectDynamicAsStd(text.items);
    }
}

test "parse gives the same result as std for a UUID" {
    const Uuid = @import("../../uuid/Uuid.zig");
    const Body = struct { id: Uuid, parent: ?Uuid = null, all: []const Uuid = &.{} };
    const id = "\"017f22e2-79b0-7cc3-98c4-dc0c0c07398f\"";
    const texts = [_][]const u8{
        "{\"id\":" ++ id ++ "}",
        "{\"id\":" ++ id ++ ",\"parent\":null,\"all\":[" ++ id ++ "," ++ id ++ "]}",
        "{\"id\":\"017F22E2-79B0-7CC3-98C4-DC0C0C07398F\"}",
        "{\"id\":\"\\u003017f22e2-79b0-7cc3-98c4-dc0c0c07398f\"}",
        "{\"id\":\"017f22e2\"}",
        "{\"id\":null}",
        "{\"id\":1}",
    };
    for (texts) |text| try expectAsStd(Body, text, false);

    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var buffer: [512]u8 = undefined;
    for (0..20_000) |turn| {
        var text: std.ArrayList(u8) = .initBuffer(&buffer);
        text.appendSliceAssumeCapacity(texts[turn % 4]);
        for (0..1 + random.uintLessThan(usize, 3)) |_| {
            const at = random.uintAtMost(usize, text.items.len);
            const piece = rare_pieces[random.uintLessThan(usize, rare_pieces.len)];
            const cut = @min(random.uintLessThan(usize, 3), text.items.len - at);
            try text.replaceRangeBounded(at, cut, piece);
        }
        try expectAsStd(Body, text.items, false);
    }
}

test "parse gives the same result as std for hard texts" {
    const texts = [_][]const u8{
        \\{"b":true,"u":255,"i":-2147483648,"big":340282366920938463463374607431768211455}
        ,
        \\{"f":-0.0,"s":"a\n\"\\\/\u00e9\u20ac\ud83d\ude00","kind":"two","pair":[1,2]}
        ,
        \\{"pair":[1,2,],"list":[{"x":1,"y":null,},],}
        ,
        \\{"y":1,"x":2}
        ,
        \\{"x":1,"x":2}
        ,
        \\{"unknown":{"a":[1,{"b":null},[],{}],},"u":1}
        ,
        \\{"unknown":[1,2}
        ,
        \\{"s":"\ud800"}
        ,
        \\{"s":"\udc00"}
        ,
        \\{"s":[104,105],"kind":1,"u":"7","f":"inf"}
        ,
        "\xEF\xBB\xBF[1, // one\r\n 2 /* two */,]",
        "[123456789012345.6, 0.1234567890123456, 1e400, -0, 9007199254740993]",
        "[18446744073709551615, 18446744073709551616]",
        "[1.0, 2e2]",
        "[01]",
        "[1,]",
        "[,]",
        "[\"a\xff\"]",
        "[\"a\x01\"]",
        "true false",
        "-0",
        "",
    };
    for (texts) |text| try expectAsStdForEach(text);
}

/// Tells if `part` is a part of the bytes of `whole`.
fn pointsInto(part: []const u8, whole: []const u8) bool {
    const at = @intFromPtr(part.ptr);
    return at >= @intFromPtr(whole.ptr) and at + part.len <= @intFromPtr(whole.ptr) + whole.len;
}

test "parseBorrowed points into the text, except for escapes and mutable strings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const T = struct { plain: []const u8, escaped: []const u8, mutable: []u8 };
    const text =
        \\{"plain":"lamp","escaped":"a\tb\u00e9c","mutable":"desk"}
    ;

    const found = try json.parseBorrowed(T, a, text, .{});
    try testing.expect(pointsInto(found.plain, text));
    try testing.expect(!pointsInto(found.escaped, text));
    try testing.expect(!pointsInto(found.mutable, text));
    try testing.expectEqualStrings("a\tb\u{e9}c", found.escaped);
    try testing.expectEqualStrings("desk", found.mutable);
}

test "parse gives the same result as std for strings of each length" {
    // The stop byte moves past the bytes that are read one at a time, and past a block.
    const stops = [_][]const u8{ "", "\\n", "\\u20ac", "\x01", "\xff", "\u{e9}", "\"" };
    const filler: [48]u8 = @splat('x');
    var buffer: [128]u8 = undefined;
    for (0..48) |length| {
        for (stops) |stop| {
            const text = try std.fmt.bufPrint(&buffer, "[\"{s}{s}tail\"]", .{ filler[0..length], stop });
            try expectAsStd([]const []const u8, text, false);
        }
    }
}

test "parse gives the same result as std for spaces and cut keys" {
    const texts = [_][]const u8{
        "{\"x\" :1}",
        "{\"x\"\n:\t1 , \"y\" : null}",
        "{\"x\"/* a */:1}",
        "{/* a */\"x\":/* b */1//c\n}",
        "{\"x\"1}",
        "{\"x\"::1}",
        "{\"x\":",
        "{\"x\"",
        "{\"x",
        "{\"y\":nul",
        "{\"y\":null",
        "tru",
        "[1,\x001]",
        "{\"unknown\":\"a\\q\"}",
        "{\"unknown\":\"a\\ud800\"}",
        "{\"un\\u006bnown\":1,\"\\u0078\":2}",
    };
    for (texts) |text| try expectAsStdForEach(text);
}

test "parse gives the same result as std for each byte at each place in a string" {
    const filler: [12]u8 = @splat('x');
    var buffer: [64]u8 = undefined;
    for (0..filler.len) |place| {
        for (0..256) |byte| {
            const parts = .{ filler[0..place], [_]u8{@intCast(byte)} };
            const text = try std.fmt.bufPrint(&buffer, "[\"{s}{s}yyyyyyyyyy\"]", .{ parts[0], &parts[1] });
            try expectAsStd([]const []const u8, text, false);
        }
    }
}

/// `parse` must give the same bits as `std`, so that `-0` is not `0`.
fn expectFloatAsStd(arena: std.mem.Allocator, text: []const u8) !void {
    const expected = try std.fmt.parseFloat(f64, text);
    const found = try json.parse(f64, arena, text, .{});
    try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(found)));
}

test "parse rounds numbers as std does" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const edges = [_][]const u8{
        "1e0",                   "1E+5",                    "1e-5",
        "-2.5e3",                "1e22",                    "1e23",
        "1e-22",                 "1e-23",                   "-0e5",
        "-0.0e-3",               "9007199254740992",        "9007199254740993",
        "9007199254740992e1",    "9007199254740993e-1",     "1234567890123456.7e-3",
        "1e0000005",             "1e999",                   "1e99999999999999999999",
        "0e-999",                "1e-1000",                 "12345678901234567890e-2",
        "0.1234567890123456789", "4.9406564584124654e-324",
    };
    for (edges) |text| try expectFloatAsStd(arena.allocator(), text);

    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    var buffer: [64]u8 = undefined;
    for (0..20_000) |_| {
        _ = arena.reset(.retain_capacity);
        // Each length of whole number, fraction and exponent.
        const shift: u6 = random.int(u6);
        const whole = random.int(u64) >> shift;
        const fraction = random.uintLessThan(u32, 100_000);
        const power = random.intRangeAtMost(i32, -40, 40);
        const forms = [_][]const u8{
            try std.fmt.bufPrint(&buffer, "{d}", .{whole}),
            try std.fmt.bufPrint(buffer[32..], "{d}e{d}", .{ whole >> 8, power }),
        };
        for (forms) |text| try expectFloatAsStd(arena.allocator(), text);
        const text = try std.fmt.bufPrint(&buffer, "-{d}.{d}e{d}", .{ whole >> 20, fraction, power });
        try expectFloatAsStd(arena.allocator(), text);
    }
}

test "parse fuzz" {
    try testing.fuzz({}, fuzzParse, .{});
}

/// Builds a text from parts of JSON, so that many of them are well formed.
fn fuzzParse(_: void, smith: *testing.Smith) !void {
    const parts = [_][]const u8{
        "{",        "}",        "[",       "]",     ",",       ":",     " ",     "\n",
        "\"b\"",    "\"u\"",    "\"i\"",   "\"f\"", "\"s\"",   "\"x\"", "\"y\"", "\"list\"",
        "\"pair\"", "\"kind\"", "\"two\"", "\"q\"", "true",    "false", "null",  "0",
        "1",        "-",        ".",       "e",     "9999999", "\"",    "\\",    "u",
        "d83d",     "de00",     "00e9",    "//",    "/*",      "*/",    "\xc3",  "\xa9",
    };
    var buffer: [256]u8 = undefined;
    var len: usize = 0;
    var seed: [48]u8 = undefined;
    for (seed[0..smith.slice(&seed)]) |choice| {
        const part = parts[choice % parts.len];
        if (len + part.len > buffer.len) break;
        @memcpy(buffer[len..][0..part.len], part);
        len += part.len;
    }
    try expectAsStdForEach(buffer[0..len]);
}

test "blankComments fuzz" {
    try testing.fuzz({}, fuzzBlankComments, .{});
}

/// The length and the line breaks stay, and valid JSON does not change.
fn fuzzBlankComments(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var copy: [64]u8 = undefined;
    const blanked = copy[0..text.len];
    @memcpy(blanked, text);
    json.blankComments(blanked, null) catch return;

    try testing.expectEqual(
        std.mem.countScalar(u8, text, '\n'),
        std.mem.countScalar(u8, blanked, '\n'),
    );
    if (try std.json.validate(testing.allocator, text)) try testing.expectEqualStrings(text, blanked);
}
