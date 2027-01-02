//! Tests of `Reader.columns` and `Writer.writeColumns`.

const std = @import("std");
const testing = std.testing;
const csv = @import("../csv.zig");
const syntax = @import("../../../syntax/syntax.zig");

/// The text of a cell, as a type with `parse` that keeps a pointer.
const Code = struct {
    text: []const u8,

    pub fn parse(text: []const u8) error{}!Code {
        return .{ .text = text };
    }

    pub fn format(code: Code, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.writeAll(code.text);
    }
};

const Row = struct {
    name: []const u8,
    note: ?[]const u8 = null,
    code: Code,
    count: u32 = 7,
    is_new: bool = false,
};

/// Reads a text into a table, from a source with a small buffer.
fn read(text: []const u8, gpa: std.mem.Allocator, arena: std.mem.Allocator, options: csv.ColumnsOptions, diagnostic: ?*syntax.Diagnostic) csv.ColumnsError!std.MultiArrayList(Row) {
    var buffer: [16]u8 = undefined;
    var source: testing.Reader = .init(&buffer, &.{.{ .buffer = text }});
    var record: [256]u8 = undefined;
    var fields: [8][]const u8 = undefined;
    var reader: csv.Reader = .init(&source.interface, .{ .record = &record, .fields = &fields }, .{ .diagnostic = diagnostic });

    return reader.columns(Row, gpa, arena, options);
}

test "a byte order mark takes no room, and a long row of short fields is linear" {
    var source: std.Io.Reader = .fixed("\xEF\xBB\xBFab\n");
    var record: [2]u8 = undefined;
    var fields: [1][]const u8 = undefined;
    var reader: csv.Reader = .init(&source, .{ .record = &record, .fields = &fields }, .{});
    try testing.expectEqualStrings("ab", (try reader.next()).?[0]);

    // The data of the row fits, but the row with its delimiters does not.
    const pairs: [20_000][2]u8 = @splat("a,".*);
    var wide: std.Io.Reader = .fixed(std.mem.asBytes(&pairs) ++ "a\n");
    var room: [20_001]u8 = undefined;
    const many = try testing.allocator.alloc([]const u8, 20_001);
    defer testing.allocator.free(many);
    var long: csv.Reader = .init(&wide, .{ .record = &room, .fields = many }, .{});
    try testing.expectEqual(20_001, (try long.next()).?.len);
}

test "columns reads one array for each field, and copies each text" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var table = try read("code,name,note,count\nab,Ada,,3\ncd,\"Bo, B\",\"\",\n", testing.allocator, arena.allocator(), .{}, null);
    defer table.deinit(testing.allocator);

    try testing.expectEqual(2, table.len);
    try testing.expectEqualSlices(u32, &.{ 3, 7 }, table.items(.count));
    try testing.expectEqualStrings("Ada", table.items(.name)[0]);
    try testing.expectEqualStrings("Bo, B", table.items(.name)[1]);
    try testing.expectEqualStrings("ab", table.items(.code)[0].text);
    try testing.expectEqualStrings("cd", table.items(.code)[1].text);
    try testing.expectEqual(null, table.items(.note)[0]);
    try testing.expectEqualStrings("", table.items(.note)[1].?);
}

test "columns gives the errors of records, and a limit of rows" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = testing.allocator;
    var diagnostic: syntax.Diagnostic = .{};
    const text = "name,code\na,1\nb,2\n";

    var table = try read(text, gpa, arena.allocator(), .{ .rows_max = 2 }, null);
    table.deinit(gpa);
    try testing.expectError(error.TooManyRows, read(text, gpa, arena.allocator(), .{ .rows_max = 1 }, &diagnostic));
    try testing.expectEqual(3, diagnostic.place.line);
    try testing.expectError(error.MissingColumn, read("", gpa, arena.allocator(), .{}, null));
    try testing.expectError(error.InvalidValue, read("name,code,count\na,1,2\nb,2,x\n", gpa, arena.allocator(), .{}, &diagnostic));
    try testing.expectEqualStrings("count", diagnostic.name);
    try testing.expectError(error.InvalidQuote, read("name,code\na,\"", gpa, arena.allocator(), .{}, null));
}

test "columns frees the list when an allocation fails" {
    const run = struct {
        fn run(gpa: std.mem.Allocator) !void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const rows: [20][11]u8 = @splat("abcdefgh,1\n".*);
            var table = try read("name,code\n" ++ std.mem.asBytes(&rows), gpa, arena.allocator(), .{}, null);
            table.deinit(gpa);
        }
    }.run;
    try testing.checkAllAllocationFailures(testing.allocator, run, .{});
}

test "columns reads back what writeColumns writes" {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const texts = [_][]const u8{ "", "a", ",", "\"", "\n", "\r", "\r\n", " b ", "\xEF\xBB\xBF", "é" };
    for (0..2_000) |_| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var rows: std.MultiArrayList(Row) = .empty;
        defer rows.deinit(testing.allocator);
        for (0..random.uintLessThan(usize, 5)) |_| {
            try rows.append(testing.allocator, .{
                .name = texts[random.uintLessThan(usize, texts.len)],
                .note = if (random.boolean()) null else texts[random.uintLessThan(usize, texts.len)],
                .code = .{ .text = texts[random.uintLessThan(usize, texts.len)] },
                .count = random.int(u32),
                .is_new = random.boolean(),
            });
        }
        var buffer: [1024]u8 = undefined;
        var out: std.Io.Writer = .fixed(&buffer);
        const writer: csv.Writer = .{ .out = &out };
        try writer.writeColumns(Row, rows);

        var table = try read(out.buffered(), testing.allocator, arena.allocator(), .{}, null);
        defer table.deinit(testing.allocator);
        try testing.expectEqual(rows.len, table.len);
        for (0..rows.len) |index| try testing.expectEqualDeep(rows.get(index), table.get(index));
    }
}

test "fuzz: columns gives a table or an error" {
    try testing.fuzz({}, fuzzColumns, .{});
}

fn fuzzColumns(_: void, smith: *testing.Smith) !void {
    var input: [128]u8 = undefined;
    const text = input[0..smith.slice(&input)];
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var table = read(text, testing.allocator, arena.allocator(), .{ .rows_max = 4 }, null) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return,
    };
    table.deinit(testing.allocator);
}
