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
