//! The text of a .zon file, edited in place: comments, order and layout stay.
//!
//! A path names a value: `rules.long_functions.level`, or `include.1` for the
//! second item of a list. The empty path is the whole file.
//!
//! Each edit copies and parses the whole text. An edit that fails changes nothing.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;
const Node = Ast.Node.Index;

const zon = @import("zon.zig");
const fmt = @import("../fmt/fmt.zig");

const Document = @This();

gpa: Allocator,
text: [:0]u8,
tree: Ast,

pub const Error = error{
    InvalidZon,
    PathNotFound,
    NotAContainer,
} || Allocator.Error;

pub const OpenError = Error || Io.Dir.ReadFileAllocError;

const indent_step = "    ";

pub fn init(gpa: Allocator, source: []const u8) Error!Document {
    const text = try gpa.dupeSentinel(u8, source, 0);
    errdefer gpa.free(text);

    return .{ .gpa = gpa, .text = text, .tree = try parseTree(gpa, text) };
}

pub fn open(gpa: Allocator, io: Io, dir: Io.Dir, path: []const u8) OpenError!Document {
    const contents = try dir.readFileAlloc(io, path, gpa, .limited(16 * 1024 * 1024));
    defer gpa.free(contents);

    return init(gpa, contents);
}

pub fn deinit(document: *Document) void {
    document.tree.deinit(document.gpa);
    document.gpa.free(document.text);
}

/// The whole text. An edit makes it invalid.
pub fn bytes(document: *const Document) []const u8 {
    return document.text;
}

/// Replaces the file in one step.
pub fn save(document: *const Document, io: Io, dir: Io.Dir, path: []const u8) zon.WriteError!void {
    try zon.writeBytes(io, dir, path, document.text);
}

pub fn has(document: *const Document, path: []const u8) bool {
    return document.find(path) != null;
}

/// The text of a value, as written. An edit makes it invalid.
pub fn raw(document: *const Document, path: []const u8) Error![]const u8 {
    const node = document.find(path) orelse return error.PathNotFound;
    const span = document.spanOf(node);

    return document.text[span.start..span.end];
}

/// Parses one value of the file.
pub fn get(
    document: *const Document,
    comptime T: type,
    path: []const u8,
) (Error || zon.ParseError)!zon.Parsed(T) {
    return zon.parse(T, document.gpa, try document.raw(path), .{});
}

/// Replaces the value at `path`. A missing last field is added; its parents must
/// exist.
pub fn set(document: *Document, path: []const u8, value: anytype) Error!void {
    const whitespace = document.wantsLines(path);
    const rendered = try render(document.gpa, value, whitespace);
    defer document.gpa.free(rendered);

    try document.setRaw(path, rendered);
}

/// As `set`, with the value as ZON text.
/// The text must be the value alone, with no comment before or after it.
pub fn setRaw(document: *Document, path: []const u8, text: []const u8) Error!void {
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
pub fn append(document: *Document, path: []const u8, value: anytype) Error!void {
    const node = document.find(path) orelse return error.PathNotFound;
    const rendered = try render(document.gpa, value, document.isMultiline(node));
    defer document.gpa.free(rendered);

    try document.insert(node, null, rendered, try document.checkValue(rendered));
}

/// Removes a field or an item. A comment at the end of its line goes with it;
/// comments on the lines above stay.
pub fn remove(document: *Document, path: []const u8) Error!void {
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

const Span = struct { start: usize, end: usize };

/// A value that ends in a `\\` string line runs to the end of its line, so a
/// comma after it has to go on the next one.
const Shape = enum { closed, open_line };

fn shapeOf(tree: *const Ast, node: Node) Shape {
    const last = tree.tokenTag(tree.lastToken(node));

    return if (last == .multiline_string_literal_line) .open_line else .closed;
}

fn replaceValue(document: *Document, span: Span, value: []const u8, shape: Shape) Error!void {
    const rest = document.text[span.end..];
    const ends_line = std.mem.startsWith(u8, rest, "\n") or std.mem.startsWith(u8, rest, "\r\n");
    const needs_newline = shape == .open_line and !ends_line;
    const full = try std.mem.concat(document.gpa, u8, &.{ value, if (needs_newline) "\n" else "" });
    defer document.gpa.free(full);

    try document.splice(span, full, document.indentAt(span.start));
}

const Container = struct {
    kind: enum { fields, list, empty },
    items: []const Node,
};

/// `buffer` holds the items of a small container.
fn containerOf(document: *const Document, buffer: *[2]Node, node: Node) ?Container {
    if (document.tree.fullStructInit(buffer, node)) |full| {
        const fields = full.ast.fields;

        return .{ .kind = if (fields.len == 0) .empty else .fields, .items = fields };
    }
    if (document.tree.fullArrayInit(buffer, node)) |full| {
        return .{ .kind = .list, .items = full.ast.elements };
    }

    return null;
}

fn find(document: *const Document, path: []const u8) ?Node {
    var node = document.tree.rootDecls()[0];
    if (path.len == 0) return node;

    var segments = std.mem.splitScalar(u8, path, '.');
    while (segments.next()) |segment| {
        node = document.child(node, segment) orelse return null;
    }

    return node;
}

fn child(document: *const Document, node: Node, segment: []const u8) ?Node {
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

/// The name of a field is two tokens before its value: `.name = value`.
fn isNamed(document: *const Document, value: Node, name: []const u8) bool {
    const token = document.tree.tokenSlice(document.tree.firstToken(value) - 2);
    if (token[0] != '@') return std.mem.eql(u8, token, name);

    var buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const result = std.zig.string_literal.parseWrite(&out, token[1..]) catch return false;

    return result == .success and std.mem.eql(u8, out.buffered(), name);
}

fn spanOf(document: *const Document, node: Node) Span {
    const tree = &document.tree;
    const last = tree.lastToken(node);
    const last_text = std.mem.trimEnd(u8, tree.tokenSlice(last), "\r\n");

    return .{
        .start = tree.tokenStart(tree.firstToken(node)),
        .end = tree.tokenStart(last) + last_text.len,
    };
}

fn isMultiline(document: *const Document, node: Node) bool {
    const span = document.spanOf(node);
    const source = document.text[span.start..span.end];

    // An empty `.{}` opens into lines when it gets its first item.
    return std.mem.findScalar(u8, source, '\n') != null or std.mem.eql(u8, source, ".{}");
}

/// Whether a new value at `path` is printed over several lines.
fn wantsLines(document: *const Document, path: []const u8) bool {
    const cut = std.mem.findScalarLast(u8, path, '.');
    const parent = document.find(if (cut) |dot| path[0..dot] else "") orelse return true;

    return path.len == 0 or document.isMultiline(parent);
}

fn lineStart(document: *const Document, offset: usize) usize {
    const newline = std.mem.findScalarLast(u8, document.text[0..offset], '\n');

    return if (newline) |at| at + 1 else 0;
}

/// The white space at the start of the line of `offset`.
fn indentAt(document: *const Document, offset: usize) []const u8 {
    const start = document.lineStart(offset);
    var end = start;
    while (end < offset and (document.text[end] == ' ' or document.text[end] == '\t')) end += 1;

    return document.text[start..end];
}

fn isBlank(source: []const u8) bool {
    return std.mem.trim(u8, source, " \t\r\n").len == 0;
}

fn insert(
    document: *Document,
    parent: Node,
    name: ?[]const u8,
    value: []const u8,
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

fn insertInline(document: *Document, container: Container, entry: []const u8) Error!void {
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
    document: *Document,
    parent: Node,
    container: Container,
    entry: []const u8,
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

fn writeLines(
    out: *Io.Writer,
    lead: []const u8,
    indent: []const u8,
    entry: []const u8,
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

/// The item before a new line needs a comma, which goes right after its value.
fn spliceWithComma(
    document: *Document,
    span: Span,
    piece: []const u8,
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

fn removalSpan(document: *const Document, parent: Node, container: Container, index: usize) Span {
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

/// Puts `replacement` in place of `span`, with `indent` after each of its new lines.
fn splice(document: *Document, span: Span, replacement: []const u8, indent: []const u8) Error!void {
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

fn writeSpliced(
    out: *Io.Writer,
    text: []const u8,
    span: Span,
    replacement: []const u8,
    indent: []const u8,
) Io.Writer.Error!void {
    try out.writeAll(text[0..span.start]);
    for (replacement) |byte| {
        try out.writeByte(byte);
        if (byte == '\n') try out.writeAll(indent);
    }
    try out.writeAll(text[span.end..]);
}

fn parseTree(gpa: Allocator, text: [:0]const u8) Error!Ast {
    var tree = try Ast.parse(gpa, text, .{ .mode = .zon });
    errdefer tree.deinit(gpa);
    // `ZonGen` finds what the parser lets through, such as a field twice.
    var zoir = try std.zig.ZonGen.generate(gpa, tree, .{ .parse_str_lits = false });
    defer zoir.deinit(gpa);
    if (zoir.hasCompileErrors()) return error.InvalidZon;

    return tree;
}

/// Refuses text that is not one value, such as `1, .b = 2`, or that has a comment
/// around it.
fn checkValue(document: *const Document, value: []const u8) Error!Shape {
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

fn render(gpa: Allocator, value: anytype, whitespace: bool) Allocator.Error![]u8 {
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    std.zon.stringify.serialize(value, .{ .whitespace = whitespace }, &out.writer) catch
        return error.OutOfMemory;

    return out.toOwnedSlice();
}
