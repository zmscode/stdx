//! Tests of `stdx.grammars.xml.Document`.

const std = @import("std");
const testing = std.testing;
const xml = @import("../xml.zig");

const text =
    "<!--top--><svg w='1' h=\"2\"><g id='a&amp;b'><rect/></g> x &lt; y <![CDATA[<&]]></svg>";

test "write with an indent keeps the text of an element" {
    const xml_module = @import("../xml.zig");
    var document: xml_module.Document = try .parse(testing.allocator, "<a><b/>tail<c><d/></c></a>", .{});
    defer document.deinit(testing.allocator);
    var bytes: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&bytes);
    var open: [8]xml_module.Writer.Open = undefined;
    var names: [8][]const u8 = undefined;
    var writer: xml_module.Writer = .init(&out, .{ .open = &open, .attributes = &names }, .{ .indent = 2 });
    try document.write(testing.allocator, &writer);
    try testing.expectEqualStrings("<a><b/>tail<c>\n    <d/>\n  </c></a>\n", out.buffered());
}

test "Document.parse builds the tree and the attributes" {
    var document: xml.Document = try .parse(testing.allocator, text, .{});
    defer document.deinit(testing.allocator);

    try testing.expectEqualSlices(xml.Document.Kind, &.{
        .document, .comment, .element, .element, .element, .text, .cdata,
    }, document.tree.nodes.items(.kind));
    const svg = document.root();
    try testing.expectEqualStrings("svg", document.content(svg));
    try testing.expectEqualStrings("2", document.attribute(svg, "h").?);
    try testing.expectEqual(null, document.attribute(svg, "id"));
    try testing.expectEqualStrings("top", document.content(@fromBackingInt(1)));

    var children = document.tree.children(svg);
    const group = children.next().?;
    try testing.expectEqualStrings("a&amp;b", document.attribute(group, "id").?);
    try testing.expectEqualStrings("<g id='a&amp;b'><rect/></g>", document.tree.slice(group));
    try testing.expectEqualStrings(" x &lt; y ", document.content(children.next().?));
    try testing.expectEqualStrings("<![CDATA[<&]]>", document.tree.slice(children.next().?));
    try testing.expectEqual(null, children.next());
}

/// Writes a document with no indent.
fn render(document: *const xml.Document, out: *std.Io.Writer) !void {
    var open: [64]xml.Writer.Open = undefined;
    var names: [64][]const u8 = undefined;
    var writer: xml.Writer = .init(out, .{ .open = &open, .attributes = &names }, .{});
    try document.write(testing.allocator, &writer);
}

test "Document.write keeps elements, attributes, text and comments" {
    var document: xml.Document = try .parse(testing.allocator, "<?xml version='1.0'?>\n" ++ text, .{});
    defer document.deinit(testing.allocator);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try render(&document, &out.writer);

    try testing.expectEqualStrings(
        "<!--top--><svg w=\"1\" h=\"2\"><g id=\"a&amp;b\"><rect/></g> x &lt; y <![CDATA[<&]]></svg>",
        out.written(),
    );
}

test "Document.parse has limits, and passes the errors of the reader" {
    try testing.expectError(error.TooManyNodes, xml.Document.parse(testing.allocator, "<a><b/></a>", .{ .nodes_max = 2 }));
    try testing.expectError(error.TooDeep, xml.Document.parse(testing.allocator, "<a><b/></a>", .{ .depth_max = 1 }));
    try testing.expectError(error.MismatchedTag, xml.Document.parse(testing.allocator, "<a></b>", .{}));
}

test "Document frees its memory after each failed allocation" {
    const Run = struct {
        fn run(gpa: std.mem.Allocator) !void {
            var document: xml.Document = try .parse(gpa, text, .{});
            defer document.deinit(gpa);
            var out: std.Io.Writer.Discarding = .init(&.{});
            var open: [8]xml.Writer.Open = undefined;
            var names: [8][]const u8 = undefined;
            var writer: xml.Writer = .init(&out.writer, .{ .open = &open, .attributes = &names }, .{});
            try document.write(gpa, &writer);
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, Run.run, .{});
}

/// When a text parses, writing it and parsing it again gives a text that writes
/// the same.
fn expectStable(source: []const u8) !void {
    var first: xml.Document = xml.Document.parse(testing.allocator, source, .{ .depth_max = 32 }) catch return;
    defer first.deinit(testing.allocator);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try render(&first, &out.writer);

    var second: xml.Document = try .parse(testing.allocator, out.written(), .{});
    defer second.deinit(testing.allocator);
    var again: std.Io.Writer.Allocating = .init(testing.allocator);
    defer again.deinit();
    try render(&second, &again.writer);
    try testing.expectEqualStrings(out.written(), again.written());
}

test "what Document writes, it reads back" {
    const pieces = [_][]const u8{ "<a>", "</a>", "<b x='", "'", "\"", "/>", ">", " ", "t", "&amp;", "&#13;", "&#10;", "&#9;", "\r\n", "\r", "\n", "\t", "]]", "-", "<!--", "-->", "<![CDATA[", "]]>", "y='1'", "\xc3\xa9" };
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    var buffer: [160]u8 = undefined;
    for (0..20_000) |_| {
        var len: usize = 0;
        for ("<a>") |byte| {
            buffer[len] = byte;
            len += 1;
        }
        for (0..random.uintLessThan(usize, 10)) |_| {
            const piece = pieces[random.uintLessThan(usize, pieces.len)];
            @memcpy(buffer[len..][0..piece.len], piece);
            len += piece.len;
        }
        @memcpy(buffer[len..][0..4], "</a>");
        try expectStable(buffer[0 .. len + 4]);
    }
}

test "fuzz: Document" {
    try testing.fuzz({}, fuzzDocument, .{});
}

fn fuzzDocument(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    try expectStable(buffer[0..smith.slice(&buffer)]);
}
