//! Tests of `stdx.grammars.xml.Reader` and `decode`.

const std = @import("std");
const testing = std.testing;
const xml = @import("../xml.zig");
const syntax = @import("../../../syntax/syntax.zig");

/// Writes the events of a text in a short form.
fn render(text: []const u8, out: *std.Io.Writer) !void {
    var open: [8][]const u8 = undefined;
    var reader: xml.Reader = .init(text, .{ .open = &open }, .{});
    // Each event takes a byte or ends an empty element.
    for (0..2 * text.len + 2) |_| {
        const event = try reader.next() orelse return;
        switch (event) {
            .element_start => |element| {
                try out.print("<{s}", .{element.name});
                var attributes = element.attributes();
                while (attributes.next()) |found| try out.print(" {s}={s}", .{ found.name, found.value });
                try out.writeAll(">");
            },
            .element_end => |name| try out.print("</{s}>", .{name}),
            .text => |found| try out.print("t({s})", .{found}),
            .cdata => |found| try out.print("d({s})", .{found}),
            .comment => |found| try out.print("c({s})", .{found}),
        }
    }
    return error.NoEnd;
}

fn expectEvents(text: []const u8, expected: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try render(text, &out);
    try testing.expectEqualStrings(expected, out.buffered());
}

/// Reads each event of a text.
fn readToEnd(text: []const u8) !void {
    var open: [8][]const u8 = undefined;
    var reader: @import("../xml.zig").Reader = .init(text, .{ .open = &open }, .{});
    while (try reader.next()) |_| {}
}

test "a text that ends inside a part gives UnexpectedEnd" {
    for ([_][]const u8{ "<", "<a><", "<a></", "<ab></a", "<a><?", "<a><?p", "<a><!-", "<a><![CDA", "<!DOCTY", "<a><!--x--" }) |text| {
        errdefer std.debug.print("text: {s}\n", .{text});
        try testing.expectError(error.UnexpectedEnd, readToEnd(text));
    }
}

test "the reader knows processing instructions" {
    try readToEnd("<!DOCTYPE a [ <?p \" ]> <!-- ?> ]><a/>");
    try readToEnd("<?xml version='1.0'?><?xml-stylesheet href='a'?><a><?p?></a>");
    for ([_][]const u8{ "<a><?p&?></a>", "<a><?p=\"?></a>", "<?XML version='1.0'?><a/>", "<?xml?><a/>", "<?xml garbage ?><a/>" }) |text| {
        errdefer std.debug.print("text: {s}\n", .{text});
        try testing.expectError(error.InvalidSyntax, readToEnd(text));
    }
}

test "Reader gives elements, attributes and text" {
    try expectEvents("<a/>", "<a></a>");
    try expectEvents("<a b='1' c = \"x>y\"><d/> t </a >", "<a b=1 c=x>y><d></d>t( t )</a>");
    try expectEvents("\xEF\xBB\xBF<?xml version=\"1.0\"?>\n<a></a>\n", "<a></a>");
    try expectEvents("<svg:a xlink:href=\"#x\" data-1.2=\"\"/>", "<svg:a xlink:href=#x data-1.2=></svg:a>");
    try expectEvents("<\xc3\xa9 \xc3\xa9=\"1\"/>", "<\xc3\xa9 \xc3\xa9=1></\xc3\xa9>");
}

test "Reader keeps comments and CDATA, and skips the rest" {
    try expectEvents("<!--x--><a><![CDATA[<b>&]]></a><!-- y - z -->", "c(x)<a>d(<b>&)</a>c( y - z )");
    try expectEvents("<!DOCTYPE a PUBLIC \"-//>\" 'x' [ <!ENTITY e \"]>\"> <!-- ]> --> ]><?pi >?><a/>", "<a></a>");
}

test "Reader refuses each wrong text, and tells the place" {
    const cases = [_]struct { []const u8, xml.Reader.Error, u64, u64 }{
        .{ "", error.UnexpectedEnd, 1, 1 },
        .{ "<!-- only -->", error.UnexpectedEnd, 1, 14 },
        .{ "<a>", error.UnexpectedEnd, 1, 4 },
        .{ "<a", error.UnexpectedEnd, 1, 3 },
        .{ "<a b=\"1", error.UnexpectedEnd, 1, 8 },
        .{ "<a><!-- x", error.UnexpectedEnd, 1, 4 },
        .{ "<a>\n</b>", error.MismatchedTag, 2, 1 },
        .{ "<a/></a>", error.MismatchedTag, 1, 5 },
        .{ "<a/><b/>", error.MultipleRoots, 1, 5 },
        .{ "x<a/>", error.InvalidSyntax, 1, 1 },
        .{ "<a/>x", error.InvalidSyntax, 1, 5 },
        .{ "<1/>", error.InvalidName, 1, 2 },
        .{ "< a/>", error.InvalidName, 1, 2 },
        .{ "<a 1='x'/>", error.InvalidName, 1, 4 },
        .{ "<a b=1/>", error.InvalidSyntax, 1, 6 },
        .{ "<a b/>", error.InvalidSyntax, 1, 5 },
        .{ "<a b='1'c='2'/>", error.InvalidSyntax, 1, 9 },
        .{ "<a b='<'/>", error.InvalidSyntax, 1, 7 },
        .{ "<a b='1' b='2'/>", error.DuplicateAttribute, 1, 10 },
        .{ "<a>&nbsp;</a>", error.UnknownEntity, 1, 4 },
        .{ "<a b='&x;'/>", error.UnknownEntity, 1, 7 },
        .{ "<a>a & b</a>", error.InvalidSyntax, 1, 6 },
        .{ "<a>&#0;</a>", error.InvalidCharacter, 1, 4 },
        .{ "<a>&#x110000;</a>", error.InvalidCharacter, 1, 4 },
        .{ "<a>&#99999999999;</a>", error.InvalidCharacter, 1, 4 },
        .{ "<a>]]></a>", error.InvalidSyntax, 1, 4 },
        .{ "<a><!-- -- --></a>", error.InvalidSyntax, 1, 9 },
        .{ "<a><?xml?></a>", error.InvalidSyntax, 1, 4 },
        .{ "<![CDATA[x]]><a/>", error.InvalidSyntax, 1, 1 },
        .{ "<a/><!DOCTYPE a>", error.InvalidSyntax, 1, 5 },
        .{ "<!ELEMENT a><a/>", error.InvalidName, 1, 2 },
        .{ "<a>\x01</a>", error.InvalidCharacter, 1, 4 },
        .{ "<a>\xef\xbf\xbe</a>", error.InvalidCharacter, 1, 4 },
        .{ "<a>\xff</a>", error.InvalidUtf8, 1, 4 },
    };
    for (cases) |case| {
        var open: [8][]const u8 = undefined;
        var diagnostic: syntax.Diagnostic = .{};
        var reader: xml.Reader = .init(case[0], .{ .open = &open }, .{ .diagnostic = &diagnostic });
        const found = while (reader.next()) |event| {
            if (event == null) return error.NoError;
        } else |err| err;

        errdefer std.debug.print("text: {s}\n", .{case[0]});
        try testing.expectEqual(case[1], found);
        try testing.expectEqual(case[2], diagnostic.place.line);
        try testing.expectEqual(case[3], diagnostic.place.column);
        try testing.expect(diagnostic.expected.len > 0);
    }
}

test "Reader has limits of depth and of attributes" {
    var open: [2][]const u8 = undefined;
    var deep: xml.Reader = .init("<a><a><a/></a></a>", .{ .open = &open }, .{});
    _ = try deep.next();
    _ = try deep.next();
    try testing.expectError(error.TooDeep, deep.next());

    var wide: xml.Reader = .init("<a b='' c='' d=''/>", .{ .open = &open }, .{ .attributes_max = 2 });
    try testing.expectError(error.TooManyAttributes, wide.next());
}

fn expectDecoded(raw: []const u8, how: xml.Decoding, expected: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(expected, try xml.decodeAlloc(arena.allocator(), raw, how));
}

test "decode changes references and line ends" {
    try expectDecoded("plain", .text, "plain");
    try expectDecoded("&lt;&gt;&amp;&quot;&apos;&#65;&#x1F600;", .text, "<>&\"'A\xf0\x9f\x98\x80");
    try expectDecoded("a\r\nb\rc\td", .text, "a\nb\nc\td");
    try expectDecoded("a\r\nb\tc&#10;", .attribute, "a b c\n");
    try expectDecoded("&amp;\r\n", .cdata, "&amp;\n");
    try testing.expectError(error.UnknownEntity, xml.decodeAlloc(testing.allocator, "&x;", .text));
}

test "fuzz: Reader gives balanced elements or an error" {
    try testing.fuzz({}, fuzzReader, .{});
}

fn fuzzReader(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    try expectBalanced(text);
}

/// Reads a text. When it has no error, each start has an end, and each text can be
/// decoded.
fn expectBalanced(text: []const u8) !void {
    var open: [8][]const u8 = undefined;
    var reader: xml.Reader = .init(text, .{ .open = &open }, .{});
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var depth: usize = 0;
    for (0..2 * text.len + 2) |_| {
        const event = reader.next() catch return orelse return testing.expectEqual(0, depth);
        switch (event) {
            .element_start => |element| {
                depth += 1;
                var attributes = element.attributes();
                while (attributes.next()) |found| {
                    _ = try xml.decodeAlloc(arena.allocator(), found.value, .attribute);
                }
            },
            .element_end => depth -= 1,
            .text => |found| _ = try xml.decodeAlloc(arena.allocator(), found, .text),
            .cdata, .comment => {},
        }
    }
    return error.NoEnd;
}

test "Reader ends on random texts" {
    const pieces = [_][]const u8{ "<", ">", "/", "a", " ", "=", "'", "\"", "&", ";", "#", "!", "?", "-", "[", "]", "xml", "<a>", "</a>", "<!--", "-->", "<![CDATA[", "]]>", "<!DOCTYPE", "<?", "?>", "amp", "\r\n" };
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    var buffer: [128]u8 = undefined;
    for (0..50_000) |_| {
        var len: usize = 0;
        for (0..random.uintLessThan(usize, 12)) |_| {
            const piece = pieces[random.uintLessThan(usize, pieces.len)];
            if (piece.len > buffer.len - len) break;
            @memcpy(buffer[len..][0..piece.len], piece);
            len += piece.len;
        }
        try expectBalanced(buffer[0..len]);
    }
}
