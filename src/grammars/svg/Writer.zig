//! Writes SVG as it goes, as a layer on `xml.Writer`. Each function checks all its
//! values before it writes, so a refused call writes nothing.

const std = @import("std");
const Io = std.Io;
const grammar = @import("../xml/xml.zig");
const chars = @import("../xml/chars.zig");
const paint_module = @import("paint.zig");
const path_module = @import("path.zig");
const shapes = @import("shapes.zig");
const values = @import("values.zig");
const Transform = @import("transform.zig").Transform;
const Command = path_module.Command;
const Step = path_module.Step;
const Point = path_module.Point;
const Paint = paint_module.Paint;

const Writer = @This();

// docs:context var xml: stdx.grammars.xml.Writer = undefined;
// docs:context var svg: stdx.grammars.svg.Writer = undefined;
// docs:context var path: stdx.grammars.svg.Writer.Path = undefined;
// docs:context const corners = [_]stdx.grammars.svg.Point{.{ .x = 0, .y = 0 }};

/// Why a call was refused. Then nothing is written.
pub const Error = grammar.Writer.Error || error{
    /// A number is infinite or not a number.
    NotFinite,
    /// A width, a height, a radius or a line width is less than 0.
    NegativeSize,
    /// A `url` is empty, or has a blank, a quote or a parenthesis.
    InvalidPaint,
    /// Path data does not start with a move.
    InvalidPath,
};

/// The properties that an element can have. `null` writes no attribute.
///
/// ```zig
/// // A red line, 2 units wide, without a fill.
/// const properties: stdx.grammars.svg.Properties = .{
///     .fill = .none,
///     .stroke = try .parse("red"),
///     .stroke_width = 2,
/// };
/// ```
pub const Properties = struct {
    /// The `id`.
    id: ?[]const u8 = null,
    /// The `class`.
    class: ?[]const u8 = null,
    /// The `fill`.
    fill: ?Paint = null,
    /// The `stroke`.
    stroke: ?Paint = null,
    /// The `stroke-width`.
    stroke_width: ?f32 = null,
    /// The `opacity`, from 0 to 1.
    opacity: ?f32 = null,
    /// The functions of `transform`. None writes no attribute.
    transform: []const Transform = &.{},
    /// The `style`, for each other property. Its pairs win over the attributes.
    style: ?[]const u8 = null,
};

/// The `<svg>` element.
///
/// ```zig
/// // An image of 24 by 24 units, which a browser shows at 48 pixels.
/// try svg.begin(stdx.grammars.svg.Root{
///     .view_box = .{ .width = 24, .height = 24 },
///     .width = try .parse("48"),
/// });
/// ```
pub const Root = struct {
    /// The `viewBox`.
    view_box: ?values.ViewBox = null,
    /// The `width`.
    width: ?values.Length = null,
    /// The `height`.
    height: ?values.Length = null,
    /// The properties of the whole drawing.
    properties: Properties = .{},
};

/// The value of one attribute.
const Value = union(enum) {
    /// A number.
    number: f32,
    /// A width, a height or a radius.
    size: f32,
    /// Plain text.
    text: []const u8,
    /// A paint.
    paint: Paint,
    /// A length with its unit.
    length: values.Length,
    /// A `viewBox`.
    view_box: values.ViewBox,
    /// A list of transforms.
    transform: []const Transform,
    /// A list of points.
    points: []const Point,
};

/// One attribute.
const Pair = struct {
    /// The name.
    name: []const u8,
    /// The value.
    value: Value,
};

/// The attributes of one element.
const Pairs = struct {
    /// Room for the attributes of each element, with all its properties.
    items: [16]Pair = undefined,
    /// The number of them.
    count: usize = 0,

    /// Adds one attribute.
    fn add(
        /// The list.
        pairs: *Pairs,
        /// The name.
        name: []const u8,
        /// The value.
        value: Value,
    ) void {
        pairs.items[pairs.count] = .{ .name = name, .value = value };
        pairs.count += 1;
    }

    /// Adds a number that is not 0, the default of SVG.
    fn addNumber(
        /// The list.
        pairs: *Pairs,
        /// The name.
        name: []const u8,
        /// The number.
        number: f32,
    ) void {
        if (number != 0) pairs.add(name, .{ .number = number });
    }

    /// Adds the properties that are set.
    fn addProperties(
        /// The list.
        pairs: *Pairs,
        /// The properties.
        properties: Properties,
    ) void {
        if (properties.id) |string| pairs.add("id", .{ .text = string });
        if (properties.class) |string| pairs.add("class", .{ .text = string });
        if (properties.fill) |paint| pairs.add("fill", .{ .paint = paint });
        if (properties.stroke) |paint| pairs.add("stroke", .{ .paint = paint });
        if (properties.stroke_width) |width| pairs.add("stroke-width", .{ .size = width });
        if (properties.opacity) |opacity| pairs.add("opacity", .{ .number = opacity });
        if (properties.transform.len > 0) pairs.add("transform", .{ .transform = properties.transform });
        if (properties.style) |string| pairs.add("style", .{ .text = string });
    }
};

/// Gets the XML.
xml: *grammar.Writer,

/// Makes a writer on an XML writer.
///
/// ```zig
/// var svg: stdx.grammars.svg.Writer = .init(&xml);
/// ```
///
/// Returns the writer.
pub fn init(
    /// The XML writer. It needs room for 2 or more elements and 16 attributes.
    xml: *grammar.Writer,
) Writer {
    return .{ .xml = xml };
}

/// Starts the `<svg>` element, with its namespace.
///
/// ```zig
/// try svg.begin(.{ .view_box = .{ .width = 24, .height = 24 } });
/// ```
///
/// Errors: those of `Error`.
pub fn begin(
    /// The writer.
    writer: *Writer,
    /// The attributes of the drawing.
    root: Root,
) Error!void {
    var pairs: Pairs = .{};
    pairs.add("xmlns", .{ .text = "http://www.w3.org/2000/svg" });
    if (root.view_box) |box| pairs.add("viewBox", .{ .view_box = box });
    if (root.width) |length| pairs.add("width", .{ .length = length });
    if (root.height) |length| pairs.add("height", .{ .length = length });
    pairs.addProperties(root.properties);

    try writer.open("svg", &pairs, 0);
}

/// Starts a `<g>` element. `end` ends it.
///
/// ```zig
/// try svg.group(.{ .fill = .none });
/// ```
///
/// Errors: those of `Error`.
pub fn group(
    /// The writer.
    writer: *Writer,
    /// The properties of the group.
    properties: Properties,
) Error!void {
    var pairs: Pairs = .{};
    try writer.child("g", &pairs, properties);
}

/// Ends the open group, or else the drawing. At the end of the drawing, it also
/// ends the XML document.
///
/// ```zig
/// try svg.end();
/// ```
///
/// Errors:
/// - `error.Unbalanced`: nothing is open.
/// - `error.WriteFailed`.
pub fn end(
    /// The writer.
    writer: *Writer,
) Error!void {
    try writer.xml.end();
    if (writer.xml.depth == 0) try writer.xml.finish();
}

/// Writes a `<rect>`.
///
/// ```zig
/// try svg.rect(.{ .x = 1, .y = 1, .width = 8, .height = 4 }, .{ .fill = .none });
/// ```
///
/// Errors: those of `Error`.
pub fn rect(
    /// The writer.
    writer: *Writer,
    /// The shape.
    shape: shapes.Rectangle,
    /// Its properties.
    properties: Properties,
) Error!void {
    var pairs: Pairs = .{};
    pairs.addNumber("x", shape.x);
    pairs.addNumber("y", shape.y);
    pairs.add("width", .{ .size = shape.width });
    pairs.add("height", .{ .size = shape.height });
    // A reader takes an absent radius from the other one, so both are written.
    if (shape.rx != 0 or shape.ry != 0) {
        pairs.add("rx", .{ .size = shape.rx });
        pairs.add("ry", .{ .size = shape.ry });
    }
    try writer.leaf("rect", &pairs, properties);
}

/// Writes a `<circle>`.
///
/// ```zig
/// try svg.circle(.{ .cx = 5, .cy = 5, .r = 4 }, .{});
/// ```
///
/// Errors: those of `Error`.
pub fn circle(
    /// The writer.
    writer: *Writer,
    /// The shape.
    shape: shapes.Circle,
    /// Its properties.
    properties: Properties,
) Error!void {
    var pairs: Pairs = .{};
    pairs.addNumber("cx", shape.cx);
    pairs.addNumber("cy", shape.cy);
    pairs.add("r", .{ .size = shape.r });
    try writer.leaf("circle", &pairs, properties);
}

/// Writes an `<ellipse>`.
///
/// ```zig
/// try svg.ellipse(.{ .rx = 4, .ry = 2 }, .{});
/// ```
///
/// Errors: those of `Error`.
pub fn ellipse(
    /// The writer.
    writer: *Writer,
    /// The shape.
    shape: shapes.Ellipse,
    /// Its properties.
    properties: Properties,
) Error!void {
    var pairs: Pairs = .{};
    pairs.addNumber("cx", shape.cx);
    pairs.addNumber("cy", shape.cy);
    pairs.add("rx", .{ .size = shape.rx });
    pairs.add("ry", .{ .size = shape.ry });
    try writer.leaf("ellipse", &pairs, properties);
}

/// Writes a `<line>`. It shows only with a `stroke`.
///
/// ```zig
/// try svg.line(.{ .x2 = 10, .y2 = 5 }, .{ .stroke = .current_colour });
/// ```
///
/// Errors: those of `Error`.
pub fn line(
    /// The writer.
    writer: *Writer,
    /// The shape.
    shape: shapes.Line,
    /// Its properties.
    properties: Properties,
) Error!void {
    var pairs: Pairs = .{};
    pairs.addNumber("x1", shape.x1);
    pairs.addNumber("y1", shape.y1);
    pairs.addNumber("x2", shape.x2);
    pairs.addNumber("y2", shape.y2);
    try writer.leaf("line", &pairs, properties);
}

/// Writes a `<polyline>`.
///
/// ```zig
/// try svg.polyline(&.{ .{ .x = 0, .y = 0 }, .{ .x = 5, .y = 5 } }, .{ .fill = .none });
/// ```
///
/// Errors: those of `Error`.
pub fn polyline(
    /// The writer.
    writer: *Writer,
    /// The points.
    points: []const Point,
    /// Its properties.
    properties: Properties,
) Error!void {
    var pairs: Pairs = .{};
    pairs.add("points", .{ .points = points });
    try writer.leaf("polyline", &pairs, properties);
}

/// Writes a `<polygon>`.
///
/// ```zig
/// try svg.polygon(&corners, .{});
/// ```
///
/// Errors: those of `Error`.
pub fn polygon(
    /// The writer.
    writer: *Writer,
    /// The corners.
    points: []const Point,
    /// Its properties.
    properties: Properties,
) Error!void {
    var pairs: Pairs = .{};
    pairs.add("points", .{ .points = points });
    try writer.leaf("polygon", &pairs, properties);
}

/// Writes a `<text>` element.
///
/// ```zig
/// try svg.text(.{ .x = 2, .y = 10 }, "5 < 6", .{});
/// ```
///
/// Errors: those of `Error`.
pub fn text(
    /// The writer.
    writer: *Writer,
    /// The start of the base line.
    at: Point,
    /// Plain text.
    content: []const u8,
    /// Its properties.
    properties: Properties,
) Error!void {
    try checkText(content);
    var pairs: Pairs = .{};
    pairs.addNumber("x", at.x);
    pairs.addNumber("y", at.y);
    try writer.child("text", &pairs, properties);
    try writer.xml.text(content);
    try writer.xml.end();
}

/// Writes a `<title>`: the name of the open element, for a reader.
///
/// ```zig
/// try svg.title("Sales in May");
/// ```
///
/// Errors: those of `Error`.
pub fn title(
    /// The writer.
    writer: *Writer,
    /// Plain text.
    content: []const u8,
) Error!void {
    try checkText(content);
    var pairs: Pairs = .{};
    try writer.child("title", &pairs, .{});
    try writer.xml.text(content);
    try writer.xml.end();
}

/// Starts a `<path>`, whose commands come one at a time.
///
/// ```zig
/// var path = try svg.path(.{ .fill = .none });
/// try path.command(.{ .move_to = .{ .x = 0, .y = 0 } });
/// try path.end();
/// ```
///
/// Returns the open path. Call `Path.end` before another call of the writer.
///
/// Errors: those of `Error`.
pub fn path(
    /// The writer.
    writer: *Writer,
    /// Its properties.
    properties: Properties,
) Error!Path {
    var pairs: Pairs = .{};
    if (writer.xml.depth == 0) return error.Unbalanced;
    pairs.addProperties(properties);
    // The `d` comes after the properties, and needs a place.
    try writer.open("path", &pairs, 1);
    try writer.xml.attributeBegin("d");

    return .{ .xml = writer.xml };
}

/// An open `<path>`.
///
/// ```zig
/// var outline: stdx.grammars.svg.Writer.Path = try svg.path(.{});
/// try outline.command(.{ .move_to = .{ .x = 0, .y = 0 } });
/// try outline.command(.close);
/// try outline.end();
/// ```
pub const Path = struct {
    /// Gets the XML.
    xml: *grammar.Writer,
    /// `true` after the first command.
    has_commands: bool = false,

    /// Writes a command with absolute points.
    ///
    /// ```zig
    /// try path.command(.{ .line_to = .{ .x = 10, .y = 5 } });
    /// ```
    ///
    /// Errors: those of `step`.
    pub fn command(
        /// The path.
        open_path: *Path,
        /// The command.
        value: Command,
    ) Error!void {
        try open_path.step(.{ .command = value });
    }

    /// Writes a command with absolute or relative points.
    ///
    /// ```zig
    /// try path.step(.{ .command = .{ .vertical_to = 4 }, .is_relative = true });
    /// ```
    ///
    /// Errors:
    /// - `error.InvalidPath`: the first command is not a move.
    /// - `error.NotFinite`, `error.Unbalanced`, `error.WriteFailed`.
    pub fn step(
        /// The path.
        open_path: *Path,
        /// The command.
        value: Step,
    ) Error!void {
        if (!open_path.has_commands and value.command != .move_to) return error.InvalidPath;
        if (!isFinite(value.command)) return error.NotFinite;

        var buffer: [512]u8 = undefined;
        var out: Io.Writer = .fixed(&buffer);
        if (open_path.has_commands) try out.writeByte(' ');
        try value.format(&out);
        try open_path.xml.attributeValue(out.buffered());
        open_path.has_commands = true;
    }

    /// Ends the `d` attribute and the element.
    ///
    /// ```zig
    /// try path.end();
    /// ```
    ///
    /// Errors:
    /// - `error.Unbalanced`, `error.WriteFailed`.
    pub fn end(
        /// The path.
        open_path: *Path,
    ) Error!void {
        try open_path.xml.attributeEnd();
        try open_path.xml.end();
    }
};

/// Writes an element with no content, in the drawing.
fn leaf(
    /// The writer.
    writer: *Writer,
    /// The name of the element.
    name: []const u8,
    /// Its geometry.
    pairs: *Pairs,
    /// Its properties.
    properties: Properties,
) Error!void {
    try writer.child(name, pairs, properties);
    try writer.xml.end();
}

/// Starts an element in the drawing.
fn child(
    /// The writer.
    writer: *Writer,
    /// The name of the element.
    name: []const u8,
    /// Its own attributes.
    pairs: *Pairs,
    /// Its properties.
    properties: Properties,
) Error!void {
    if (writer.xml.depth == 0) return error.Unbalanced;
    pairs.addProperties(properties);
    try writer.open(name, pairs, 0);
}

/// Checks all the attributes, then writes the start of an element.
fn open(
    /// The writer.
    writer: *Writer,
    /// The name of the element.
    name: []const u8,
    /// The attributes.
    pairs: *const Pairs,
    /// The attributes that the caller adds after these.
    more: usize,
) Error!void {
    const items = pairs.items[0..pairs.count];
    if (items.len + more > writer.xml.buffers.attributes.len) return error.TooManyAttributes;
    for (items) |pair| try check(pair.value);

    try writer.xml.start(name);
    for (items) |pair| {
        try writer.xml.attributeBegin(pair.name);
        try writeValue(writer.xml, pair.value);
        try writer.xml.attributeEnd();
    }
}

/// Refuses a value that a reader cannot read.
fn check(
    /// The value.
    value: Value,
) Error!void {
    switch (value) {
        .number => |number| if (!std.math.isFinite(number)) return error.NotFinite,
        .size => |size| {
            if (!std.math.isFinite(size)) return error.NotFinite;
            if (size < 0) return error.NegativeSize;
        },
        .text => |content| try checkText(content),
        .paint => |paint| switch (paint) {
            .none, .current_colour, .colour => {},
            .url => |reference| {
                try checkText(reference);
                const is_wrong = std.mem.findAny(u8, reference, " \t\r\n\x0c\"'()") != null;
                if (reference.len == 0 or is_wrong) return error.InvalidPaint;
            },
        },
        .length => |length| {
            try check(.{ .size = length.value });
        },
        .view_box => |box| {
            if (!isFinite(box)) return error.NotFinite;
            if (box.width < 0 or box.height < 0) return error.NegativeSize;
        },
        .transform => |list| for (list) |transform| {
            if (!isFinite(transform)) return error.NotFinite;
        },
        .points => |list| for (list) |point| {
            if (!isFinite(point)) return error.NotFinite;
        },
    }
}

/// Writes the value of an open attribute.
fn writeValue(
    /// Gets the value.
    xml: *grammar.Writer,
    /// A checked value.
    value: Value,
) Error!void {
    var buffer: [512]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    switch (value) {
        .number, .size => |number| try out.print("{d}", .{number}),
        .text => |content| return xml.attributeValue(content),
        .paint => |paint| switch (paint) {
            // A reference can be longer than the buffer.
            .url => |reference| {
                try xml.attributeValue("url(");
                try xml.attributeValue(reference);
                return xml.attributeValue(")");
            },
            .none, .current_colour, .colour => try paint.format(&out),
        },
        .length => |length| try length.format(&out),
        .view_box => |box| try box.format(&out),
        .transform => |list| return writeList(xml, Transform, list),
        .points => |list| return writeList(xml, Point, list),
    }
    try xml.attributeValue(out.buffered());
}

/// Writes transforms or points, with a space between them.
fn writeList(
    /// Gets the value.
    xml: *grammar.Writer,
    /// The type of an item.
    comptime T: type,
    /// The items.
    list: []const T,
) Error!void {
    for (list, 0..) |item, index| {
        var buffer: [512]u8 = undefined;
        var out: Io.Writer = .fixed(&buffer);
        if (index > 0) try out.writeByte(' ');
        if (T == Point) try out.print("{d},{d}", .{ item.x, item.y }) else try item.format(&out);
        try xml.attributeValue(out.buffered());
    }
}

/// Tells if each number in a value is finite.
fn isFinite(
    /// A number, or a struct, union or array of numbers and flags.
    value: anytype,
) bool {
    switch (@typeInfo(@TypeOf(value))) {
        .float => return std.math.isFinite(value),
        .@"struct" => |info| {
            inline for (info.field_names) |name| {
                if (!isFinite(@field(value, name))) return false;
            }
            return true;
        },
        .@"union" => switch (value) {
            inline else => |payload| return isFinite(payload),
        },
        .array => {
            for (value) |item| {
                if (!isFinite(item)) return false;
            }
            return true;
        },
        // lint:allow switch_else: a flag and an empty payload have no number.
        else => return true,
    }
}

/// Refuses a text that XML cannot hold.
fn checkText(
    /// The text.
    content: []const u8,
) error{
    /// The text is not UTF-8 that XML permits.
    InvalidCharacter,
}!void {
    if (!std.unicode.utf8ValidateSlice(content) or chars.findBadChar(content) != null) {
        return error.InvalidCharacter;
    }
}
