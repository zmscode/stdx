//! Tests of `stdx.grammars.svg.Document`.

const std = @import("std");
const testing = std.testing;
const svg = @import("../svg.zig");
const syntax = @import("../../../syntax/syntax.zig");

const text =
    \\<?xml version="1.0"?>
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    \\  <!-- shapes -->
    \\  <title>Demo &amp; test</title>
    \\  <g fill="red">
    \\    <rect x="1" y="2" width="3" height="4" rx="1" style="fill: blue; fill:#010203"/>
    \\    <circle cx="5" r="1in" fill="green"/>
    \\    <ellipse rx="2" ry="3"/>
    \\    <line x2="4" y2="5"/>
    \\    <polyline points="0,0 1,1"/>
    \\    <polygon/>
    \\    <path d="M0 0&#10;h1"/>
    \\    <svg:path/>
    \\    <foreignObject/>
    \\  </g>
    \\</svg>
;

test "Document gives elements, properties and shapes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var document: svg.Document = try .parse(gpa, text, .{});

    try testing.expectEqual(svg.ViewBox{ .width = 24, .height = 24 }, (try document.viewBox(gpa)).?);
    var top = document.elements(document.root());
    const title = top.next().?;
    try testing.expectEqual(.title, document.tag(title));
    const group = top.next().?;
    try testing.expectEqual(null, top.next());
    try testing.expectEqual(null, try document.shape(gpa, group));

    var children = document.elements(group);
    const rect = children.next().?;
    try testing.expectEqual(svg.Rectangle{ .x = 1, .y = 2, .width = 3, .height = 4, .rx = 1, .ry = 1 }, (try document.shape(gpa, rect)).?.rect);
    try testing.expectEqualStrings("#010203", (try document.property(gpa, rect, "fill")).?);
    const circle = children.next().?;
    try testing.expectEqual(svg.Circle{ .cx = 5, .r = 96 }, (try document.shape(gpa, circle)).?.circle);
    try testing.expectEqualStrings("green", (try document.property(gpa, circle, "fill")).?);
    // The property of a parent does not go to its children.
    const ellipse = children.next().?;
    try testing.expectEqual(null, try document.property(gpa, ellipse, "fill"));
    try testing.expectEqual(svg.Ellipse{ .rx = 2, .ry = 3 }, (try document.shape(gpa, ellipse)).?.ellipse);
    try testing.expectEqual(svg.Line{ .x2 = 4, .y2 = 5 }, (try document.shape(gpa, children.next().?)).?.line);
    try testing.expectEqualStrings("0,0 1,1", (try document.shape(gpa, children.next().?)).?.polyline);
    try testing.expectEqualStrings("", (try document.shape(gpa, children.next().?)).?.polygon);
    try testing.expectEqualStrings("M0 0\nh1", (try document.shape(gpa, children.next().?)).?.path);
    try testing.expectEqual(.path, document.tag(children.next().?));
    try testing.expectEqual(.other, document.tag(children.next().?));
    try testing.expectEqual(null, children.next());
}

test "Document refuses another root, and a length that needs more" {
    var diagnostic: syntax.Diagnostic = .{};
    const options: @import("../../xml/xml.zig").Document.Options = .{ .diagnostic = &diagnostic };
    try testing.expectError(error.NotSvg, svg.Document.parse(testing.allocator, "\n<html/>", options));
    try testing.expectEqual(2, diagnostic.place.line);
    try testing.expectError(error.MismatchedTag, svg.Document.parse(testing.allocator, "<svg></g>", options));

    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var document: svg.Document = try .parse(gpa, "<svg viewBox='1'><rect width='50%'/><rect x='a'/></svg>", .{});
    var children = document.elements(document.root());
    try testing.expectError(error.UnsupportedLength, document.shape(gpa, children.next().?));
    try testing.expectError(error.InvalidLength, document.shape(gpa, children.next().?));
    try testing.expectError(error.InvalidViewBox, document.viewBox(gpa));
}

test "Document reads auto radii, and an important property" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var document: svg.Document = try .parse(gpa,
        \\<svg><rect rx="auto" ry="2"/><ellipse rx="5"/><ellipse rx="auto" ry="4"/>
        \\<g style="fill: red !important; FILL: blue; stroke:" stroke="teal"/></svg>
    , .{});
    var children = document.elements(document.root());
    try testing.expectEqual(2, (try document.shape(gpa, children.next().?)).?.rect.rx);
    try testing.expectEqual(svg.Ellipse{ .rx = 5, .ry = 5 }, (try document.shape(gpa, children.next().?)).?.ellipse);
    try testing.expectEqual(svg.Ellipse{ .rx = 4, .ry = 4 }, (try document.shape(gpa, children.next().?)).?.ellipse);
    const group = children.next().?;
    try testing.expectEqualStrings("red", (try document.property(gpa, group, "fill")).?);
    try testing.expectEqualStrings("teal", (try document.property(gpa, group, "stroke")).?);
}

test "Document refuses a negative size and a length that does not fit" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var document: svg.Document = try .parse(gpa,
        \\<svg><rect width="-1"/><rect rx="-1"/><circle r="-1"/><ellipse ry="-1"/><circle r="1e38in"/></svg>
    , .{});
    var children = document.elements(document.root());
    for (0..4) |_| try testing.expectError(error.NegativeSize, document.shape(gpa, children.next().?));
    try testing.expectError(error.InvalidLength, document.shape(gpa, children.next().?));
}
