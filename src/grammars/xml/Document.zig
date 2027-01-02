//! A whole XML document as a tree, with its attributes in one list.

const std = @import("std");
const Allocator = std.mem.Allocator;
const syntax = @import("../../syntax/syntax.zig");
const decoding = @import("decode.zig");
const Reader = @import("Reader.zig");
const Writer = @import("Writer.zig");

const Document = @This();

// docs:context const text: []const u8 = "<svg/>";
// docs:context var element: stdx.grammars.xml.Document.Index = undefined;
// docs:context var out: *std.Io.Writer = undefined;
// docs:context var buffers: stdx.grammars.xml.Writer.Buffers = undefined;

/// What a node of the tree is.
///
/// ```zig
/// const kind: stdx.grammars.xml.Document.Kind = document.tree.get(element).kind;
/// if (kind == .element) std.log.info("{s}", .{document.content(element)});
/// ```
pub const Kind = enum {
    /// The root of the tree, which holds the root element and the comments
    /// around it.
    document,
    /// An element.
    element,
    /// Text between tags.
    text,
    /// A `<![CDATA[` part.
    cdata,
    /// A comment.
    comment,
};

/// The tree of a document.
pub const Tree = syntax.Tree(Kind);

/// The place of a node in the tree.
pub const Index = Tree.Index;

/// What a node holds beside its place.
///
/// ```zig
/// // The name of an element, and the number of its attributes.
/// const data: stdx.grammars.xml.Document.Data = document.data.get(0);
/// std.log.info("{s}: {d}", .{ data.content, data.attributes_len });
/// ```
pub const Data = struct {
    /// The name of an element, or the bytes of a text, a CDATA part or a comment
    /// as the file has them. Empty for the document.
    content: []const u8,
    /// The first attribute of the node in `attributes`.
    attributes_start: u32,
    /// The number of attributes of the node.
    attributes_len: u32,
};

/// One attribute of one element.
///
/// ```zig
/// // Look at all attributes of all elements.
/// for (0..document.attributes.len) |number| {
///     const entry: stdx.grammars.xml.Document.Attribute = document.attributes.get(number);
///     std.log.info("{s}={s}", .{ entry.name, entry.value });
/// }
/// ```
pub const Attribute = struct {
    /// The element.
    owner: Index,
    /// The name.
    name: []const u8,
    /// The bytes between the quotes. Decode them with `decode` and `.attribute`.
    value: []const u8,
};

/// The options of `parse`.
///
/// ```zig
/// const options: stdx.grammars.xml.Document.Options = .{ .nodes_max = 10_000 };
/// ```
pub const Options = struct {
    /// Gets the place of an error in the XML.
    diagnostic: ?*syntax.Diagnostic = null,
    /// The largest number of nodes.
    nodes_max: u32 = 1 << 20,
    /// The largest depth of the elements.
    depth_max: u32 = 256,
    /// The largest number of attributes of one element. It is 1024 at most.
    attributes_max: u32 = 256,
};

/// Why a text cannot be a document.
pub const ParseError = Reader.Error || Tree.Error || error{
    /// The text has 4 GiB or more.
    TooLong,
};

/// The nodes, in the order of the text. The first one is the document.
tree: Tree,
/// What each node holds, at the index of the node.
data: std.MultiArrayList(Data) = .empty,
/// The attributes of all elements, in the order of the text.
attributes: std.MultiArrayList(Attribute) = .empty,

/// Reads a whole document.
///
/// ```zig
/// var document: stdx.grammars.xml.Document = try .parse(gpa, text, .{});
/// defer document.deinit(gpa);
/// ```
///
/// Returns the document. It points into `text`, so keep the text.
///
/// Errors:
/// - Those of `Reader.next`.
/// - `error.TooManyNodes`, `error.TooLong` and `error.OutOfMemory`.
pub fn parse(
    /// Holds the document.
    gpa: Allocator,
    /// The whole document.
    text: []const u8,
    /// The diagnostic and the limits.
    options: Options,
) ParseError!Document {
    if (text.len >= std.math.maxInt(u32)) return error.TooLong;
    const open = try gpa.alloc([]const u8, options.depth_max);
    defer gpa.free(open);

    var document: Document = .{ .tree = .init(text) };
    errdefer document.deinit(gpa);
    document.tree.nodes_max = options.nodes_max;
    var reader: Reader = .init(text, .{ .open = open }, .{
        .diagnostic = options.diagnostic,
        .attributes_max = options.attributes_max,
    });

    _ = try document.tree.open(gpa, .document, 0);
    try document.data.append(gpa, .{ .content = "", .attributes_start = 0, .attributes_len = 0 });
    // Each event takes a byte of the text, or ends an empty element.
    while (try reader.next()) |event| try document.take(gpa, &reader, event);
    document.tree.close(@intCast(text.len));

    return document;
}

/// Adds the node of one event.
fn take(
    /// The document.
    document: *Document,
    /// Holds the document.
    gpa: Allocator,
    /// The reader, after the event.
    reader: *const Reader,
    /// The event.
    event: Reader.Event,
) ParseError!void {
    const start: u32 = @intCast(reader.event_start);
    const end: u32 = @intCast(reader.cursor.index);
    const kind: Kind, const bytes: []const u8 = switch (event) {
        .element_start => |element| .{ .element, element.name },
        .element_end => return document.tree.close(end),
        .text => |found| .{ .text, found },
        .cdata => |found| .{ .cdata, found },
        .comment => |found| .{ .comment, found },
    };

    const index = if (kind == .element)
        try document.tree.open(gpa, kind, start)
    else
        try document.tree.add(gpa, kind, start, end - start);

    const first: u32 = @intCast(document.attributes.len);
    if (event == .element_start) {
        var attributes = event.element_start.attributes();
        // Each turn takes one attribute of the tag.
        while (attributes.next()) |found| {
            try document.attributes.append(gpa, .{ .owner = index, .name = found.name, .value = found.value });
        }
    }
    try document.data.append(gpa, .{
        .content = bytes,
        .attributes_start = first,
        .attributes_len = @intCast(document.attributes.len - first),
    });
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
    document.tree.deinit(gpa);
    document.data.deinit(gpa);
    document.attributes.deinit(gpa);
}

/// Gives the root element.
///
/// ```zig
/// const svg = document.root();
/// ```
///
/// Returns its index.
pub fn root(
    /// The document.
    document: *const Document,
) Index {
    var children = document.tree.children(.root);
    // A parsed document has one root element.
    while (children.next()) |child| {
        if (document.tree.get(child).kind == .element) return child;
    }
    unreachable;
}

/// Gives the name of an element, or the bytes of another node.
///
/// ```zig
/// const name = document.content(document.root());
/// ```
///
/// Returns a part of the text.
pub fn content(
    /// The document.
    document: *const Document,
    /// A node.
    index: Index,
) []const u8 {
    return document.data.items(.content)[@backingInt(index)];
}

/// Finds an attribute of an element by its name.
///
/// ```zig
/// const width = document.attribute(element, "width") orelse "0";
/// ```
///
/// Returns the bytes between its quotes, or `null` when the element has none.
pub fn attribute(
    /// The document.
    document: *const Document,
    /// A node.
    index: Index,
    /// The name.
    name: []const u8,
) ?[]const u8 {
    const at = @backingInt(index);
    const first = document.data.items(.attributes_start)[at];
    const count = document.data.items(.attributes_len)[at];
    const names = document.attributes.items(.name)[first..][0..count];
    for (names, first..) |found, which| {
        if (std.mem.eql(u8, found, name)) return document.attributes.items(.value)[which];
    }
    return null;
}

/// Writes the document through a writer: elements, attributes, text, CDATA parts
/// and comments. It does not keep the spaces inside tags, the type of the quotes,
/// the XML declaration or a `<!DOCTYPE>`.
///
/// ```zig
/// var writer: stdx.grammars.xml.Writer = .init(out, buffers, .{});
/// try document.write(gpa, &writer);
/// ```
///
/// Errors:
/// - `error.TooDeep` and `error.TooManyAttributes`: the buffers of `writer` are
///   too small.
/// - `error.WriteFailed` and `error.OutOfMemory`.
pub fn write(
    /// The document.
    document: *const Document,
    /// Holds the decoded texts while the function runs.
    gpa: Allocator,
    /// A writer that has written nothing, or a declaration.
    writer: *Writer,
) (Writer.Error || Allocator.Error || decoding.DecodeError)!void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    // The first node after each open element, the innermost last.
    var ends: std.ArrayList(u32) = .empty;

    const kinds = document.tree.nodes.items(.kind);
    const node_ends = document.tree.nodes.items(.end);
    for (1..document.tree.nodes.len) |at| {
        try endElements(writer, &ends, at);
        const index: Index = @fromBackingInt(@intCast(at));
        const text = document.content(index);
        switch (kinds[at]) {
            .element => {
                try document.writeStart(arena.allocator(), writer, index);
                // An indent must not go into an element with text: it would change it.
                var children = document.tree.children(index);
                while (children.next()) |child| {
                    const kind = kinds[@backingInt(child)];
                    if (kind == .text or kind == .cdata) writer.buffers.open[writer.depth - 1].has_text = true;
                }
                try ends.append(arena.allocator(), @backingInt(node_ends[at]));
            },
            .text => try writer.text(try decoding.decodeAlloc(arena.allocator(), text, .text)),
            .cdata => try writer.cdata(try decoding.decodeAlloc(arena.allocator(), text, .cdata)),
            .comment => try writer.comment(text),
            // Only the first node is the document.
            .document => unreachable,
        }
    }
    try endElements(writer, &ends, document.tree.nodes.len);
    try writer.finish();
}

/// Ends each element whose last child is before the node `at`.
fn endElements(
    /// The writer.
    writer: *Writer,
    /// The first node after each open element.
    ends: *std.ArrayList(u32),
    /// The next node.
    at: usize,
) Writer.Error!void {
    while (ends.items.len > 0 and ends.items[ends.items.len - 1] == at) {
        _ = ends.pop();
        try writer.end();
    }
}

/// Writes the start tag of an element with its attributes.
fn writeStart(
    /// The document.
    document: *const Document,
    /// Holds the decoded values.
    arena: Allocator,
    /// The writer.
    writer: *Writer,
    /// The element.
    index: Index,
) (Writer.Error || Allocator.Error || decoding.DecodeError)!void {
    try writer.start(document.content(index));
    const at = @backingInt(index);
    const first = document.data.items(.attributes_start)[at];
    const count = document.data.items(.attributes_len)[at];
    const names = document.attributes.items(.name)[first..][0..count];
    const values = document.attributes.items(.value)[first..][0..count];
    for (names, values) |name, value| {
        try writer.attribute(name, try decoding.decodeAlloc(arena, value, .attribute));
    }
}
