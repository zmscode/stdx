const std = @import("std");
const testing = std.testing;
const fast = @import("../fast.zig");
const zon = @import("../zon.zig");

const Inner = struct { a: []const u8 = "x", b: []const i32 = &.{} };
const Outer = struct {
    name: []const u8,
    port: u16 = 80,
    wide: i64 = 0,
    ratio: f64 = 1.5,
    small: f32 = 0,
    on: bool = false,
    bytes: []u8 = &.{},
    list: []const Inner = &.{},
    @"error": u8 = 0,
};

/// Reads `source` with both parsers. When the fast parser accepts it, `std.zon`
/// must accept it and give the same value. Returns `true` when the fast parser
/// accepted it.
fn check(comptime T: type, source: []const u8) !bool {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const terminated = try arena.allocator().dupeSentinel(u8, source, 0);
    const found = fast.parse(T, arena.allocator(), terminated) catch |err| switch (err) {
        error.OutOfMemory => return err,
        error.Fallback => return false,
    };
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const expected = std.zon.parse.fromSlice(T, .{
        .gpa = testing.allocator,
        .arena = arena.allocator(),
        .source = terminated,
        .diagnostics = &diagnostics,
    }) catch |err| {
        std.log.warn("std.zon refuses: {s}", .{source});
        diagnostics.log("input.zon");
        return err;
    };
    try testing.expectEqualDeep(expected, found);
    // This also tells `-0.0` from `0.0`.
    const expected_text = try zon.stringifyAlloc(arena.allocator(), expected);
    try testing.expectEqualStrings(expected_text, try zon.stringifyAlloc(arena.allocator(), found));

    return true;
}

const accepted = [_][]const u8{
    ".{ .name = \"api\" }",
    ".{.name=\"\",.port=65535,.wide=-9223372036854775808,.on=true}",
    ".{\r\n\t// a comment\r\n    .name = \"é \\n \\t \\\\ \\\" \\' \\r\", // end\n}\n//// last",
    ". { . name = \"a\" , . ratio = -0.0 , .small = 3.25e-2, }",
    ".{ .ratio = 12345678.125, .name = \"a\", .small = 7 }",
    ".{ .ratio = 1e999, .small = 1e+39, .name = \"a\" }",
    ".{ .ratio = 0.1234567890123456789, .name = \"a\" }",
    ".{ .name = \"a\", .bytes = .{ 1, 255 }, .list = .{} }",
    ".{ .name = \"a\", .list = .{ .{}, .{ .b = .{ 1, -2, }, .a = \"y\" }, } }",
    ".{ .name = \"\x80\xff\" } // \x80",
    // One rounding straight to `f32` gives another last bit than `std.zon`.
    ".{ .name = \"a\", .small = 1.0000000596046447753906250000000000001 }",
};

const refused = [_][]const u8{
    "",
    ".{}",
    ".{,}",
    ".{ .name = \"a\", }}",
    ".{ .name = \"a\" .port = 1 }",
    ".{ .name = \"a\", .name = \"b\" }",
    ".{ .name = \"a\", .other = 1 }",
    ".{ .name = \"a\", .error = 1 }",
    ".{ .name = \"a\", .port = 65536 }",
    ".{ .name = \"a\", .port = 007 }",
    ".{ .name = \"a\", .port = -0 }",
    ".{ .name = \"a\", .ratio = -0 }",
    ".{ .name = \"a\", .ratio = 1. }",
    ".{ .name = \"a\", .ratio = .5 }",
    ".{ .name = \"a\", .ratio = 1E5 }",
    ".{ .name = \"a\", .on = truex }",
    ".{ .name = \"a\", .bytes = \"raw\" }",
    ".{ .name = \"a\tb\" }",
    ".{ .name = \"a\x7fb\" }",
    ".{ .name = \"a\nb\" }",
    ".{ .name = \"a\" } // \ttab",
    ".{ .name = \"a\" } // \rreturn",
    "/// document\n.{ .name = \"a\" }",
    "//! document\n.{ .name = \"a\" }",
    ".{ .name = \"a\" }\x00",
};

/// Forms that `std.zon` reads and the fast parser leaves to it.
const left_to_std = [_][]const u8{
    ".{ .name = \"a\", .port = 0x50 }",
    ".{ .name = \"a\", .port = 8_080 }",
    ".{ .name = \"a\", .port = 'P' }",
    ".{ .name = \"a\", .@\"error\" = 1 }",
    ".{ .name = \"\\x41\\u{e9}\" }",
    ".{ .name = \\\\line\n }",
    ".{ .name = \"a\", .ratio = inf }",
};

test "the fast parser gives the values of std.zon" {
    for (accepted) |source| try testing.expect(try check(Outer, source));
}

test "the fast parser leaves wrong and rare texts to std.zon" {
    for (refused) |source| try testing.expect(!try check(Outer, source));
    for (left_to_std) |source| {
        try testing.expect(!try check(Outer, source));
        const parsed = try zon.parse(Outer, testing.allocator, source, .{});
        parsed.deinit();
    }
}

const Colour = enum(u8) { red, green, null, true, @"error" };
const Shape = union(enum) { none, dot: void, radius: f32, box: Inner, colour: Colour, next: ?u8, @"error": u8 };
const Rich = struct {
    colour: Colour = .red,
    shape: Shape = .none,
    shapes: []const Shape = &.{},
    limit: ?u16 = 3,
    inner: ?Inner = null,
    pair: struct { u8, []const u8 } = .{ 0, "" },
    triple: [3]i16 = @splat(0),
    ended: [2:7]u8 = @splat(0),
    empty: [0]u8 = .{},
    optionals: []const ?Colour = &.{},
};

const rich_accepted = [_][]const u8{
    ".{}",
    ".{ .colour = .green, .shape = .none, .limit = null }",
    ".{ .colour = .\t\r\n red }",
    ".{ .colour = . // c\n null, .shape = .{ .colour = .true } }",
    ".{ .shape = .dot, .inner = .{}, .limit = 65535, }",
    ".{ .shape = .{ .radius = 2.5, }, .shapes = .{ .none, .{ .box = .{ .a = \"z\" } }, .{ .next = null } } }",
    ". { . shape = . { . next = 4 } , . pair = . { 1 , \"a\" , } }",
    ".{ .triple = .{ 1, -2, 3 }, .ended = .{ 4, 5 }, .empty = .{} }",
    ".{ .optionals = .{ null, .red, null } }",
};

const rich_refused = [_][]const u8{
    ".{ .colour = .blue }",
    ".{ .colour = red }",
    ".{ .colour = .error }",
    ".{ .colour = 1 }",
    ".{ .shape = .radius }",
    ".{ .shape = .{ .none = {} } }",
    ".{ .shape = .{ .dot = .{} } }",
    ".{ .shape = .{} }",
    ".{ .shape = .{ .error = 1 } }",
    ".{ .shape = .{ .radius = 1, .next = 2 } }",
    ".{ .limit = nul }",
    ".{ .limit = nullx }",
    ".{ .pair = .{ 1 } }",
    ".{ .pair = .{ 1, \"a\", 2 } }",
    ".{ .pair = .{} }",
    ".{ .triple = .{ 1, 2 } }",
    ".{ .triple = .{ 1, 2, 3, 4 } }",
    ".{ .triple = .{ .a = 1 } }",
    ".{ .empty = .{ 1 } }",
};

/// Pieces that damage the text of a `Rich`.
const rich_pieces = [_][]const u8{
    ".red",  ".none", ".dot", ".radius", ".next",  ".box",   ".error", ".null", ".true",
    "null",  ".@",    ".{}",  ".{",      "}",      ",",      "=",      ".",     " ",
    "// \n", "\"x\"", "1",    "-",       ".shape", ".limit", "{",      "x",     "_",
};

test "the fast parser reads enums, unions, optionals, tuples and arrays as std.zon does" {
    for (rich_accepted) |source| try testing.expect(try check(Rich, source));
    for (rich_refused) |source| try testing.expect(!try check(Rich, source));
}

test "damaged texts of these types give the same result with both parsers" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var buffer: [512]u8 = undefined;
    for (0..20_000) |turn| {
        const seed = rich_accepted[turn % rich_accepted.len];
        var text: std.ArrayList(u8) = .initBuffer(&buffer);
        text.appendSliceAssumeCapacity(seed);
        for (0..1 + random.uintLessThan(usize, 3)) |_| {
            const at = random.uintAtMost(usize, text.items.len);
            const piece = rich_pieces[random.uintLessThan(usize, rich_pieces.len)];
            const cut = @min(random.uintLessThan(usize, 5), text.items.len - at);
            try text.replaceRangeBounded(at, cut, piece);
        }
        _ = try check(Rich, text.items);
    }
}

test "the fast parser reads a union with no tag" {
    const Value = union { int: u8, flag: bool };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = try fast.parse(Value, arena.allocator(), ".{ .int = 4 }");
    try testing.expectEqual(4, found.int);
    try testing.expectError(error.Fallback, fast.parse(Value, arena.allocator(), ".int"));
}

const Packed = packed struct { low: u3 = 0, on: bool = false, high: u12 = 0 };
const External = extern struct { a: u8 = 0, b: u32 = 0 };
const Rare = struct {
    one: *const u32 = &0,
    deep: ?*const Inner = null,
    name: [:0]const u8 = "",
    names: []const [:0]const u8 = &.{},
    open: [:0]u8 = &sentinel_bytes,
    ended: [:7]const u8 = &.{},
    numbers: [:0]const u16 = &.{},
    wide: []align(8) const u8 = &.{},
    aligned: []align(4) const u16 = &.{},
    vector: @Vector(3, i16) = @splat(0),
    flags: @Vector(2, bool) = @splat(false),
    comptime kind: u8 = 7,
    pair: struct { u8, comptime u8 = 2 } = .{ 0, 2 },
    bits: Packed = .{},
    external: External = .{},
};

var sentinel_bytes: [0:0]u8 = .{};

const rare_accepted = [_][]const u8{
    ".{}",
    ".{ .one = 4, .deep = .{ .a = \"d\" }, .name = \"ab\", .names = .{ \"\", \"c\\n\" } }",
    ".{ .deep = null, .open = .{ 1, 2 }, .ended = .{ 3 }, .numbers = .{ 1, 2, } }",
    ".{ .wide = .{ 1 }, .aligned = .{}, .vector = .{ 1, -2, 3 }, .flags = .{ true, false } }",
    ".{ .pair = .{ 5 }, .bits = .{ .high = 4095, .low = 7, .on = true }, .external = .{ .b = 9 } }",
};

const rare_refused = [_][]const u8{
    ".{ .kind = 7 }",
    ".{ .kind = 8 }",
    ".{ .pair = .{ 5, 2 } }",
    ".{ .pair = .{} }",
    ".{ .open = \"ab\" }",
    ".{ .ended = \"ab\" }",
    ".{ .wide = \"ab\" }",
    ".{ .vector = .{ 1, 2 } }",
    ".{ .bits = .{ .low = 8 } }",
    ".{ .one = null }",
};

/// Pieces that damage the text of a `Rare`.
const rare_pieces = [_][]const u8{
    ".kind", ".pair", ".one",  ".{",     "}",     ",", "=", "\"ab\"", "null",
    "0",     "7",     "8",     "-",      "true",  " ", ".", "\\x00",  ".low",
    ".open", ".name", ".wide", ".ended", ".bits",
};

test "the fast parser reads pointers, vectors, sentinels and packed types as std.zon does" {
    for (rare_accepted) |source| try testing.expect(try check(Rare, source));
    for (rare_refused) |source| try testing.expect(!try check(Rare, source));
}

test "damaged texts of the rare types give the same result with both parsers" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var buffer: [512]u8 = undefined;
    for (0..20_000) |turn| {
        const seed = rare_accepted[turn % rare_accepted.len];
        var text: std.ArrayList(u8) = .initBuffer(&buffer);
        text.appendSliceAssumeCapacity(seed);
        for (0..1 + random.uintLessThan(usize, 3)) |_| {
            const at = random.uintAtMost(usize, text.items.len);
            const piece = rare_pieces[random.uintLessThan(usize, rare_pieces.len)];
            const cut = @min(random.uintLessThan(usize, 5), text.items.len - at);
            try text.replaceRangeBounded(at, cut, piece);
        }
        _ = try check(Rare, text.items);
    }
}

/// A type with many fields of long names, as the settings of a large tool have.
const Large = large: {
    @setEvalBranchQuota(100_000);
    var names: [300][]const u8 = undefined;
    for (&names, 0..) |*name, index| name.* = std.fmt.comptimePrint("a_setting_with_a_long_name_{d}", .{index});
    const value: ?u8 = 0;

    break :large @Struct(.auto, null, &names, &@splat(?u8), &@splat(.{ .default_value_ptr = &value }));
};

test "the fast parser compiles for a large type" {
    const parsed = try zon.parse(Large, testing.allocator, ".{ .a_setting_with_a_long_name_299 = 4 }", .{});
    defer parsed.deinit();
    try testing.expectEqual(4, parsed.value.a_setting_with_a_long_name_299);
}

test "parse keeps unknown fields and errors as std.zon does" {
    const source = ".{ .name = \"a\", .other = 1 }";
    const parsed = try zon.parse(Outer, testing.allocator, source, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try testing.expectEqualStrings("a", parsed.value.name);
    try testing.expectError(error.ParseZon, zon.parse(Outer, testing.allocator, source, .{}));
}

/// Pieces of ZON that a damaged text gets.
const pieces = [_][]const u8{
    ".",     "{",    "}",    ",",    "=",    " ",     "\"",                   "\\",   "/",
    "//",    "///",  "\n",   "\r",   "\t",   "0",     "1",                    "9",    "-",
    "+",     "_",    "e",    "x",    "'",    "@",     "true",                 "null", ".{",
    ".name", "\x00", "\x7f", "\x80", "\xff", "error", "99999999999999999999", "inf",
};

test "damaged texts give the same result with both parsers" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var buffer: [512]u8 = undefined;
    for (0..20_000) |turn| {
        const seed = accepted[turn % accepted.len];
        var text: std.ArrayList(u8) = .initBuffer(&buffer);
        text.appendSliceAssumeCapacity(seed);
        for (0..1 + random.uintLessThan(usize, 4)) |_| {
            const at = random.uintAtMost(usize, text.items.len);
            const piece = pieces[random.uintLessThan(usize, pieces.len)];
            const cut = @min(random.uintLessThan(usize, 3), text.items.len - at);
            try text.replaceRangeBounded(at, cut, piece);
        }
        _ = try check(Outer, text.items);
    }
}

test "fuzz the fast parser against std.zon" {
    try testing.fuzz({}, fuzzParse, .{});
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    _ = try check(Outer, text);
}
