const std = @import("std");
const csv = @import("../csv.zig");
const colour = @import("../../../colour/colour.zig");
const Io = std.Io;
const testing = std.testing;

/// The buffers and the source of one reader.
const Fixed = struct {
    source: Io.Reader = undefined,
    record: [128]u8 = undefined,
    fields: [8][]const u8 = undefined,

    fn start(fixed: *Fixed, text: []const u8, options: csv.Reader.Options) csv.Reader {
        fixed.source = .fixed(text);
        return .init(&fixed.source, .{ .record = &fixed.record, .fields = &fixed.fields }, options);
    }
};

fn expectRow(reader: *csv.Reader, expected: []const []const u8) !void {
    const row = (try reader.next()).?;
    try testing.expectEqual(expected.len, row.len);
    for (expected, row) |want, field| try testing.expectEqualStrings(want, field);
}

test "reads plain rows, with each line end and no last one" {
    var fixed: Fixed = .{};
    var reader = fixed.start("a,b,c\r\n\n,,\nd\re,f,", .{});

    try expectRow(&reader, &.{ "a", "b", "c" });
    try expectRow(&reader, &.{ "", "", "" });
    try testing.expectEqual(3, reader.line);
    try expectRow(&reader, &.{ "d\re", "f", "" });
    try testing.expectEqual(null, try reader.next());
}

test "reads quotes, and counts the lines inside them" {
    var fixed: Fixed = .{};
    var reader = fixed.start("\"a,b\",\"say \"\"hi\"\"\"\r\n\"one\ntwo\",\"\"\nlast\n\"\"\n", .{});

    try expectRow(&reader, &.{ "a,b", "say \"hi\"" });
    try expectRow(&reader, &.{ "one\ntwo", "" });
    try testing.expectEqual(2, reader.line);
    try expectRow(&reader, &.{"last"});
    try testing.expectEqual(4, reader.line);
    try expectRow(&reader, &.{""});
    try testing.expectEqual(null, try reader.next());
}

test "reads a different delimiter, and skips the byte order mark" {
    var fixed: Fixed = .{};
    var reader = fixed.start("\xEF\xBB\xBF\"a\"\tb,c\n", .{ .delimiter = '\t' });

    try expectRow(&reader, &.{ "a", "b,c" });
}

test "refuses quotes in wrong places" {
    for ([_][]const u8{ "a\"b\n", "\"a\"b\n", "\"open\n", "\"" }) |text| {
        var fixed: Fixed = .{};
        var reader = fixed.start(text, .{});
        try testing.expectError(error.InvalidQuote, reader.next());
    }
}

test "the buffers limit a row" {
    var fixed: Fixed = .{};
    var long = fixed.start(&@as([129]u8, @splat('x')), .{});
    try testing.expectError(error.RecordTooLong, long.next());

    var wide = fixed.start(&@as([8]u8, @splat(',')), .{});
    try testing.expectError(error.TooManyFields, wide.next());
}

const Size = enum { small, large };
const Item = struct {
    name: []const u8,
    count: u32 = 1,
    price: ?f32 = null,
    size: Size = .small,
    used: bool = false,
    shade: colour.Rgb = .black,
};

test "records takes each column by its name" {
    var fixed: Fixed = .{};
    var reader = fixed.start("price,extra,name,count,shade\n2.5,x,lamp,,#f80\n,x,,7,\n", .{});
    var items = try reader.records(Item);

    const lamp = (try items.next()).?;
    try testing.expectEqualStrings("lamp", lamp.name);
    try testing.expectEqual(1, lamp.count);
    try testing.expectEqual(2.5, lamp.price.?);
    try testing.expectEqual(colour.Rgb{ .r = 255, .g = 136, .b = 0 }, lamp.shade);

    const unnamed = (try items.next()).?;
    try testing.expectEqualStrings("", unnamed.name);
    try testing.expectEqual(7, unnamed.count);
    try testing.expectEqual(null, unnamed.price);
    try testing.expectEqual(null, try items.next());
}

test "records tells what is wrong" {
    var fixed: Fixed = .{};
    var none = fixed.start("", .{});
    try testing.expectError(error.MissingColumn, none.records(Item));

    var missing = fixed.start("count\n", .{});
    try testing.expectError(error.MissingColumn, missing.records(Item));

    var twice = fixed.start("name,name\n", .{});
    try testing.expectError(error.DuplicateColumn, twice.records(Item));

    var short = fixed.start("name,count\nlamp\n", .{});
    var short_items = try short.records(Item);
    try testing.expectError(error.WrongFieldCount, short_items.next());

    var bad = fixed.start("name,count\nlamp,many\n", .{});
    var bad_items = try bad.records(Item);
    try testing.expectError(error.InvalidValue, bad_items.next());
    try testing.expectEqualStrings("count", bad_items.column);
    try testing.expectEqual(2, bad.line);
}

test "writeRow quotes only the fields that need it" {
    var buffer: [128]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const writer: csv.Writer = .{ .out = &out };

    try writer.writeRow(&.{ "a", "b c", "d,e", "say \"hi\"", "f\ng" });
    try writer.writeRow(&.{""});

    try testing.expectEqualStrings("a,b c,\"d,e\",\"say \"\"hi\"\"\",\"f\ng\"\n\"\"\n", out.buffered());
}

test "writeRecord gives rows that records reads" {
    var buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const writer: csv.Writer = .{ .out = &out, .line_end = .crlf };
    const item: Item = .{ .name = "lamp, red", .price = 2.5, .size = .large, .shade = .white };

    try writer.writeHeader(Item);
    try writer.writeRecord(item);
    try testing.expectEqualStrings(
        "name,count,price,size,used,shade\r\n\"lamp, red\",1,2.5,large,false,#ffffff\r\n",
        out.buffered(),
    );

    var fixed: Fixed = .{};
    var reader = fixed.start(out.buffered(), .{});
    var items = try reader.records(Item);
    try testing.expectEqualDeep(item, (try items.next()).?);
}

test "fuzz: each input gives rows or an error" {
    try testing.fuzz({}, fuzzRead, .{});
}

fn fuzzRead(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var fixed: Fixed = .{};
    var reader = fixed.start(text, .{});

    while (reader.next() catch return) |row| try testing.expect(row.len > 0);
}

test "fuzz: the reader gives back what the writer wrote" {
    try testing.fuzz({}, fuzzRoundTrip, .{});
}

fn fuzzRoundTrip(_: void, smith: *testing.Smith) !void {
    var buffers: [2][16]u8 = undefined;
    const row = [_][]const u8{
        buffers[0][0..smith.slice(&buffers[0])],
        buffers[1][0..smith.slice(&buffers[1])],
    };

    // One field and two fields: an empty single field is a special case.
    for ([_][]const []const u8{ row[0..1], row[0..2] }) |fields| {
        var buffer: [128]u8 = undefined;
        var out: Io.Writer = .fixed(&buffer);
        try (csv.Writer{ .out = &out }).writeRow(fields);

        var fixed: Fixed = .{};
        var reader = fixed.start(out.buffered(), .{});
        try expectRow(&reader, fields);
        try testing.expectEqual(null, try reader.next());
    }
}

test "records reads an IP address" {
    var fixed: Fixed = .{};
    var reader = fixed.start("bind\n[::1]:80\n", .{});
    var items = try reader.records(struct { bind: std.Io.net.IpAddress });

    try testing.expectEqual(80, (try items.next()).?.bind.getPort());
}
