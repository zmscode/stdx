//! An SVG file as a tree, with its shapes and properties.

const std = @import("std");
const Allocator = std.mem.Allocator;
const grammar = @import("../xml/xml.zig");
const shapes = @import("shapes.zig");
const values = @import("values.zig");
const Shape = shapes.Shape;

const Document = @This();

// docs:context const text: []const u8 = "<svg/>";
// docs:context var element: stdx.grammars.svg.Document.Index = undefined;
// docs:context var group: stdx.grammars.svg.Document.Index = undefined;
// docs:context var children: stdx.grammars.svg.Document.Elements = undefined;
// docs:context var count: usize = 0;
// docs:context const draw = struct { fn call(_: anytype) !void {} }.call;
// docs:context const visit = struct { fn call(_: anytype) !void {} }.call;

// docs:context var document: stdx.grammars.svg.Document = undefined;
// docs:context var count: usize = 0;

/// The place of a node in the tree.
pub const Index = grammar.Document.Index;

/// The elements that the module knows.
///
/// ```zig
/// // Count only the paths of a document.
/// const tag: stdx.grammars.svg.Document.Tag = document.tag(element);
/// if (tag == .path) count += 1;
/// ```
pub const Tag = enum {
    /// A drawing.
    svg,
    /// A group.
    g,
    /// Parts for later use.
    defs,
    /// A copy of another element.
    use,
    /// A path.
    path,
    /// A rectangle.
    rect,
    /// A circle.
    circle,
    /// An ellipse.
    ellipse,
    /// A line.
    line,
    /// Lines through points.
    polyline,
    /// A closed shape through points.
    polygon,
    /// Text.
    text,
    /// The name of its parent, for a reader.
    title,
    /// A description of its parent.
    desc,
    /// Each other element.
    other,
};

/// Why a text is not an SVG document.
pub const ParseError = grammar.Document.ParseError || error{
    /// The root element is not `svg`.
    NotSvg,
};

/// Why a value of an element cannot be read.
pub const ValueError = Allocator.Error || grammar.DecodeError || error{
    /// A geometry attribute is not a length, or is too large.
    InvalidLength,
    /// A width, a height or a radius is less than 0.
    NegativeSize,
    /// A length in `%`, `em` or `ex`, which depends on other values.
    UnsupportedLength,
};

/// The XML of the drawing.
xml: grammar.Document,

/// Reads an SVG file.
///
/// ```zig
/// var document: stdx.grammars.svg.Document = try .parse(gpa, text, .{});
/// defer document.deinit(gpa);
/// ```
///
/// Returns the document. It points into `text`, so keep the text.
///
/// Errors: those of `ParseError`.
pub fn parse(
    /// Holds the document.
    gpa: Allocator,
    /// The whole file.
    text: []const u8,
    /// The diagnostic and the limits.
    options: grammar.Document.Options,
) ParseError!Document {
    var document: Document = .{ .xml = try .parse(gpa, text, options) };
    errdefer document.deinit(gpa);
    if (document.tag(document.root()) != .svg) {
        if (options.diagnostic) |diagnostic| {
            const start = document.xml.tree.get(document.root()).start;
            diagnostic.* = .init(.of(text, start), "an `<svg>` element", "");
        }
        return error.NotSvg;
    }
    return document;
}

/// Frees the document. The text stays.
///
/// ```zig
/// defer document.deinit(gpa);
/// ```
pub fn deinit(
    /// The document.
    document: *Document,
    /// The allocator of `parse`.
    gpa: Allocator,
) void {
    document.xml.deinit(gpa);
}

/// Gives the `<svg>` element.
///
/// ```zig
/// var children = document.elements(document.root());
/// ```
///
/// Returns its index.
pub fn root(
    /// The document.
    document: *const Document,
) Index {
    return document.xml.root();
}

/// Gives the kind of an element. A prefix `svg:` does not change it.
///
/// ```zig
/// if (document.tag(element) == .path) try draw(element);
/// ```
///
/// Returns `.other` for each name that the module does not know.
pub fn tag(
    /// The document.
    document: *const Document,
    /// An element.
    index: Index,
) Tag {
    const full = document.xml.content(index);
    const name = if (std.mem.startsWith(u8, full, "svg:")) full["svg:".len..] else full;

    return std.meta.stringToEnum(Tag, name) orelse .other;
}

/// The child elements of an element, in order.
///
/// ```zig
/// var found: stdx.grammars.svg.Document.Elements = document.elements(document.root());
/// while (found.next()) |child| try visit(child);
/// ```
pub const Elements = struct {
    /// The document.
    document: *const Document,
    /// All the children.
    children: grammar.Document.Tree.Children,

    /// Gives the next child element. It skips text and comments.
    ///
    /// ```zig
    /// while (children.next()) |_| count += 1;
    /// ```
    ///
    /// Returns its index, or `null` after the last one.
    pub fn next(
        /// The iterator.
        iterator: *Elements,
    ) ?Index {
        // Each turn takes one child.
        while (iterator.children.next()) |child| {
            if (iterator.document.xml.tree.get(child).kind == .element) return child;
        }
        return null;
    }
};

/// Gives the child elements of an element.
///
/// ```zig
/// var children = document.elements(group);
/// while (children.next()) |child| try visit(child);
/// ```
///
/// Returns the iterator.
pub fn elements(
    /// The document.
    document: *const Document,
    /// An element.
    index: Index,
) Elements {
    return .{ .document = document, .children = document.xml.tree.children(index) };
}

/// Gives the value of an attribute, decoded.
///
/// ```zig
/// const id = try document.attribute(arena, element, "id") orelse "";
/// ```
///
/// Returns the text, or `null` when the element has no such attribute.
///
/// Errors: those of `xml.decodeAlloc`.
pub fn attribute(
    /// The document.
    document: *const Document,
    /// Holds a value that has references. Use an arena.
    arena: Allocator,
    /// An element.
    index: Index,
    /// The name.
    name: []const u8,
) (Allocator.Error || grammar.DecodeError)!?[]const u8 {
    const raw = document.xml.attribute(index, name) orelse return null;

    return try grammar.decodeAlloc(arena, raw, .attribute);
}

/// Gives a property such as `fill`: the pair of `style` with this name, or else the
/// attribute. It does not look at the parents of the element.
///
/// ```zig
/// const paint: stdx.grammars.svg.Paint = try .parse(try document.property(arena, element, "fill") orelse "black");
/// ```
///
/// Returns the text, or `null` when the element sets neither.
///
/// Errors: those of `attribute`.
pub fn property(
    /// The document.
    document: *const Document,
    /// Holds a value that has references. Use an arena.
    arena: Allocator,
    /// An element.
    index: Index,
    /// The name of the property.
    name: []const u8,
) (Allocator.Error || grammar.DecodeError)!?[]const u8 {
    var found: ?[]const u8 = null;
    var is_important = false;
    if (try document.attribute(arena, index, "style")) |text| {
        var style: values.Style = .init(text);
        // A later pair wins over an earlier one, unless only the earlier one is
        // important.
        while (style.next()) |declaration| {
            if (!std.ascii.eqlIgnoreCase(declaration.name, name)) continue;
            if (is_important and !declaration.is_important) continue;
            is_important = declaration.is_important;
            found = declaration.value;
        }
    }

    return found orelse try document.attribute(arena, index, name);
}

/// Gives the geometry of a basic shape. An absent number is 0. An absent or
/// `auto` `rx` or `ry` of a `rect` or an `ellipse` is the other one, as SVG says.
///
/// ```zig
/// if (try document.shape(arena, element)) |shape| try draw(shape);
/// ```
///
/// Returns `null` for an element that is not a basic shape.
///
/// Errors: those of `ValueError`.
pub fn shape(
    /// The document.
    document: *const Document,
    /// Holds a value that has references. Use an arena.
    arena: Allocator,
    /// An element.
    index: Index,
) ValueError!?Shape {
    return switch (document.tag(index)) {
        .rect => .{ .rect = try document.rectangle(arena, index) },
        .circle => .{ .circle = try document.numbers(shapes.Circle, arena, index) },
        .ellipse => .{ .ellipse = try document.ellipse(arena, index) },
        .line => .{ .line = try document.numbers(shapes.Line, arena, index) },
        .polyline => .{ .polyline = try document.attribute(arena, index, "points") orelse "" },
        .polygon => .{ .polygon = try document.attribute(arena, index, "points") orelse "" },
        .path => .{ .path = try document.attribute(arena, index, "d") orelse "" },
        .svg, .g, .defs, .use, .text, .title, .desc, .other => null,
    };
}

/// Reads a struct of `f32` fields from the attributes with their names.
fn numbers(
    /// The document.
    document: *const Document,
    /// The struct.
    comptime T: type,
    /// Holds a value.
    arena: Allocator,
    /// The element.
    index: Index,
) ValueError!T {
    var result: T = undefined;
    inline for (@typeInfo(T).@"struct".field_names) |name| {
        const value = try document.number(arena, index, name) orelse 0;
        const is_radius = comptime std.mem.startsWith(u8, name, "r");
        if (is_radius and value < 0) return error.NegativeSize;
        @field(result, name) = value;
    }
    return result;
}

/// Reads a `<rect>`.
fn rectangle(
    /// The document.
    document: *const Document,
    /// Holds a value.
    arena: Allocator,
    /// The element.
    index: Index,
) ValueError!shapes.Rectangle {
    const radius = try document.radii(arena, index);
    const result: shapes.Rectangle = .{
        .x = try document.number(arena, index, "x") orelse 0,
        .y = try document.number(arena, index, "y") orelse 0,
        .width = try document.number(arena, index, "width") orelse 0,
        .height = try document.number(arena, index, "height") orelse 0,
        .rx = radius[0],
        .ry = radius[1],
    };
    if (result.width < 0 or result.height < 0) return error.NegativeSize;

    return result;
}

/// Reads an `<ellipse>`.
fn ellipse(
    /// The document.
    document: *const Document,
    /// Holds a value.
    arena: Allocator,
    /// The element.
    index: Index,
) ValueError!shapes.Ellipse {
    const radius = try document.radii(arena, index);

    return .{
        .cx = try document.number(arena, index, "cx") orelse 0,
        .cy = try document.number(arena, index, "cy") orelse 0,
        .rx = radius[0],
        .ry = radius[1],
    };
}

/// Reads `rx` and `ry`. One that is absent or `auto` takes the value of the other.
fn radii(
    /// The document.
    document: *const Document,
    /// Holds a value.
    arena: Allocator,
    /// The element.
    index: Index,
) ValueError![2]f32 {
    var found: [2]?f32 = .{ null, null };
    for (&found, [2][]const u8{ "rx", "ry" }) |*radius, name| {
        const text = try document.attribute(arena, index, name) orelse continue;
        if (std.mem.eql(u8, std.mem.trim(u8, text, " \t\r\n\x0c"), "auto")) continue;
        const value = try document.number(arena, index, name) orelse continue;
        if (value < 0) return error.NegativeSize;
        radius.* = value;
    }

    return .{ found[0] orelse found[1] orelse 0, found[1] orelse found[0] orelse 0 };
}

/// Reads one geometry attribute in units of the drawing.
fn number(
    /// The document.
    document: *const Document,
    /// Holds a value.
    arena: Allocator,
    /// The element.
    index: Index,
    /// The name of the attribute.
    name: []const u8,
) ValueError!?f32 {
    const text = try document.attribute(arena, index, name) orelse return null;
    const length = try values.Length.parse(text);

    const pixels = length.pixels() orelse return error.UnsupportedLength;
    // A large number of inches does not fit in pixels.
    if (!std.math.isFinite(pixels)) return error.InvalidLength;

    return pixels;
}

/// Gives the `viewBox` of the drawing.
///
/// ```zig
/// const box = try document.viewBox(arena) orelse return;
/// ```
///
/// Returns `null` when the `<svg>` element has none.
///
/// Errors:
/// - `error.InvalidViewBox`.
/// - Those of `attribute`.
pub fn viewBox(
    /// The document.
    document: *const Document,
    /// Holds a value.
    arena: Allocator,
) (Allocator.Error || grammar.DecodeError || error{
    /// The attribute is not four numbers with sizes that are not negative.
    InvalidViewBox,
})!?values.ViewBox {
    const text = try document.attribute(arena, document.root(), "viewBox") orelse return null;

    return try values.ViewBox.parse(text);
}
