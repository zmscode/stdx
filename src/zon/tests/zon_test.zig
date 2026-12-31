const std = @import("std");
const zon = @import("../zon.zig");

const testing = std.testing;
const testingx = @import("../../testing/testing.zig");
const Document = zon.Document;

const Config = struct {
    name: []const u8,
    port: u16 = 80,
    tags: []const []const u8 = &.{},
};

test "parse, with defaults, and a message with the place of an error" {
    const parsed = try zon.parse(Config, testing.allocator, ".{ .name = \"a\" }", .{});
    defer parsed.deinit();
    try testing.expectEqualStrings("a", parsed.value.name);
    try testing.expectEqual(80, parsed.value.port);

    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    const bad = zon.parse(Config, testing.allocator, ".{ .name = 1 }", .{
        .errors = &out.writer,
        .name = "app.zon",
    });
    try testing.expectError(error.ParseZon, bad);
    try testing.expect(std.mem.startsWith(u8, out.written(), "app.zon:1:12: error: "));
}

test "write and read back, making directories" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;
    const value: Config = .{ .name = "a\n\"b\"", .port = 1, .tags = &.{ "x", "y" } };

    try testing.expectEqual(
        null,
        try zon.readIfExists(Config, testing.allocator, testing.io, dir, "a/b.zon", .{}),
    );
    try zon.write(testing.allocator, testing.io, dir, "a/b.zon", value);
    try zon.write(testing.allocator, testing.io, dir, "a/b.zon", value);

    const parsed = try zon.read(Config, testing.allocator, testing.io, dir, "a/b.zon", .{});
    defer parsed.deinit();
    try testing.expectEqualDeep(value, parsed.value);
}

/// Runs one edit and compares the whole text.
fn expectEdit(
    before: []const u8,
    after: []const u8,
    comptime edit: fn (document: *Document) Document.Error!void,
) !void {
    var document: Document = try .init(testing.allocator, before);
    defer document.deinit();

    try edit(&document);

    try testing.expectEqualStrings(after, document.bytes());
}

const commented =
    \\// top
    \\.{
    \\    // about a
    \\    .a = 1, // one
    \\    .list = .{ "x", "y" },
    \\    .b = .{
    \\        .c = .warn
    \\    },
    \\}
    \\
;

test "set replaces a value and keeps the rest" {
    try expectEdit(commented,
        \\// top
        \\.{
        \\    // about a
        \\    .a = 2, // one
        \\    .list = .{ "x", "z" },
        \\    .b = .{
        \\        .c = .warn
        \\    },
        \\}
        \\
    , struct {
        fn edit(document: *Document) !void {
            try document.set("a", 2);
            try document.set("list.1", "z");
        }
    }.edit);
}

test "set adds a missing field, with a comma before it" {
    try expectEdit(commented,
        \\// top
        \\.{
        \\    // about a
        \\    .a = 1, // one
        \\    .list = .{ "x", "y" },
        \\    .b = .{
        \\        .c = .warn,
        \\        .@"two words" = true,
        \\    },
        \\    .d = .{ .e = 1 },
        \\}
        \\
    , struct {
        fn edit(document: *Document) !void {
            try document.set("b.two words", true);
            try document.set("d", .{ .e = 1 });
        }
    }.edit);
}

test "a quoted field name is found by its name" {
    var document: Document = try .init(testing.allocator, ".{ .@\"two words\" = 1 }");
    defer document.deinit();

    try testing.expect(document.has("two words"));
}

test "a comment after the last item stays on its line" {
    try expectEdit(
        ".{\n    1 // one\n}",
        ".{\n    1, // one\n    2,\n}",
        struct {
            fn edit(document: *Document) !void {
                try document.append("", 2);
            }
        }.edit,
    );
}

test "append and remove on one line" {
    try expectEdit(".{ .l = .{ 1, 2 }, .e = .{} }", ".{ .l = .{ 2, 3 }, .e = .{\n    4,\n} }", struct {
        fn edit(document: *Document) !void {
            try document.append("l", 3);
            try document.remove("l.0");
            try document.append("e", 4);
        }
    }.edit);
    try expectEdit(".{ .a = 1, .b = 2 }", ".{}", struct {
        fn edit(document: *Document) !void {
            try document.remove("b");
            try document.remove("a");
        }
    }.edit);
}

test "remove takes the line and its comment, not the lines above" {
    try expectEdit(commented,
        \\// top
        \\.{
        \\    // about a
        \\    .list = .{ "x", "y" },
        \\    .b = .{
        \\    },
        \\}
        \\
    , struct {
        fn edit(document: *Document) !void {
            try document.remove("a");
            try document.remove("b.c");
        }
    }.edit);
}

test "a failed edit changes nothing" {
    var document: Document = try .init(testing.allocator, commented);
    defer document.deinit();

    try testing.expectError(error.PathNotFound, document.set("no.such", 1));
    try testing.expectError(error.PathNotFound, document.remove("list.2"));
    try testing.expectError(error.NotAContainer, document.append("a", 1));
    try testing.expectError(error.NotAContainer, document.append("b", 1));
    try testing.expectError(error.NotAContainer, document.set("list.name", 1));
    try testing.expectError(error.InvalidZon, document.setRaw("a", "1, .z = 2"));
    try testing.expectError(error.InvalidZon, Document.init(testing.allocator, ".{ .a = 1, .a = 2 }"));

    try testing.expectEqualStrings(commented, document.bytes());
}

test "get parses one value" {
    var document: Document = try .init(testing.allocator, commented);
    defer document.deinit();

    const list = try document.get([]const []const u8, "list");
    defer list.deinit();

    try testing.expectEqual(2, list.value.len);
    try testing.expectEqualStrings(".warn", try document.raw("b.c"));
}

test "save replaces the file" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;
    try dir.writeFile(testing.io, .{ .sub_path = "c.zon", .data = commented });

    var document: Document = try .open(testing.allocator, testing.io, dir, "c.zon");
    defer document.deinit();
    try document.set("a", 9);
    try document.save(testing.io, dir, "c.zon");

    var buffer: [256]u8 = undefined;
    const saved = try dir.readFile(testing.io, "c.zon", &buffer);
    try testing.expectEqualStrings(document.bytes(), saved);
}

test "a list file parses after each append, over two opens" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;
    const Item = struct { n: u32, name: []const u8 };

    for ([_]u32{ 1, 2 }) |n| {
        var list: zon.ListFile = try .open(testing.io, dir, "l.zon");
        defer list.close(testing.io);
        try list.append(testing.io, Item{ .n = n, .name = "a\nb" });

        const parsed = try zon.read([]const Item, testing.allocator, testing.io, dir, "l.zon", .{});
        defer parsed.deinit();
        try testing.expectEqual(n, parsed.value.len);
        try testing.expectEqualStrings("a\nb", parsed.value[n - 1].name);
    }
}

/// The same list, kept as a plain array to compare with.
fn expectList(document: *const Document, expected: []const u32) !void {
    const parsed = try document.get([]const u32, "");
    defer parsed.deinit();

    try testing.expectEqualSlices(u32, expected, parsed.value);
}

test "random edits of a list match a model" {
    // Each run parses the document after each edit, so 1,000 runs take seconds.
    try testingx.check({}, checkListEdits, .{ .runs = 50 });
}

fn checkListEdits(_: void, gen: *testingx.Gen) !void {
    const starts = [_][]const u8{ ".{}", ".{ 7 }", ".{ 7, }", ".{\n    7\n}", ".{\n    7, // x\n    // y\n}" };
    var document: Document = try .init(testing.allocator, starts[gen.index(starts.len)]);
    defer document.deinit();
    var model: std.ArrayList(u32) = .empty;
    defer model.deinit(testing.allocator);
    if (document.has("0")) try model.append(testing.allocator, 7);

    var step: u32 = 0;
    while (gen.more()) : (step += 1) {
        var buffer: [16]u8 = undefined;
        const index = gen.index(model.items.len + 1);
        const path = try std.fmt.bufPrint(&buffer, "{d}", .{index});

        if (index == model.items.len) {
            try document.append("", step);
            try model.append(testing.allocator, step);
        } else if (gen.value(bool)) {
            try document.remove(path);
            _ = model.orderedRemove(index);
        } else {
            try document.set(path, step);
            model.items[index] = step;
        }
        try expectList(&document, model.items);
    }
}

/// The value of a string field, as `std.zon` reads it.
fn expectString(document: *const Document, path: []const u8, expected: []const u8) !void {
    const parsed = try document.get([]const u8, path);
    defer parsed.deinit();

    try testing.expectEqualStrings(expected, parsed.value);
}

test "a multiline string does not swallow the comma after it" {
    var document: Document = try .init(testing.allocator, ".{\n    .a = 1,\n    .b =\n        \\\\text\n}");
    defer document.deinit();

    try document.set("c", 2);
    try expectString(&document, "b", "text");

    try document.setRaw("a", "\\\\one");
    try expectString(&document, "a", "one");

    try document.setRaw("d", "\\\\two");
    try expectString(&document, "d", "two");
    try expectString(&document, "b", "text");
}

test "a value with a comment around it is refused" {
    var document: Document = try .init(testing.allocator, ".{ .a = 1 }");
    defer document.deinit();

    try testing.expectError(error.InvalidZon, document.setRaw("a", "2 // two"));
    try document.setRaw("a", " 2 ");
    try testing.expectEqualStrings(".{ .a = 2 }", document.bytes());
}

test "items go into containers that hold only white space or comments" {
    try expectEdit(".{ .a = .{ }, .b = .{\n    // none\n} }", ".{ .a = .{\n    1,\n}, .b = .{\n    // none\n    2,\n} }", struct {
        fn edit(document: *Document) !void {
            try document.append("a", 1);
            try document.append("b", 2);
        }
    }.edit);
}

test "stringifyAlloc ends the text with a newline" {
    const text = try zon.stringifyAlloc(testing.allocator, @as(u16, 80));
    defer testing.allocator.free(text);

    try testing.expectEqualStrings("80\n", text);
}

test "writeBytes replaces a file, and writeTemplate does not" {
    var scratch = testing.tmpDir(.{});
    defer scratch.cleanup();
    const io = testing.io;

    try zon.writeTemplate(io, scratch.dir, "new/app.zon", ".{}\n");
    try testing.expectError(
        error.PathAlreadyExists,
        zon.writeTemplate(io, scratch.dir, "new/app.zon", ".{ .port = 80 }\n"),
    );
    try expectFile(scratch.dir, "new/app.zon", ".{}\n");

    try zon.writeBytes(io, scratch.dir, "new/app.zon", ".{ .port = 80 }\n");
    try expectFile(scratch.dir, "new/app.zon", ".{ .port = 80 }\n");
}

test "appendWith adds the item that the caller streams" {
    var scratch = testing.tmpDir(.{});
    defer scratch.cleanup();
    const io = testing.io;
    const Item = struct {
        fn write(number: u32, out: *std.Io.Writer) std.Io.Writer.Error!void {
            try out.print(".{{ {d} }}", .{number});
        }
    };

    var list: zon.ListFile = try .open(io, scratch.dir, "list.zon");
    defer list.close(io);
    try list.appendWith(io, @as(u32, 7), Item.write);

    try expectFile(scratch.dir, "list.zon", ".{\n    .{ 7 },\n}\n");
}

fn expectFile(dir: std.Io.Dir, path: []const u8, expected: []const u8) !void {
    const actual = try dir.readFileAlloc(testing.io, path, testing.allocator, .limited(4096));
    defer testing.allocator.free(actual);

    try testing.expectEqualStrings(expected, actual);
}
