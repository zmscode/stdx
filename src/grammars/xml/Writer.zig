//! Writes XML as it goes. It does not allocate, and it checks each input before it
//! writes, so `Reader` accepts what it writes.

const std = @import("std");
const Io = std.Io;
const syntax = @import("../../syntax/syntax.zig");
const chars = @import("chars.zig");

const Writer = @This();

// docs:context var out: *std.Io.Writer = undefined;
// docs:context var writer: stdx.grammars.xml.Writer = undefined;
// docs:context var open: [32]stdx.grammars.xml.Writer.Open = undefined;
// docs:context var names: [32][]const u8 = undefined;

/// One open element.
///
/// ```zig
/// // One entry for each element that is open at the same time.
/// var stack: [32]stdx.grammars.xml.Writer.Open = undefined;
/// var seen: [32][]const u8 = undefined;
/// var xml: stdx.grammars.xml.Writer = .init(out, .{ .open = &stack, .attributes = &seen }, .{});
/// try xml.start("svg");
/// ```
pub const Open = struct {
    /// The name.
    name: []const u8,
    /// `true` after it got text, so that no indent goes into it.
    has_text: bool = false,
    /// `true` after it got an element or a comment.
    has_child: bool = false,
};

/// The memory of a writer.
///
/// ```zig
/// var open: [32]stdx.grammars.xml.Writer.Open = undefined;
/// var names: [32][]const u8 = undefined;
/// const buffers: stdx.grammars.xml.Writer.Buffers = .{ .open = &open, .attributes = &names };
/// ```
pub const Buffers = struct {
    /// Gets each open element. Its length is the largest depth.
    open: []Open,
    /// Gets the names of the attributes of one element. Its length is the largest
    /// number of them.
    attributes: [][]const u8,
};

/// The options of a writer.
///
/// ```zig
/// // Put each element on its own line, with 2 spaces for each level.
/// const options: stdx.grammars.xml.Writer.Options = .{ .indent = 2 };
/// ```
pub const Options = struct {
    /// The spaces of one level of indent. 0 adds no line ends and no spaces.
    indent: u8 = 0,
};

/// Why a call was refused. Then nothing is written.
pub const Error = Io.Writer.Error || error{
    /// A name is empty, or has a byte that a name cannot.
    InvalidName,
    /// A text is not UTF-8, or has a character that XML does not permit.
    InvalidCharacter,
    /// A comment has `--`, or ends with `-`.
    InvalidComment,
    /// A CDATA part has `]]>` or a `\r`.
    InvalidCData,
    /// The element has an attribute with this name.
    DuplicateAttribute,
    /// An attribute comes after the content of its element.
    LateAttribute,
    /// The call does not fit the open elements, such as `end` with none open.
    Unbalanced,
    /// More elements are open than the buffer holds.
    TooDeep,
    /// An element has more attributes than the buffer holds.
    TooManyAttributes,
};

/// Gets the XML.
out: *Io.Writer,
/// The memory of the writer.
buffers: Buffers,
/// The options of `init`.
options: Options,
/// The number of open elements.
depth: usize = 0,
/// The number of attributes of the open start tag.
attribute_count: usize = 0,
/// `true` while a start tag has no `>` yet.
is_in_tag: bool = false,
/// `true` between `attributeBegin` and `attributeEnd`.
is_in_value: bool = false,
/// `true` after the start of the root.
has_root: bool = false,
/// `true` after the first byte of the document.
has_output: bool = false,

/// Makes a writer.
///
/// ```zig
/// var writer: stdx.grammars.xml.Writer = .init(out, .{ .open = &open, .attributes = &names }, .{});
/// ```
///
/// Returns the writer.
pub fn init(
    /// Gets the XML. The writer does not flush it.
    out: *Io.Writer,
    /// The memory. The caller keeps it. Each name that you give must stay until
    /// its element ends.
    buffers: Buffers,
    /// The indent.
    options: Options,
) Writer {
    return .{ .out = out, .buffers = buffers, .options = options };
}

/// Writes the XML declaration, which comes first.
///
/// ```zig
/// try writer.declaration();
/// ```
///
/// Errors:
/// - `error.Unbalanced`: something is already written.
/// - `error.WriteFailed`.
pub fn declaration(
    /// The writer.
    writer: *Writer,
) Error!void {
    if (writer.has_output) return error.Unbalanced;
    try writer.out.writeAll("<?xml version=\"1.0\" encoding=\"UTF-8\"?>");
    writer.has_output = true;
}

/// Starts an element.
///
/// ```zig
/// try writer.start("svg");
/// ```
///
/// Errors:
/// - `error.InvalidName`, `error.TooDeep`.
/// - `error.Unbalanced`: a second root, or an open value of an attribute.
/// - `error.WriteFailed`.
pub fn start(
    /// The writer.
    writer: *Writer,
    /// The name. It must stay until the element ends.
    name: []const u8,
) Error!void {
    try checkName(name);
    if (writer.is_in_value or (writer.depth == 0 and writer.has_root)) return error.Unbalanced;
    if (writer.depth == writer.buffers.open.len) return error.TooDeep;

    try writer.beginChild();
    try writer.out.writeByte('<');
    try writer.out.writeAll(name);
    writer.buffers.open[writer.depth] = .{ .name = name };
    writer.depth += 1;
    writer.attribute_count = 0;
    writer.is_in_tag = true;
    writer.has_root = true;
}

/// Writes an attribute of the element that `start` began.
///
/// ```zig
/// try writer.attribute("viewBox", "0 0 10 10");
/// ```
///
/// Errors: those of `attributeBegin` and `attributeValue`.
pub fn attribute(
    /// The writer.
    writer: *Writer,
    /// The name. It must stay until the element ends.
    name: []const u8,
    /// The value, as plain text.
    value: []const u8,
) Error!void {
    try checkText(value);
    try writer.attributeBegin(name);
    try writer.attributeValue(value);
    try writer.attributeEnd();
}

/// Starts an attribute, whose value comes in parts.
///
/// ```zig
/// try writer.attributeBegin("d");
/// try writer.attributeValue("M0 0");
/// try writer.attributeValue("L1 1");
/// try writer.attributeEnd();
/// ```
///
/// Errors:
/// - `error.InvalidName`, `error.DuplicateAttribute`, `error.TooManyAttributes`.
/// - `error.LateAttribute`: the element has content, or no element is open.
/// - `error.Unbalanced`: a value is already open.
/// - `error.WriteFailed`.
pub fn attributeBegin(
    /// The writer.
    writer: *Writer,
    /// The name. It must stay until the element ends.
    name: []const u8,
) Error!void {
    try checkName(name);
    if (writer.is_in_value) return error.Unbalanced;
    if (!writer.is_in_tag) return error.LateAttribute;
    const names = writer.buffers.attributes;
    for (names[0..writer.attribute_count]) |earlier| {
        if (std.mem.eql(u8, earlier, name)) return error.DuplicateAttribute;
    }
    if (writer.attribute_count == names.len) return error.TooManyAttributes;

    try writer.out.writeByte(' ');
    try writer.out.writeAll(name);
    try writer.out.writeAll("=\"");
    names[writer.attribute_count] = name;
    writer.attribute_count += 1;
    writer.is_in_value = true;
}

/// Writes a part of the value that `attributeBegin` began.
///
/// ```zig
/// try writer.attributeValue("M0 0");
/// ```
///
/// Errors:
/// - `error.InvalidCharacter`: the part is not whole UTF-8 that XML permits.
/// - `error.Unbalanced`: no value is open.
/// - `error.WriteFailed`.
pub fn attributeValue(
    /// The writer.
    writer: *Writer,
    /// Plain text, which ends at the end of a character.
    part: []const u8,
) Error!void {
    if (!writer.is_in_value) return error.Unbalanced;
    try checkText(part);
    try syntax.writeEscaped(writer.out, part, &.{
        .{ .byte = '&', .text = "&amp;" },
        .{ .byte = '<', .text = "&lt;" },
        .{ .byte = '"', .text = "&quot;" },
        // A reader turns each of these into a space when it stands as it is.
        .{ .byte = '\t', .text = "&#9;" },
        .{ .byte = '\n', .text = "&#10;" },
        .{ .byte = '\r', .text = "&#13;" },
    });
}

/// Ends the value that `attributeBegin` began.
///
/// ```zig
/// try writer.attributeEnd();
/// ```
///
/// Errors:
/// - `error.Unbalanced`: no value is open.
/// - `error.WriteFailed`.
pub fn attributeEnd(
    /// The writer.
    writer: *Writer,
) Error!void {
    if (!writer.is_in_value) return error.Unbalanced;
    try writer.out.writeByte('"');
    writer.is_in_value = false;
}

/// Writes text into the open element. Empty text writes nothing.
///
/// ```zig
/// try writer.text("a < b");
/// ```
///
/// Errors:
/// - `error.InvalidCharacter`.
/// - `error.Unbalanced`: no element is open.
/// - `error.WriteFailed`.
pub fn text(
    /// The writer.
    writer: *Writer,
    /// Plain text.
    value: []const u8,
) Error!void {
    try checkText(value);
    if (writer.depth == 0 or writer.is_in_value) return error.Unbalanced;
    if (value.len == 0) return;

    try writer.closeTag();
    writer.buffers.open[writer.depth - 1].has_text = true;
    try syntax.writeEscaped(writer.out, value, &.{
        .{ .byte = '&', .text = "&amp;" },
        .{ .byte = '<', .text = "&lt;" },
        .{ .byte = '>', .text = "&gt;" },
        // A reader turns this into a line end when it stands as it is.
        .{ .byte = '\r', .text = "&#13;" },
    });
}

/// Writes text as a `<![CDATA[` part, with no references.
///
/// ```zig
/// try writer.cdata("a < b && c");
/// ```
///
/// Errors:
/// - `error.InvalidCharacter`, `error.InvalidCData`.
/// - `error.Unbalanced`: no element is open.
/// - `error.WriteFailed`.
pub fn cdata(
    /// The writer.
    writer: *Writer,
    /// Plain text.
    value: []const u8,
) Error!void {
    try checkText(value);
    if (std.mem.find(u8, value, "]]>") != null or std.mem.findScalar(u8, value, '\r') != null) {
        return error.InvalidCData;
    }
    if (writer.depth == 0 or writer.is_in_value) return error.Unbalanced;

    try writer.closeTag();
    writer.buffers.open[writer.depth - 1].has_text = true;
    try writer.out.writeAll("<![CDATA[");
    try writer.out.writeAll(value);
    try writer.out.writeAll("]]>");
}

/// Writes a comment, in an element or outside the root.
///
/// ```zig
/// try writer.comment(" made by a program ");
/// ```
///
/// Errors:
/// - `error.InvalidCharacter`, `error.InvalidComment`.
/// - `error.Unbalanced`: a value of an attribute is open.
/// - `error.WriteFailed`.
pub fn comment(
    /// The writer.
    writer: *Writer,
    /// The text of the comment.
    value: []const u8,
) Error!void {
    try checkText(value);
    if (std.mem.find(u8, value, "--") != null or std.mem.endsWith(u8, value, "-")) {
        return error.InvalidComment;
    }
    if (writer.is_in_value) return error.Unbalanced;

    try writer.beginChild();
    try writer.out.writeAll("<!--");
    try writer.out.writeAll(value);
    try writer.out.writeAll("-->");
}

/// Ends the open element.
///
/// ```zig
/// try writer.end();
/// ```
///
/// Errors:
/// - `error.Unbalanced`: no element is open, or a value is.
/// - `error.WriteFailed`.
pub fn end(
    /// The writer.
    writer: *Writer,
) Error!void {
    if (writer.depth == 0 or writer.is_in_value) return error.Unbalanced;
    const element = writer.buffers.open[writer.depth - 1];
    if (writer.is_in_tag) {
        try writer.out.writeAll("/>");
        writer.is_in_tag = false;
    } else {
        if (element.has_child and !element.has_text) try writer.newLine(writer.depth - 1);
        try writer.out.writeAll("</");
        try writer.out.writeAll(element.name);
        try writer.out.writeByte('>');
    }
    writer.depth -= 1;
}

/// Checks that the document is whole. With an indent, it writes the last line end.
///
/// ```zig
/// try writer.finish();
/// try out.flush();
/// ```
///
/// Errors:
/// - `error.Unbalanced`: an element is open, or there is no root.
/// - `error.WriteFailed`.
pub fn finish(
    /// The writer.
    writer: *Writer,
) Error!void {
    if (writer.depth > 0 or !writer.has_root) return error.Unbalanced;
    if (writer.options.indent > 0) try writer.out.writeByte('\n');
}

/// Writes the `>` of an open start tag.
fn closeTag(
    /// The writer.
    writer: *Writer,
) Io.Writer.Error!void {
    if (!writer.is_in_tag) return;
    try writer.out.writeByte('>');
    writer.is_in_tag = false;
}

/// Makes room for an element or a comment, with its indent.
fn beginChild(
    /// The writer.
    writer: *Writer,
) Io.Writer.Error!void {
    try writer.closeTag();
    if (writer.depth > 0) {
        const parent = &writer.buffers.open[writer.depth - 1];
        parent.has_child = true;
        // A space in an element with text would change the text.
        if (!parent.has_text) try writer.newLine(writer.depth);
    } else if (writer.has_output) {
        try writer.newLine(0);
    }
    writer.has_output = true;
}

/// Writes a line end and the indent of a depth, when the writer indents.
fn newLine(
    /// The writer.
    writer: *Writer,
    /// The number of levels.
    depth: usize,
) Io.Writer.Error!void {
    if (writer.options.indent == 0) return;
    try writer.out.writeByte('\n');
    try writer.out.splatByteAll(' ', depth * writer.options.indent);
}

/// Refuses a name that a reader cannot read.
fn checkName(
    /// The name.
    name: []const u8,
) error{
    /// The name is not one of XML.
    InvalidName,
}!void {
    if (name.len == 0 or chars.nameLength(name) != name.len) return error.InvalidName;
    if (!std.unicode.utf8ValidateSlice(name) or chars.findBadChar(name) != null) return error.InvalidName;
}

/// Refuses a text that XML cannot hold.
fn checkText(
    /// The text.
    value: []const u8,
) error{
    /// The text is not UTF-8 that XML permits.
    InvalidCharacter,
}!void {
    if (!std.unicode.utf8ValidateSlice(value) or chars.findBadChar(value) != null) {
        return error.InvalidCharacter;
    }
}
