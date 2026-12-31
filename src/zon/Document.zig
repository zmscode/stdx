//! The text of a `.zon` file, edited in place: comments, order and layout stay.
//!
//! A path names a value: `rules.long_functions.level`, or `include.1` for the
//! second item of a list. The empty path is the whole file.
//!
//! Each edit copies and parses the whole text. An edit that fails changes nothing.
//!
//! ```zig
//! // Add a directory to a list. The comment of the person stays.
//! const source = ".{\n    // What to check.\n    .include = .{\"src\"},\n}\n";
//! var document: stdx.zon.Document = try .init(gpa, source);
//! defer document.deinit();
//! try document.append("include", "tools");
//! std.debug.assert(document.has("include.1"));
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;
const Node = Ast.Node.Index;

const zon = @import("zon.zig");
const fmt = @import("../fmt/fmt.zig");

/// The type of this file: one document.
const Document = @This();

/// Allocates the text and the tree.
gpa: Allocator,
/// The text of the file. The document owns it.
text: [:0]u8,
/// The syntax tree of `text`. Each edit makes it again.
tree: Ast,

/// The errors of an edit and of a read from a document. `error.OutOfMemory` means
/// that an allocation failed.
///
/// ```zig
/// // A path that does not exist is an error that the caller can report.
/// var document: stdx.zon.Document = try .init(gpa, ".{ .port = 80 }");
/// defer document.deinit();
/// try std.testing.expectError(error.PathNotFound, document.raw("host"));
/// ```
pub const Error = error{
    /// The text is not valid ZON, or a new value is not one value alone.
    InvalidZon,
    /// The path names no value.
    PathNotFound,
    /// The path needs a struct or a list, and the value is not one.
    NotAContainer,
} || Allocator.Error;

/// The errors of `open`: those of `Error`, and those of reading a file.
///
/// ```zig
/// // The file is not there.
/// const result = stdx.zon.Document.open(gpa, io, .cwd(), "absent.zon");
/// try std.testing.expectError(error.FileNotFound, result);
/// ```
pub const OpenError = Error || Io.Dir.ReadFileAllocError;

/// The white space that one more level of a new line gets.
const indent_step = "    ";

/// Makes a document from text.
///
/// ```zig
/// // Edit text that the program already has.
/// var document: stdx.zon.Document = try .init(gpa, ".{ .port = 80 }");
/// defer document.deinit();
/// ```
///
/// Returns the document. The caller calls `deinit` on it.
///
/// Errors:
/// - `error.InvalidZon`: the text is not valid ZON, or it has a field twice.
/// - `error.OutOfMemory`: an allocation failed.
pub fn init(
    /// Allocates the document. It must live as long as the document.
    gpa: Allocator,
    /// The ZON text. The function copies it.
    source: []const u8,
) Error!Document {
    const text = try gpa.dupeSentinel(u8, source, 0);
    errdefer gpa.free(text);

    return .{ .gpa = gpa, .text = text, .tree = try parseTree(gpa, text) };
}

/// Reads a file into a document. The file can have a maximum of 16 MiB.
///
/// ```zig
/// // Open a settings file that a person wrote.
/// try stdx.zon.writeBytes(io, .cwd(), "open.zon", ".{ .port = 80 }\n");
/// var document: stdx.zon.Document = try .open(gpa, io, .cwd(), "open.zon");
/// defer document.deinit();
/// ```
///
/// Returns the document. The caller calls `deinit` on it.
///
/// Errors:
/// - `error.StreamTooLong`: the file is larger than 16 MiB.
/// - `error.InvalidZon`: the text is not valid ZON.
/// - The other errors of `OpenError`.
pub fn open(
    /// Allocates the document. It must live as long as the document.
    gpa: Allocator,
    /// Reads the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file.
    path: []const u8,
) OpenError!Document {
    const contents = try dir.readFileAlloc(io, path, gpa, .limited(16 * 1024 * 1024));
    defer gpa.free(contents);

    return init(gpa, contents);
}

/// Frees the text and the tree.
///
/// ```zig
/// var document: stdx.zon.Document = try .init(gpa, ".{}");
/// // One call frees all the memory of the document.
/// defer document.deinit();
/// ```
pub fn deinit(
    /// The document. Do not use it after this call.
    document: *Document,
) void {
    document.tree.deinit(document.gpa);
    document.gpa.free(document.text);
}

/// Gives the whole text of the document.
///
/// ```zig
/// // Show the result of an edit before you save it.
/// var document: stdx.zon.Document = try .init(gpa, ".{ .port = 80 }");
/// defer document.deinit();
/// try document.set("port", 8080);
/// std.debug.assert(std.mem.eql(u8, document.bytes(), ".{ .port = 8080 }"));
/// ```
///
/// Returns the text. The document owns it. The next edit makes it invalid.
pub fn bytes(
    /// The document.
    document: *const Document,
) []const u8 {
    return document.text;
}

/// Saves the text to a file, and replaces the file in one step, as `zon.writeBytes`
/// does.
///
/// ```zig
/// // Save the edited text.
/// var document: stdx.zon.Document = try .init(gpa, ".{ .port = 80 }\n");
/// defer document.deinit();
/// try document.save(io, .cwd(), "saved.zon");
/// ```
///
/// Errors: those of `zon.WriteError`. The old file is then complete.
pub fn save(
    /// The document.
    document: *const Document,
    /// Writes the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file. It can differ from the one of `open`.
    path: []const u8,
) zon.WriteError!void {
    try zon.writeBytes(io, dir, path, document.text);
}

/// Tells if a value exists.
///
/// ```zig
/// // Add a default only when the person did not set a value.
/// var document: stdx.zon.Document = try .init(gpa, ".{}");
/// defer document.deinit();
/// if (!document.has("port")) try document.set("port", 80);
/// std.debug.assert(document.has("port"));
/// ```
///
/// Returns `true` when `path` names a value, and `false` when it does not.
pub fn has(
    /// The document.
    document: *const Document,
    /// The path of the value, such as `server.port`.
    path: []const u8,
) bool {
    return document.find(path) != null;
}

/// Gives the text of a value, as the file has it.
///
/// ```zig
/// const source = ".{ .port = 80, .hosts = .{ \"a\", \"b\" } }";
/// var document: stdx.zon.Document = try .init(gpa, source);
/// defer document.deinit();
/// // The second host, with its quotes.
/// std.debug.assert(std.mem.eql(u8, try document.raw("hosts.1"), "\"b\""));
/// ```
///
/// Returns the text. The document owns it. The next edit makes it invalid.
///
/// Errors:
/// - `error.PathNotFound`: `path` names no value.
pub fn raw(
    /// The document.
    document: *const Document,
    /// The path of the value, such as `server.port`.
    path: []const u8,
) Error![]const u8 {
    const node = document.find(path) orelse return error.PathNotFound;
    const span = document.spanOf(node);

    return document.text[span.start..span.end];
}

/// Parses one value of the document. The other values do not have to fit a type.
///
/// ```zig
/// const source = ".{ .port = 80, .hosts = .{ \"a\", \"b\" } }";
/// var document: stdx.zon.Document = try .init(gpa, source);
/// defer document.deinit();
/// // Read the port as a number.
/// const port = try document.get(u16, "port");
/// defer port.deinit();
/// std.debug.assert(port.value == 80);
/// ```
///
/// Returns the value with its memory. The caller calls `deinit` on it.
///
/// Errors:
/// - `error.PathNotFound`: `path` names no value.
/// - `error.ParseZon`: the value does not fit `T`.
/// - `error.OutOfMemory`: an allocation failed.
pub fn get(
    /// The document.
    document: *const Document,
    /// The type of the value.
    comptime T: type,
    /// The path of the value, such as `server.port`.
    path: []const u8,
) (Error || zon.ParseError)!zon.Parsed(T) {
    return zon.parse(T, document.gpa, try document.raw(path), .{});
}

/// Replaces the value at `path`. It adds a last field that is missing.
///
/// ```zig
/// const source = ".{ .port = 80, .hosts = .{ \"a\", \"b\" } }";
/// var document: stdx.zon.Document = try .init(gpa, source);
/// defer document.deinit();
/// // Change the port, and add a setting that the file does not have.
/// try document.set("port", 8080);
/// try document.set("workers", 4);
/// std.debug.assert(document.has("workers"));
/// ```
///
/// The parents of `path` must exist. A new struct or list replaces the comments
/// inside the old one.
///
/// Errors:
/// - `error.PathNotFound`: a parent of `path` does not exist.
/// - `error.NotAContainer`: the parent is not a struct.
/// - `error.OutOfMemory`: an allocation failed.
pub fn set(
    /// The document to edit.
    document: *Document,
    /// The path of the value, such as `server.port`.
    path: []const u8,
    /// The new value. Its type must be one that `std.zon.stringify` accepts.
    value: anytype,
) Error!void {
    const whitespace = document.wantsLines(path);
    const rendered = try render(document.gpa, value, whitespace);
    defer document.gpa.free(rendered);

    try document.setRaw(path, rendered);
}

/// Replaces the value at `path` with ZON text, as `set` does with a value.
///
/// ```zig
/// const source = ".{ .port = 80, .hosts = .{ \"a\", \"b\" } }";
/// var document: stdx.zon.Document = try .init(gpa, source);
/// defer document.deinit();
/// // Keep the hexadecimal form that `set` cannot write.
/// try document.setRaw("port", "0x50");
/// std.debug.assert(std.mem.eql(u8, try document.raw("port"), "0x50"));
/// ```
///
/// Errors:
/// - `error.InvalidZon`: `text` is not one value alone.
/// - `error.PathNotFound`: a parent of `path` does not exist.
/// - `error.NotAContainer`: the parent is not a struct.
/// - `error.OutOfMemory`: an allocation failed.
pub fn setRaw(
    /// The document to edit.
    document: *Document,
    /// The path of the value, such as `server.port`.
    path: []const u8,
    /// The new value as ZON text, with no comment before or after it.
    text: []const u8,
) Error!void {
    const value_text = std.mem.trim(u8, text, " \t\r\n");
    const shape = try document.checkValue(value_text);

    if (document.find(path)) |node| {
        const span = document.spanOf(node);

        return document.replaceValue(span, value_text, shape);
    }

    const cut = std.mem.findScalarLast(u8, path, '.');
    const parent_path = if (cut) |dot| path[0..dot] else "";
    const name = if (cut) |dot| path[dot + 1 ..] else path;
    const parent = document.find(parent_path) orelse return error.PathNotFound;

    try document.insert(parent, name, value_text, shape);
}

/// Adds an item at the end of a list.
///
/// ```zig
/// const source = ".{ .port = 80, .hosts = .{ \"a\", \"b\" } }";
/// var document: stdx.zon.Document = try .init(gpa, source);
/// defer document.deinit();
/// // Add a third host.
/// try document.append("hosts", "c");
/// std.debug.assert(document.has("hosts.2"));
/// ```
///
/// Errors:
/// - `error.PathNotFound`: `path` names no value.
/// - `error.NotAContainer`: the value is not a list.
/// - `error.OutOfMemory`: an allocation failed.
pub fn append(
    /// The document to edit.
    document: *Document,
    /// The path of the list.
    path: []const u8,
    /// The new item. Its type must be one that `std.zon.stringify` accepts.
    value: anytype,
) Error!void {
    const node = document.find(path) orelse return error.PathNotFound;
    const rendered = try render(document.gpa, value, document.isMultiline(node));
    defer document.gpa.free(rendered);

    try document.insert(node, null, rendered, try document.checkValue(rendered));
}

/// Removes a field or an item.
///
/// ```zig
/// const source = ".{ .port = 80, .hosts = .{ \"a\", \"b\" } }";
/// var document: stdx.zon.Document = try .init(gpa, source);
/// defer document.deinit();
/// // Remove the first host. The second one moves to index 0.
/// try document.remove("hosts.0");
/// std.debug.assert(!document.has("hosts.1"));
/// ```
///
/// A comment at the end of the removed line goes too. Comments on the lines above
/// stay.
///
/// Errors:
/// - `error.PathNotFound`: `path` is empty, or it names no value.
/// - `error.OutOfMemory`: an allocation failed.
pub fn remove(
    /// The document to edit.
    document: *Document,
    /// The path of a field or of an item. It must not be empty.
    path: []const u8,
) Error!void {
    if (path.len == 0) return error.PathNotFound;

    const cut = std.mem.findScalarLast(u8, path, '.');
    const parent = document.find(if (cut) |dot| path[0..dot] else "") orelse
        return error.PathNotFound;
    const node = document.find(path) orelse return error.PathNotFound;

    var buffer: [2]Node = undefined;
    const container = document.containerOf(&buffer, parent) orelse return error.NotAContainer;
    const index = std.mem.findScalar(Node, container.items, node) orelse return error.PathNotFound;

    try document.splice(document.removalSpan(parent, container, index), "", "");
}

/// A part of the text, as byte positions. `end` is not in the part.
const Span = struct {
    /// The first byte.
    start: usize,
    /// The position after the last byte.
    end: usize,
};

/// Tells if a comma can follow a value on the same line. A value that ends in a
/// `\\` string line runs to the end of its line.
const Shape = enum {
    /// A comma can follow the value on the same line.
    closed,
    /// The value ends in a string line, so a comma must go on the next line.
    open_line,
};

/// Tells if a comma can follow a value on the same line.
fn shapeOf(
    /// The tree that holds the node.
    tree: *const Ast,
    /// The value.
    node: Node,
) Shape {
    const last = tree.tokenTag(tree.lastToken(node));

    return if (last == .multiline_string_literal_line) .open_line else .closed;
}

/// Replaces one value. It adds a new line when the new value needs one.
fn replaceValue(
    /// The document to edit.
    document: *Document,
    /// The old value.
    span: Span,
    /// The new value as ZON text.
    value: []const u8,
    /// Tells if a comma can follow the value.
    shape: Shape,
) Error!void {
    const rest = document.text[span.end..];
    const ends_line = std.mem.startsWith(u8, rest, "\n") or std.mem.startsWith(u8, rest, "\r\n");
    const needs_newline = shape == .open_line and !ends_line;
    const full = try std.mem.concat(document.gpa, u8, &.{ value, if (needs_newline) "\n" else "" });
    defer document.gpa.free(full);

    try document.splice(span, full, document.indentAt(span.start));
}

/// A struct or a list of the tree.
const Container = struct {
    /// What the container holds. An empty `.{}` can become a struct or a list.
    kind: enum {
        /// Named fields.
        fields,
        /// Items without names.
        list,
        /// Nothing yet.
        empty,
    },
    /// The values, in the order of the text.
    items: []const Node,
};

/// Returns the items of a struct or a list, or `null` for other values.
fn containerOf(
    /// The document.
    document: *const Document,
    /// Holds the items of a small container. The result can point into it.
    buffer: *[2]Node,
    /// The value to read.
    node: Node,
) ?Container {
    if (document.tree.fullStructInit(buffer, node)) |full| {
        const fields = full.ast.fields;

        return .{ .kind = if (fields.len == 0) .empty else .fields, .items = fields };
    }
    if (document.tree.fullArrayInit(buffer, node)) |full| {
        return .{ .kind = .list, .items = full.ast.elements };
    }

    return null;
}

/// Returns the node of a path, or `null` when the path names no value.
fn find(
    /// The document.
    document: *const Document,
    /// The path of the value, such as `server.port`.
    path: []const u8,
) ?Node {
    var node = document.tree.rootDecls()[0];
    if (path.len == 0) return node;

    var segments = std.mem.splitScalar(u8, path, '.');
    while (segments.next()) |segment| {
        node = document.child(node, segment) orelse return null;
    }

    return node;
}

/// Returns one field or item, or `null` when there is none.
fn child(
    /// The document.
    document: *const Document,
    /// A struct or a list.
    node: Node,
    /// A field name or a list index.
    segment: []const u8,
) ?Node {
    var buffer: [2]Node = undefined;
    const container = document.containerOf(&buffer, node) orelse return null;

    if (container.kind == .list) {
        const index = fmt.parseDecimal(usize, segment) catch return null;

        return if (index < container.items.len) container.items[index] else null;
    }
    for (container.items) |item| {
        if (document.isNamed(item, segment)) return item;
    }

    return null;
}

/// Returns `true` when the field of a value has this name. The name of a field is two
/// tokens before its value. A quoted name can have a maximum of 256 bytes.
fn isNamed(
    /// The document.
    document: *const Document,
    /// The value of a field.
    value: Node,
    /// The name to compare, without quotes.
    name: []const u8,
) bool {
    const token = document.tree.tokenSlice(document.tree.firstToken(value) - 2);
    if (token[0] != '@') return std.mem.eql(u8, token, name);

    var buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const result = std.zig.string_literal.parseWrite(&out, token[1..]) catch return false;

    return result == .success and std.mem.eql(u8, out.buffered(), name);
}

/// Returns the part of the text that a value takes, without a final newline.
fn spanOf(
    /// The document.
    document: *const Document,
    /// The value.
    node: Node,
) Span {
    const tree = &document.tree;
    const last = tree.lastToken(node);
    const last_text = std.mem.trimEnd(u8, tree.tokenSlice(last), "\r\n");

    return .{
        .start = tree.tokenStart(tree.firstToken(node)),
        .end = tree.tokenStart(last) + last_text.len,
    };
}

/// Returns `true` when a new item of the value needs its own line.
fn isMultiline(
    /// The document.
    document: *const Document,
    /// The value.
    node: Node,
) bool {
    const span = document.spanOf(node);
    const source = document.text[span.start..span.end];

    // An empty `.{}` opens into lines when it gets its first item.
    return std.mem.findScalar(u8, source, '\n') != null or std.mem.eql(u8, source, ".{}");
}

/// Returns `true` when a new value at `path` needs more than one line.
fn wantsLines(
    /// The document.
    document: *const Document,
    /// The path of the value, such as `server.port`.
    path: []const u8,
) bool {
    const cut = std.mem.findScalarLast(u8, path, '.');
    const parent = document.find(if (cut) |dot| path[0..dot] else "") orelse return true;

    return path.len == 0 or document.isMultiline(parent);
}

/// Returns the position of the first byte of the line.
fn lineStart(
    /// The document.
    document: *const Document,
    /// A byte position in the text.
    offset: usize,
) usize {
    const newline = std.mem.findScalarLast(u8, document.text[0..offset], '\n');

    return if (newline) |at| at + 1 else 0;
}

/// Returns the white space at the start of the line, up to `offset`.
fn indentAt(
    /// The document.
    document: *const Document,
    /// A byte position in the text.
    offset: usize,
) []const u8 {
    const start = document.lineStart(offset);
    var end = start;
    while (end < offset and (document.text[end] == ' ' or document.text[end] == '\t')) end += 1;

    return document.text[start..end];
}

/// Returns `true` when the text has only white space.
fn isBlank(
    /// The text to check.
    source: []const u8,
) bool {
    return std.mem.trim(u8, source, " \t\r\n").len == 0;
}

/// Adds a field or an item, on the same line or on a new line.
fn insert(
    /// The document to edit.
    document: *Document,
    /// The struct or the list.
    parent: Node,
    /// The name of a new field, or `null` for a list item.
    name: ?[]const u8,
    /// The new value as ZON text.
    value: []const u8,
    /// Tells if a comma can follow the value.
    shape: Shape,
) Error!void {
    var buffer: [2]Node = undefined;
    const container = document.containerOf(&buffer, parent) orelse return error.NotAContainer;
    const wanted: @TypeOf(container.kind) = if (name == null) .list else .fields;
    if (container.kind != .empty and container.kind != wanted) return error.NotAContainer;

    const entry = if (name) |field|
        try std.fmt.allocPrint(document.gpa, ".{f} = {s}", .{ std.zig.fmtId(field), value })
    else
        try document.gpa.dupe(u8, value);
    defer document.gpa.free(entry);

    const has_items = container.items.len > 0;
    const fits_line = has_items and !document.isMultiline(parent) and shape == .closed;
    if (fits_line) return document.insertInline(container, entry);

    try document.insertLine(parent, container, entry, shape);
}

/// Adds an entry after the last one, on the same line.
fn insertInline(
    /// The document to edit.
    document: *Document,
    /// The items of the parent.
    container: Container,
    /// The new field or item as text.
    entry: []const u8,
) Error!void {
    const last = container.items[container.items.len - 1];
    const after = document.tree.lastToken(last) + 1;
    const has_comma = document.tree.tokenTag(after) == .comma;
    const at = if (has_comma) document.tree.tokenStart(after) + 1 else document.spanOf(last).end;
    const piece = if (has_comma)
        try std.fmt.allocPrint(document.gpa, " {s},", .{entry})
    else
        try std.fmt.allocPrint(document.gpa, ", {s}", .{entry});
    defer document.gpa.free(piece);

    try document.splice(.{ .start = at, .end = at }, piece, "");
}

/// Adds a line before the closing brace, so that comments stay where they are.
fn insertLine(
    /// The document to edit.
    document: *Document,
    /// The struct or the list.
    parent: Node,
    /// The items of the parent.
    container: Container,
    /// The new field or item as text.
    entry: []const u8,
    /// Tells if a comma can follow the value.
    shape: Shape,
) Error!void {
    const close = document.tree.tokenStart(document.tree.lastToken(parent));
    const outer = document.indentAt(document.spanOf(parent).start);
    const inner = if (container.items.len > 0)
        try document.gpa.dupe(u8, document.indentAt(document.spanOf(container.items[0]).start))
    else
        try std.mem.concat(document.gpa, u8, &.{ outer, indent_step });
    defer document.gpa.free(inner);

    const line_start = document.lineStart(close);
    const owns_line = isBlank(document.text[line_start..close]) and line_start > 0;
    const open_end = document.spanOf(parent).start + 2;
    // An empty container with only white space is filled from the brace.
    const is_bare = container.items.len == 0 and isBlank(document.text[open_end..close]);
    const at = if (owns_line) line_start else close;
    const span: Span = if (is_bare)
        .{ .start = open_end, .end = close }
    else
        .{ .start = at, .end = at };
    const starts_line = owns_line and !is_bare;
    const lead = if (starts_line) "" else "\n";

    var piece: Io.Writer.Allocating = .init(document.gpa);
    defer piece.deinit();
    writeLines(&piece.writer, lead, inner, entry, shape) catch return error.OutOfMemory;
    if (!starts_line) piece.writer.writeAll(outer) catch return error.OutOfMemory;

    try document.spliceWithComma(span, piece.written(), container);
}

/// Writes an entry with its indent and its comma.
fn writeLines(
    /// Receives the text.
    out: *Io.Writer,
    /// The text before the first line.
    lead: []const u8,
    /// The white space before each line.
    indent: []const u8,
    /// The new field or item as text.
    entry: []const u8,
    /// Tells if a comma can follow the value.
    shape: Shape,
) Io.Writer.Error!void {
    try out.print("{s}{s}", .{ lead, indent });
    for (entry) |byte| {
        try out.writeByte(byte);
        if (byte == '\n') try out.writeAll(indent);
    }
    if (shape == .open_line) try out.print("\n{s}", .{indent});
    try out.writeAll(",\n");
}

/// Puts new lines into the text. It gives the item before them a comma, right
/// after its value.
fn spliceWithComma(
    /// The document to edit.
    document: *Document,
    /// The part to replace.
    span: Span,
    /// The new lines.
    piece: []const u8,
    /// The items of the parent.
    container: Container,
) Error!void {
    if (container.items.len == 0) return document.splice(span, piece, "");

    const last = container.items[container.items.len - 1];
    if (document.tree.tokenTag(document.tree.lastToken(last) + 1) == .comma) {
        return document.splice(span, piece, "");
    }

    const end = document.spanOf(last).end;
    const comma = if (shapeOf(&document.tree, last) == .open_line) "\n," else ",";
    const joined = try std.mem.concat(document.gpa, u8, &.{
        comma, document.text[end..span.start], piece,
    });
    defer document.gpa.free(joined);

    try document.splice(.{ .start = end, .end = span.end }, joined, "");
}

/// Returns the part of the text to remove for one field or item.
fn removalSpan(
    /// The document.
    document: *const Document,
    /// The struct or the list.
    parent: Node,
    /// The items of the parent.
    container: Container,
    /// The position of the item to remove.
    index: usize,
) Span {
    const tree = &document.tree;
    const item = container.items[index];
    // A field starts at the `.` of `.name = value`.
    const first = tree.firstToken(item) - @as(u32, if (container.kind == .fields) 3 else 0);
    const after = tree.lastToken(item) + 1;
    const has_comma = tree.tokenTag(after) == .comma;
    const start = tree.tokenStart(first);
    var end = if (has_comma) tree.tokenStart(after) + 1 else document.spanOf(item).end;

    const line_start = document.lineStart(start);
    const line_end = std.mem.findScalarPos(u8, document.text, end, '\n') orelse document.text.len;
    const rest = std.mem.trim(u8, document.text[end..line_end], " \t\r");
    const ends_line = rest.len == 0 or std.mem.startsWith(u8, rest, "//");

    if (isBlank(document.text[line_start..start]) and ends_line) {
        return .{ .start = line_start, .end = @min(line_end + 1, document.text.len) };
    }
    // The only item of a one line container leaves `.{}`.
    if (container.items.len == 1 and !document.isMultiline(parent)) {
        const span = document.spanOf(parent);

        return .{ .start = span.start + 2, .end = span.end - 1 };
    }
    if (!has_comma and index > 0) {
        return .{ .start = document.spanOf(container.items[index - 1]).end, .end = end };
    }
    while (end < document.text.len and document.text[end] == ' ') end += 1;

    return .{ .start = start, .end = end };
}

/// Replaces a part of the text and parses the result. On an error, the document does
/// not change.
fn splice(
    /// The document to edit.
    document: *Document,
    /// The part to replace.
    span: Span,
    /// The new text.
    replacement: []const u8,
    /// The white space after each new line of the new text.
    indent: []const u8,
) Error!void {
    var out: Io.Writer.Allocating = .init(document.gpa);
    defer out.deinit();
    writeSpliced(&out.writer, document.text, span, replacement, indent) catch
        return error.OutOfMemory;

    const text = try document.gpa.dupeSentinel(u8, out.written(), 0);
    errdefer document.gpa.free(text);
    const tree = try parseTree(document.gpa, text);

    document.deinit();
    document.text = text;
    document.tree = tree;
}

/// Writes the text with one part replaced.
fn writeSpliced(
    /// Receives the text.
    out: *Io.Writer,
    /// The old text.
    text: []const u8,
    /// The part to replace.
    span: Span,
    /// The new text.
    replacement: []const u8,
    /// The white space after each new line of the new text.
    indent: []const u8,
) Io.Writer.Error!void {
    try out.writeAll(text[0..span.start]);
    for (replacement) |byte| {
        try out.writeByte(byte);
        if (byte == '\n') try out.writeAll(indent);
    }
    try out.writeAll(text[span.end..]);
}

/// Parses text and checks it. Returns the tree, which the caller frees. Gives
/// `error.InvalidZon` for text that is not valid ZON.
fn parseTree(
    /// Allocates the tree.
    gpa: Allocator,
    /// The ZON text.
    text: [:0]const u8,
) Error!Ast {
    var tree = try Ast.parse(gpa, text, .{ .mode = .zon });
    errdefer tree.deinit(gpa);
    // `ZonGen` finds what the parser lets through, such as a field twice.
    var zoir = try std.zig.ZonGen.generate(gpa, tree, .{ .parse_str_lits = false });
    defer zoir.deinit(gpa);
    if (zoir.hasCompileErrors()) return error.InvalidZon;

    return tree;
}

/// Returns the shape of a new value. Gives `error.InvalidZon` for text that is not
/// one value alone, such as `1, .b = 2`, or that has a comment around it.
fn checkValue(
    /// The document.
    document: *const Document,
    /// The text of a new value.
    value: []const u8,
) Error!Shape {
    const text = try document.gpa.dupeSentinel(u8, value, 0);
    defer document.gpa.free(text);
    var tree = try parseTree(document.gpa, text);
    defer tree.deinit(document.gpa);

    const node = tree.rootDecls()[0];
    const last = tree.lastToken(node);
    const end = tree.tokenStart(last) + std.mem.trimEnd(u8, tree.tokenSlice(last), "\r\n").len;
    if (tree.tokenStart(tree.firstToken(node)) != 0 or end != text.len) return error.InvalidZon;

    return shapeOf(&tree, node);
}

/// Returns a value as ZON text. The caller frees it.
fn render(
    /// Allocates the text.
    gpa: Allocator,
    /// The value to print.
    value: anytype,
    /// True to print over more than one line.
    whitespace: bool,
) Allocator.Error![]u8 {
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    std.zon.stringify.serialize(value, .{ .whitespace = whitespace }, &out.writer) catch
        return error.OutOfMemory;

    return out.toOwnedSlice();
}
