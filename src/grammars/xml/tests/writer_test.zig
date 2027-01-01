//! Tests of `stdx.grammars.xml.Writer`.

const std = @import("std");
const testing = std.testing;
const xml = @import("../xml.zig");

/// A writer with its memory.
const Fixed = struct {
    out: std.Io.Writer.Allocating,
    open: [4]xml.Writer.Open = undefined,
    names: [4][]const u8 = undefined,
    writer: xml.Writer = undefined,

    fn start(fixed: *Fixed, options: xml.Writer.Options) *xml.Writer {
        fixed.writer = .init(&fixed.out.writer, .{ .open = &fixed.open, .attributes = &fixed.names }, options);
        return &fixed.writer;
    }
};

fn newFixed() Fixed {
    return .{ .out = .init(testing.allocator) };
}

test "Writer writes elements, attributes and text, with escapes" {
    var fixed = newFixed();
    defer fixed.out.deinit();
    const writer = fixed.start(.{});

    try writer.declaration();
    try writer.start("svg");
    try writer.attribute("viewBox", "0 0 10 10");
    try writer.attributeBegin("d");
    try writer.attributeValue("a<\"&\t");
    try writer.attributeValue("\r\n>");
    try writer.attributeEnd();
    try writer.start("title");
    try writer.text("a < b & c ]]> d\r");
    try writer.end();
    try writer.start("g");
    try writer.end();
    try writer.cdata("<&>");
    try writer.comment(" x - y ");
    try writer.end();
    try writer.finish();

    try testing.expectEqualStrings(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" ++
            "<svg viewBox=\"0 0 10 10\" d=\"a&lt;&quot;&amp;&#9;&#13;&#10;>\">" ++
            "<title>a &lt; b &amp; c ]]&gt; d&#13;</title><g/><![CDATA[<&>]]><!-- x - y --></svg>",
        fixed.out.written(),
    );
}

test "Writer indents only where there is no text" {
    var fixed = newFixed();
    defer fixed.out.deinit();
    const writer = fixed.start(.{ .indent = 2 });

    try writer.comment("c");
    try writer.start("a");
    try writer.start("b");
    try writer.start("c");
    try writer.end();
    try writer.end();
    try writer.start("p");
    try writer.text("one ");
    try writer.start("i");
    try writer.text("two");
    try writer.end();
    try writer.end();
    try writer.end();
    try writer.finish();

    try testing.expectEqualStrings(
        \\<!--c-->
        \\<a>
        \\  <b>
        \\    <c/>
        \\  </b>
        \\  <p>one <i>two</i></p>
        \\</a>
        \\
    , fixed.out.written());
}

test "Writer refuses a wrong call, and writes nothing for it" {
    var fixed = newFixed();
    defer fixed.out.deinit();
    const writer = fixed.start(.{});

    try testing.expectError(error.Unbalanced, writer.end());
    try testing.expectError(error.Unbalanced, writer.finish());
    try testing.expectError(error.Unbalanced, writer.text("x"));
    try testing.expectError(error.LateAttribute, writer.attribute("a", ""));
    for ([_][]const u8{ "", "1", "a b", "a>", "\xff", "a\xef\xbf\xbf" }) |name| {
        try testing.expectError(error.InvalidName, writer.start(name));
    }
    try testing.expectEqualStrings("", fixed.out.written());

    try writer.start("a");
    try writer.attribute("k", "1");
    try testing.expectError(error.Unbalanced, writer.declaration());
    try testing.expectError(error.DuplicateAttribute, writer.attribute("k", "2"));
    try testing.expectError(error.InvalidCharacter, writer.attribute("j", "\x00"));
    try testing.expectError(error.InvalidCharacter, writer.text("\xff"));
    try testing.expectError(error.InvalidComment, writer.comment("a--b"));
    try testing.expectError(error.InvalidComment, writer.comment("a-"));
    try testing.expectError(error.InvalidCData, writer.cdata("]]>"));
    try testing.expectError(error.InvalidCData, writer.cdata("\r"));
    try testing.expectError(error.Unbalanced, writer.attributeEnd());
    try testing.expectError(error.Unbalanced, writer.attributeValue("x"));
    try testing.expectEqualStrings("<a k=\"1\"", fixed.out.written());

    try writer.attributeBegin("v");
    try testing.expectError(error.Unbalanced, writer.start("b"));
    try testing.expectError(error.Unbalanced, writer.end());
    try testing.expectError(error.Unbalanced, writer.comment("c"));
    try writer.attributeEnd();
    try writer.end();
    try testing.expectError(error.Unbalanced, writer.start("b"));
    try writer.finish();
}

test "Writer has limits of depth and of attributes" {
    var fixed = newFixed();
    defer fixed.out.deinit();
    const writer = fixed.start(.{});

    for (0..4) |_| try writer.start("a");
    try testing.expectError(error.TooDeep, writer.start("a"));
    for ([_][]const u8{ "a", "b", "c", "d" }) |name| try writer.attribute(name, "");
    try testing.expectError(error.TooManyAttributes, writer.attribute("e", ""));
}

/// Writes one element with a value and a text, reads it, and expects them back.
fn expectRoundTrip(value: []const u8, content: []const u8, indent: u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var fixed: Fixed = .{ .out = .init(arena.allocator()) };
    const writer = fixed.start(.{ .indent = indent });
    try writer.start("a");
    try writer.attribute("v", value);
    try writer.text(content);
    try writer.end();
    try writer.finish();

    var open: [4][]const u8 = undefined;
    var reader: xml.Reader = .init(fixed.out.written(), .{ .open = &open }, .{});
    const element = (try reader.next()).?.element_start;
    const found = try xml.decodeAlloc(arena.allocator(), element.attribute("v").?, .attribute);
    try testing.expectEqualStrings(value, found);
    if (content.len > 0) {
        const raw = (try reader.next()).?.text;
        try testing.expectEqualStrings(content, try xml.decodeAlloc(arena.allocator(), raw, .text));
    }
    _ = (try reader.next()).?.element_end;
    try testing.expectEqual(null, try reader.next());
}

test "Reader gives back what Writer wrote" {
    const alphabet = "a <>&\"'\t\r\n;#]-!?/=\xc3\xa9";
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    var buffer: [48]u8 = undefined;
    for (0..10_000) |_| {
        const text = buffer[0..random.uintLessThan(usize, buffer.len + 1)];
        for (text) |*byte| byte.* = alphabet[random.uintLessThan(usize, alphabet.len)];
        if (!std.unicode.utf8ValidateSlice(text)) continue;
        try expectRoundTrip(text, text, random.uintLessThan(u8, 3));
    }
}

test "fuzz: Reader gives back what Writer wrote" {
    try testing.fuzz({}, fuzzWriter, .{});
}

fn fuzzWriter(_: void, smith: *testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    expectRoundTrip(text, text, 2) catch |err| switch (err) {
        // The writer refuses text that XML cannot hold.
        error.InvalidCharacter => return,
        else => return err,
    };
}
