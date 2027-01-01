//! Tests of `stdx.grammars.svg.Writer`.

const std = @import("std");
const testing = std.testing;
const svg = @import("../svg.zig");
const xml = @import("../../xml/xml.zig");

/// The memory of an XML writer and its output.
const Output = struct {
    open: [8]xml.Writer.Open = undefined,
    names: [16][]const u8 = undefined,
    bytes: [8192]u8 = undefined,
    out: std.Io.Writer = undefined,
    writer: xml.Writer = undefined,

    fn start(output: *Output, indent: u8) svg.Writer {
        output.out = .fixed(&output.bytes);
        output.writer = .init(&output.out, .{ .open = &output.open, .attributes = &output.names }, .{ .indent = indent });
        return .init(&output.writer);
    }
};

test "Writer writes each element" {
    var output: Output = .{};
    var writer = output.start(2);
    try writer.begin(.{ .view_box = .{ .width = 100, .height = 50 }, .width = .{ .value = 10, .unit = .mm } });
    try writer.title("a < b");
    try writer.group(.{ .id = "g1", .fill = .none, .stroke = .current_colour, .stroke_width = 0.5 });
    try writer.rect(.{ .x = 1, .y = 1, .width = 8, .height = 4, .ry = 1 }, .{ .opacity = 0.5 });
    try writer.circle(.{ .r = 4 }, .{ .fill = .{ .url = "#a" } });
    try writer.ellipse(.{ .cx = 1, .rx = 2, .ry = 3 }, .{ .class = "x y", .style = "stroke-linecap: round" });
    try writer.line(.{ .x2 = 10, .y2 = 5 }, .{ .transform = &.{ .{ .translate = .{ .x = 1 } }, .{ .skew_x = 2 } } });
    try writer.polyline(&.{ .{ .x = 0, .y = 0 }, .{ .x = 5, .y = -5 } }, .{});
    try writer.polygon(&.{}, .{});
    var path = try writer.path(.{ .fill = .{ .colour = .{ .r = 255, .g = 0, .b = 0, .a = 255 } } });
    try path.command(.{ .move_to = .{ .x = 0, .y = 0 } });
    try path.step(.{ .command = .{ .line_to = .{ .x = 10, .y = 5 } }, .is_relative = true });
    try path.command(.close);
    try path.end();
    try writer.text(.{ .x = 2, .y = 10 }, "5 < 6", .{});
    try writer.end();
    try writer.end();

    try testing.expectEqualStrings(
        \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50" width="10mm">
        \\  <title>a &lt; b</title>
        \\  <g id="g1" fill="none" stroke="currentColor" stroke-width="0.5">
        \\    <rect x="1" y="1" width="8" height="4" rx="0" ry="1" opacity="0.5"/>
        \\    <circle r="4" fill="url(#a)"/>
        \\    <ellipse cx="1" rx="2" ry="3" class="x y" style="stroke-linecap: round"/>
        \\    <line x2="10" y2="5" transform="translate(1 0) skewX(2)"/>
        \\    <polyline points="0,0 5,-5"/>
        \\    <polygon points=""/>
        \\    <path fill="#ff0000" d="M 0 0 l 10 5 Z"/>
        \\    <text x="2" y="10">5 &lt; 6</text>
        \\  </g>
        \\</svg>
        \\
    , output.out.buffered());
}

test "Writer refuses a value and writes nothing" {
    var output: Output = .{};
    var writer = output.start(0);
    try testing.expectError(error.Unbalanced, writer.circle(.{ .r = 1 }, .{}));
    try testing.expectError(error.Unbalanced, writer.path(.{}));
    try testing.expectError(error.NegativeSize, writer.begin(.{ .view_box = .{ .width = -1, .height = 1 } }));
    try testing.expectError(error.NegativeSize, writer.begin(.{ .width = .{ .value = -1 } }));
    try testing.expectEqualStrings("", output.out.buffered());
    try writer.begin(.{});
    const before = output.out.end;

    const inf = std.math.inf(f32);
    try testing.expectError(error.NotFinite, writer.circle(.{ .r = inf }, .{}));
    try testing.expectError(error.NotFinite, writer.circle(.{ .cx = std.math.nan(f32), .r = 1 }, .{}));
    try testing.expectError(error.NotFinite, writer.line(.{}, .{ .transform = &.{.{ .rotate = .{ .degrees = inf } }} }));
    try testing.expectError(error.NotFinite, writer.polygon(&.{.{ .x = 0, .y = -inf }}, .{}));
    try testing.expectError(error.NegativeSize, writer.rect(.{ .width = -1, .height = 1 }, .{}));
    try testing.expectError(error.NegativeSize, writer.group(.{ .stroke_width = -1 }));
    try testing.expectError(error.InvalidPaint, writer.group(.{ .fill = .{ .url = "a b" } }));
    try testing.expectError(error.InvalidPaint, writer.group(.{ .fill = .{ .url = "" } }));
    try testing.expectError(error.InvalidCharacter, writer.group(.{ .id = "\x00" }));
    try testing.expectError(error.InvalidCharacter, writer.text(.{ .x = 0, .y = 0 }, "\xff", .{}));
    try testing.expectError(error.InvalidCharacter, writer.title("\x01"));
    try testing.expectEqual(before, output.out.end);

    var path = try writer.path(.{});
    try testing.expectError(error.InvalidPath, path.command(.close));
    try path.command(.{ .move_to = .{ .x = 0, .y = 0 } });
    try testing.expectError(error.NotFinite, path.command(.{ .horizontal_to = inf }));
    try path.end();
    try writer.end();
    try testing.expectError(error.Unbalanced, writer.end());
    try testing.expectEqualStrings(
        \\<svg xmlns="http://www.w3.org/2000/svg"><path d="M 0 0"/></svg>
    , output.out.buffered());
}

test "Writer refuses more attributes than the XML writer holds" {
    var open: [4]xml.Writer.Open = undefined;
    var names: [1][]const u8 = undefined;
    var bytes: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&bytes);
    var inner: xml.Writer = .init(&out, .{ .open = &open, .attributes = &names }, .{});
    var writer: svg.Writer = .init(&inner);
    try writer.begin(.{});
    const before = out.end;
    try testing.expectError(error.TooManyAttributes, writer.rect(.{ .width = 1, .height = 1 }, .{}));
    try testing.expectError(error.TooManyAttributes, writer.path(.{ .id = "a" }));
    try testing.expectEqual(before, out.end);
}

test "fuzz: Document reads what Writer writes" {
    try testing.fuzz({}, fuzzWriter, .{});
}

fn fuzzWriter(_: void, smith: *testing.Smith) !void {
    var input: [64]u8 = undefined;
    var numbers: [8]f32 = undefined;
    for (&numbers) |*number| number.* = @bitCast(smith.value(u32));
    try expectRoundTrip(input[0..smith.slice(&input)], numbers);
}

/// Writes a drawing with the values, and reads back each value that the writer
/// did not refuse.
fn expectRoundTrip(content: []const u8, numbers: [8]f32) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var output: Output = .{};
    var writer = output.start(0);
    try writer.begin(.{});

    const rectangle: svg.Rectangle = .{ .x = numbers[0], .y = numbers[1], .width = numbers[2], .height = numbers[3], .rx = numbers[4], .ry = numbers[5] };
    const has_rect = try accept(writer.rect(rectangle, .{ .id = content }));
    const line: svg.Line = .{ .x1 = numbers[4], .y1 = numbers[5], .x2 = numbers[6], .y2 = numbers[7] };
    const has_line = try accept(writer.line(line, .{ .style = content }));
    const has_text = try accept(writer.text(.{ .x = numbers[0], .y = numbers[7] }, content, .{ .fill = .{ .url = content } }));
    try writer.end();

    var document: svg.Document = try .parse(gpa, output.out.buffered(), .{});
    var children = document.elements(document.root());
    if (has_rect) {
        const element = children.next().?;
        try testing.expectEqual(rectangle, (try document.shape(gpa, element)).?.rect);
        try testing.expectEqualStrings(content, (try document.attribute(gpa, element, "id")).?);
    }
    if (has_line) {
        const element = children.next().?;
        try testing.expectEqual(line, (try document.shape(gpa, element)).?.line);
    }
    if (has_text) {
        const element = children.next().?;
        const paint: svg.Paint = try .parse((try document.attribute(gpa, element, "fill")).?);
        try testing.expectEqualStrings(content, paint.url);
    }
    try testing.expectEqual(null, children.next());
}

/// Gives `false` for a value that the writer refuses.
fn accept(result: svg.Writer.Error!void) !bool {
    result catch |err| switch (err) {
        error.NotFinite, error.NegativeSize, error.InvalidCharacter, error.InvalidPaint => return false,
        else => return err,
    };
    return true;
}

test "Document reads random drawings of Writer" {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const pieces = [_][]const u8{ "a", "#", " ", "&", "<", ">", "\"", "'", "\t", "\n", "\r", ";", "fill:", "é", "]]>" };
    var buffer: [128]u8 = undefined;
    for (0..2_000) |_| {
        var len: usize = 0;
        for (0..random.uintLessThan(usize, 8)) |_| {
            const piece = pieces[random.uintLessThan(usize, pieces.len)];
            @memcpy(buffer[len..][0..piece.len], piece);
            len += piece.len;
        }
        var numbers: [8]f32 = undefined;
        for (&numbers) |*number| number.* = if (random.boolean()) @bitCast(random.int(u32)) else @floatFromInt(random.uintLessThan(u16, 100));
        try expectRoundTrip(buffer[0..len], numbers);
    }
}
