const std = @import("std");
const csv = @import("../csv.zig");
const syntax = @import("../../../syntax/syntax.zig");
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

test "takes a lone \\r, a part of a mark and a quote after a mark" {
    // A second `\r` before the line end is part of the field.
    var fixed: Fixed = .{};
    var reader = fixed.start("\xEF\xBB\xBF\xEF\xBB\xBF\"a\"\nb\r\r\n\xEF\xBB\xBF\r", .{});
    try expectRow(&reader, &.{"a"});
    try expectRow(&reader, &.{"b\r"});
    // Only a mark at the start of the first line goes away.
    try expectRow(&reader, &.{"\xEF\xBB\xBF\r"});
    try testing.expectEqual(null, try reader.next());

    var partial = fixed.start("\xEF\xBB,x", .{});
    try expectRow(&partial, &.{ "\xEF\xBB", "x" });
}

/// Reads rows up to the first error, and expects it at this place.
fn expectFailure(
    text: []const u8,
    err: csv.Reader.Error,
    line: u64,
    column: u64,
) !void {
    var diagnostic: syntax.Diagnostic = .{};
    var fixed: Fixed = .{};
    var reader = fixed.start(text, .{ .diagnostic = &diagnostic });
    const found = while (reader.next()) |row| {
        if (row == null) return error.NoError;
    } else |failure| failure;

    try testing.expectEqual(err, found);
    try testing.expectEqual(line, diagnostic.place.line);
    try testing.expectEqual(column, diagnostic.place.column);
    try testing.expect(diagnostic.expected.len > 0);
}

test "an error tells its line and column" {
    try expectFailure("ok\nab\"c\n", error.InvalidQuote, 2, 3);
    try expectFailure("a,\"b\"c\n", error.InvalidQuote, 1, 6);
    try expectFailure("\"b\"\rc", error.InvalidQuote, 1, 4);
    // A field with no last quote is at its first one.
    try expectFailure("x\n1,\"open\nmore", error.InvalidQuote, 2, 3);
    // The second line of a field in quotes has its own columns.
    try expectFailure("\"a\nb\"x", error.InvalidQuote, 2, 3);
    // The mark at the start of a file has no column.
    try expectFailure("\xEF\xBB\xBFa\"", error.InvalidQuote, 1, 2);
    // A row that does not fit has no column.
    const long: [129]u8 = @splat('x');
    try expectFailure("ok\n" ++ long, error.RecordTooLong, 2, 0);
    try expectFailure(",,,,,,,,\n", error.TooManyFields, 1, 0);
}

test "records fills the diagnostic with the name of the column" {
    const Row = struct { name: []const u8, count: u32 };
    const cases = [_]struct { text: []const u8, err: anyerror, name: []const u8, line: u64 }{
        .{ .text = "name\n", .err = error.MissingColumn, .name = "count", .line = 1 },
        .{ .text = "name,count,name\n", .err = error.DuplicateColumn, .name = "name", .line = 1 },
        .{ .text = "name,count\nlamp,x\n", .err = error.InvalidValue, .name = "count", .line = 2 },
        .{ .text = "name,count\nlamp\n", .err = error.WrongFieldCount, .name = "", .line = 2 },
        .{ .text = "", .err = error.MissingColumn, .name = "", .line = 1 },
    };
    for (cases) |case| {
        var diagnostic: syntax.Diagnostic = .{};
        var fixed: Fixed = .{};
        var reader = fixed.start(case.text, .{ .diagnostic = &diagnostic });
        const result = if (reader.records(Row)) |found| next: {
            var rows = found;
            break :next rows.next();
        } else |err| err;

        try testing.expectError(case.err, result);
        try testing.expectEqualStrings(case.name, diagnostic.name);
        try testing.expectEqual(case.line, diagnostic.place.line);
    }
}

/// Reads a text two times: from one buffer, which reads whole rows at once, and
/// through a small buffer, which reads them in parts. Both must give the same.
fn expectSameFromParts(text: []const u8, delimiter: u8, record_len: usize, part_len: usize) !void {
    var whole: Io.Reader = .fixed(text);
    var buffer: [64]u8 = undefined;
    var parts: testing.Reader = .init(buffer[0..part_len], &.{.{ .buffer = text }});
    var records: [2][64]u8 = undefined;
    var fields: [2][4][]const u8 = undefined;
    var places: [2]syntax.Diagnostic = .{ .{}, .{} };
    var readers: [2]csv.Reader = undefined;
    for (&readers, [_]*Io.Reader{ &whole, &parts.interface }, 0..) |*reader, source, index| {
        reader.* = .init(source, .{
            .record = records[index][0..record_len],
            .fields = &fields[index],
        }, .{ .delimiter = delimiter, .diagnostic = &places[index] });
    }

    // Each row takes a byte or more, so the length of the text limits the loop.
    for (0..text.len + 2) |_| {
        const first = readers[0].next() catch |err| {
            try testing.expectError(err, readers[1].next());
            return testing.expectEqualDeep(places[0], places[1]);
        };
        const second = try readers[1].next();
        try testing.expectEqual(readers[0].line, readers[1].line);
        const row = first orelse return testing.expectEqual(null, second);
        try testing.expectEqual(row.len, second.?.len);
        for (row, second.?) |left, right| try testing.expectEqualStrings(left, right);
    }
    return error.NoEnd;
}

test "a row read at once and in parts is the same" {
    const alphabet = "a,\"\r\n;\xEF\xBB\xBF \t";
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    var buffer: [48]u8 = undefined;

    for (0..20_000) |_| {
        const text = buffer[0..random.uintLessThan(usize, buffer.len + 1)];
        for (text) |*byte| byte.* = alphabet[random.uintLessThan(usize, alphabet.len)];
        const record_len = random.uintLessThan(usize, 65);
        const part_len = 1 + random.uintLessThan(usize, 63);
        const delimiter: u8 = if (random.boolean()) ',' else ';';
        try expectSameFromParts(text, delimiter, record_len, part_len);
    }
}

test "fuzz: a row read at once and in parts is the same" {
    try testing.fuzz({}, fuzzParts, .{});
}

fn fuzzParts(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];

    try expectSameFromParts(text, ',', 64, 7);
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

test "writeRecord writes no part of a row that it refuses" {
    const Wide = struct {
        pub fn format(_: @This(), writer: *Io.Writer) Io.Writer.Error!void {
            try writer.splatByteAll('x', csv.Writer.value_len_max + 1);
        }
    };
    var buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const writer: csv.Writer = .{ .out = &out };

    const row = .{ .name = @as([]const u8, "a"), .wide = Wide{} };
    try testing.expectError(error.ValueTooLong, writer.writeRecord(row));
    try testing.expectEqualStrings("", out.buffered());
}

test "writeRecord refuses a value that records does not read" {
    const Level = enum(u8) { low, high, _ };
    const Row = struct { level: Level = .low, ratio: f32 = 0 };
    var buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const writer: csv.Writer = .{ .out = &out };

    for ([_]Row{
        .{ .level = @fromBackingInt(7) },
        .{ .ratio = std.math.nan(f32) },
        .{ .ratio = std.math.inf(f32) },
    }) |row| {
        try testing.expectError(error.InvalidValue, writer.writeRecord(row));
    }
    try testing.expectEqualStrings("", out.buffered());
}

test "records reads each duration back, with each nanosecond" {
    const Row = struct { wait: Io.Duration };
    var buffer: [128]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const writer: csv.Writer = .{ .out = &out };
    const waits = [_]i96{ 0, 1, -90_061_000_000_007, 90 * std.time.ns_per_s };

    try writer.writeHeader(Row);
    for (waits) |wait| try writer.writeRecord(Row{ .wait = .{ .nanoseconds = wait } });

    var fixed: Fixed = .{};
    var reader = fixed.start(out.buffered(), .{});
    var rows = try reader.records(Row);
    for (waits) |wait| try testing.expectEqual(wait, (try rows.next()).?.wait.nanoseconds);
}

test "records reads back null and the empty text" {
    const Row = struct { note: ?[]const u8 = "none", count: ?u8 = 5, name: []const u8 = "x" };
    var buffer: [128]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const writer: csv.Writer = .{ .out = &out };
    try writer.writeHeader(Row);
    try writer.writeRecord(Row{ .note = null, .count = null, .name = "" });
    try writer.writeRecord(Row{ .note = "", .count = 0, .name = "a" });
    try testing.expectEqualStrings("note,count,name\n,,\n\"\",0,a\n", out.buffered());

    var fixed: Fixed = .{};
    var reader = fixed.start(out.buffered(), .{});
    var rows = try reader.records(Row);
    const first = (try rows.next()).?;
    try testing.expectEqual(null, first.note);
    try testing.expectEqual(null, first.count);
    try testing.expectEqualStrings("", first.name);
    const second = (try rows.next()).?;
    try testing.expectEqualStrings("", second.note.?);
    try testing.expectEqual(0, second.count);
}

test "in a file of one column, null reads back as null" {
    const Row = struct { note: ?[]const u8 = "none" };
    var buffer: [64]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const writer: csv.Writer = .{ .out = &out };
    try writer.writeHeader(Row);
    try writer.writeRecord(Row{ .note = null });

    var fixed: Fixed = .{};
    var reader = fixed.start(out.buffered(), .{});
    var rows = try reader.records(Row);
    try testing.expectEqual(null, (try rows.next()).?.note);
}

test "only a field with quotes is empty in quotes" {
    var fixed: Fixed = .{};
    var reader = fixed.start("\"\",,a\n,\"\"\n", .{});

    const first = (try reader.next()).?;
    try testing.expect(csv.Reader.isEmptyInQuotes(first[0]));
    try testing.expect(!csv.Reader.isEmptyInQuotes(first[1]));
    const second = (try reader.next()).?;
    try testing.expect(!csv.Reader.isEmptyInQuotes(second[0]));
    try testing.expect(csv.Reader.isEmptyInQuotes(second[1]));
    try testing.expect(!csv.Reader.isEmptyInQuotes(""));
}

test "records reads an IP address" {
    var fixed: Fixed = .{};
    var reader = fixed.start("bind\n[::1]:80\n", .{});
    var items = try reader.records(struct { bind: std.Io.net.IpAddress });

    try testing.expectEqual(80, (try items.next()).?.bind.getPort());
}
