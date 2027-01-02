//! Reads an XML text, one event at a time. It does not allocate, and each text
//! that it gives is a part of the input.

const std = @import("std");
const syntax = @import("../../syntax/syntax.zig");
const chars = @import("chars.zig");
const tag = @import("tag.zig");

const Reader = @This();

// docs:context const text: []const u8 = "<svg/>";
// docs:context var reader: stdx.grammars.xml.Reader = undefined;
// docs:context const show = struct { fn call(_: anytype) !void {} }.call;

/// The largest number of attributes that `Options.attributes_max` can permit.
const attributes_limit = 1024;

/// The lexers have one mode each: the reader picks the lexer.
const Mode = enum { main };

/// What a part between the tags is.
const Part = enum { comment, cdata, doctype, instruction, end_tag, start_tag, text };

/// The start of each part. A longer mark is before a shorter one that starts it.
const Content = syntax.Lexer(Part, Mode, &.{
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "<!--", .close = "--" } }, .kind = .comment },
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "<![CDATA[", .close = "]]>" } }, .kind = .cdata },
    .{ .mode = .main, .match = .{ .literal = "<!DOCTYPE" }, .kind = .doctype },
    .{ .mode = .main, .match = .{ .literal = "<?" }, .kind = .instruction },
    .{ .mode = .main, .match = .{ .literal = "</" }, .kind = .end_tag },
    .{ .mode = .main, .match = .{ .literal = "<" }, .kind = .start_tag },
    .{ .mode = .main, .match = .{ .run = .{ .first = in_text, .rest = in_text } }, .kind = .text },
});

/// Each byte of a text between tags.
const in_text: syntax.ByteSet = .complement(.init("<"));

/// The tokens of a `<!DOCTYPE>` that change where it ends. A quoted part, a
/// comment and a processing instruction can hold brackets and `>`.
const Doctype = syntax.Lexer(enum { skipped, open, close, end }, Mode, &.{
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "\"", .close = "\"" } }, .kind = .skipped },
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "'", .close = "'" } }, .kind = .skipped },
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "<!--", .close = "-->" } }, .kind = .skipped },
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "<?", .close = "?>" } }, .kind = .skipped },
    .{ .mode = .main, .match = .{ .literal = "<" }, .kind = .skipped },
    .{ .mode = .main, .match = .{ .literal = "[" }, .kind = .open },
    .{ .mode = .main, .match = .{ .literal = "]" }, .kind = .close },
    .{ .mode = .main, .match = .{ .literal = ">" }, .kind = .end },
    .{ .mode = .main, .match = .{ .run = .{ .first = in_doctype, .rest = in_doctype } }, .kind = .skipped },
});

/// Each byte of a `<!DOCTYPE>` that starts no other token.
const in_doctype: syntax.ByteSet = .complement(.init("\"'<[]>"));

/// The memory of a reader.
///
/// ```zig
/// var open: [64][]const u8 = undefined;
/// const buffers: stdx.grammars.xml.Reader.Buffers = .{ .open = &open };
/// ```
pub const Buffers = struct {
    /// Gets the name of each open element. Its length is the largest depth.
    open: [][]const u8,
};

/// The options of a reader.
///
/// ```zig
/// var diagnostic: stdx.syntax.Diagnostic = .{};
/// const options: stdx.grammars.xml.Reader.Options = .{ .diagnostic = &diagnostic };
/// ```
pub const Options = struct {
    /// Gets the place of an error. It never holds text of the input.
    diagnostic: ?*syntax.Diagnostic = null,
    /// The largest number of attributes of one element. It is 1024 at most.
    attributes_max: u32 = 256,
};

/// Why a text is not XML that the reader accepts.
pub const Error = error{
    /// The text ends inside a part, or before the end of the root element.
    UnexpectedEnd,
    /// A part is not written as XML writes it.
    InvalidSyntax,
    /// A name is absent, or starts with a byte that a name cannot.
    InvalidName,
    /// A character, or the number of one, that XML does not permit.
    InvalidCharacter,
    /// An end tag has another name than the open element.
    MismatchedTag,
    /// A tag has two attributes with one name.
    DuplicateAttribute,
    /// A reference has a name that is not one of the five of XML.
    UnknownEntity,
    /// More elements are open than the buffer holds.
    TooDeep,
    /// A tag has more than `attributes_max` attributes.
    TooManyAttributes,
    /// The text has a second root element.
    MultipleRoots,
    /// The text is not UTF-8.
    InvalidUtf8,
};

/// One part of a document.
///
/// ```zig
/// const event: ?stdx.grammars.xml.Reader.Event = try reader.next();
/// if (event) |found| switch (found) {
///     .text, .cdata => |content| std.log.info("{s}", .{content}),
///     .element_start, .element_end, .comment => {},
/// };
/// ```
pub const Event = union(enum) {
    /// A start tag. A tag such as `<a/>` gives this, and then `element_end`.
    element_start: tag.Element,
    /// The end of an element, with its name.
    element_end: []const u8,
    /// Text between tags, as it is in the file. Decode it with `.text`.
    text: []const u8,
    /// The bytes of a `<![CDATA[` part. Decode them with `.cdata`.
    cdata: []const u8,
    /// The bytes of a comment.
    comment: []const u8,
};

/// The input and the place of the next byte.
cursor: syntax.Cursor,
/// The names of the open elements.
open: [][]const u8,
/// The number of open elements.
depth: usize = 0,
/// The options of `init`.
options: Options,
/// The index of the first byte of the last event.
event_start: usize = 0,
/// `true` after the check of the characters of the whole text.
is_checked: bool = false,
/// `true` after the start tag of the root.
has_root: bool = false,
/// `true` after a `<!DOCTYPE>`.
has_doctype: bool = false,
/// `true` when the next event is the end of a tag such as `<a/>`.
is_empty_element: bool = false,

/// Makes a reader.
///
/// ```zig
/// var open: [64][]const u8 = undefined;
/// var reader: stdx.grammars.xml.Reader = .init(text, .{ .open = &open }, .{});
/// ```
///
/// Returns the reader.
pub fn init(
    /// The whole document. The caller keeps it.
    text: []const u8,
    /// The memory of the reader. The caller keeps it.
    buffers: Buffers,
    /// The diagnostic and the limits.
    options: Options,
) Reader {
    return .{ .cursor = .{ .text = text }, .open = buffers.open, .options = options };
}

/// Reads the next part. It skips the XML declaration, processing instructions and
/// a `<!DOCTYPE>`, and does not read the entities that one declares.
///
/// ```zig
/// while (try reader.next()) |event| switch (event) {
///     .element_start => |element| try show(element.name),
///     .element_end, .text, .cdata, .comment => {},
/// };
/// ```
///
/// Returns the event, or `null` after the last one.
///
/// Errors: those of `Error`. Do not call it again after an error.
pub fn next(
    /// The reader.
    reader: *Reader,
) Error!?Event {
    if (!reader.is_checked) try reader.check();
    if (reader.is_empty_element) {
        reader.is_empty_element = false;
        reader.depth -= 1;
        return .{ .element_end = reader.open[reader.depth] };
    }

    const cursor = &reader.cursor;
    // Each turn takes one byte or more.
    while (!cursor.isAtEnd()) {
        reader.event_start = cursor.index;
        if (try reader.readPart()) |found| return found;
    }
    reader.event_start = cursor.index;
    if (!reader.has_root) return reader.fail(error.UnexpectedEnd, cursor.index, "an element");
    if (reader.depth > 0) return reader.fail(error.UnexpectedEnd, cursor.index, "an end tag");

    return null;
}

/// Checks that the text is UTF-8 with no character that XML refuses, and skips a
/// byte order mark.
fn check(
    /// The reader.
    reader: *Reader,
) Error!void {
    const text = reader.cursor.text;
    if (syntax.findInvalidUtf8(text)) |at| return reader.fail(error.InvalidUtf8, at, "UTF-8");
    if (chars.findBadChar(text)) |at| {
        return reader.fail(error.InvalidCharacter, at, "a character that XML permits");
    }
    reader.cursor.skipByteOrderMark();
    reader.is_checked = true;
}

/// Reads the next part of the document.
///
/// Returns `null` for a part that the reader skips.
fn readPart(
    /// The reader, before the end of the text.
    reader: *Reader,
) Error!?Event {
    const cursor = &reader.cursor;
    // Each byte starts a part, so only a mark with no end is not a token.
    const part = (Content.take(cursor, .main) catch return reader.failOpen()) orelse return null;
    switch (part.kind) {
        .text => return reader.readText(part.text, part.start),
        .comment => {
            const comment = try reader.readComment(part.text);
            cursor.index += ">".len;
            return .{ .comment = comment };
        },
        .cdata => {
            if (reader.depth == 0) return reader.fail(error.InvalidSyntax, part.start, "an element");
            return .{ .cdata = part.text["<![CDATA[".len .. part.text.len - "]]>".len] };
        },
        .doctype => try reader.skipDoctype(),
        .instruction => try reader.skipInstruction(),
        .end_tag => return .{ .element_end = try reader.readEndTag() },
        .start_tag => {
            try reader.checkCutMark();
            return .{ .element_start = try reader.readStartTag() };
        },
    }
    return null;
}

/// Fails for a comment or a CDATA part with no end.
fn failOpen(
    /// The reader, at the `<` of the part.
    reader: *const Reader,
) Error {
    if (!std.mem.startsWith(u8, reader.cursor.rest(), "<![CDATA[")) {
        return reader.fail(error.UnexpectedEnd, reader.event_start, "`-->`");
    }
    if (reader.depth == 0) return reader.fail(error.InvalidSyntax, reader.event_start, "an element");

    return reader.fail(error.UnexpectedEnd, reader.event_start, "`]]>`");
}

/// Checks the text before the next `<`.
///
/// Returns `null` for the blanks outside the root element.
fn readText(
    /// The reader.
    reader: *const Reader,
    /// The text.
    text: []const u8,
    /// Its index in the input.
    start: usize,
) Error!?Event {
    if (reader.depth == 0) {
        for (text, start..) |byte, at| {
            if (!tag.blanks.has(byte)) return reader.fail(error.InvalidSyntax, at, "a `<`");
        }
        return null;
    }
    if (std.mem.find(u8, text, "]]>")) |at| {
        return reader.fail(error.InvalidSyntax, start + at, "`]]&gt;` in place of `]]>`");
    }
    try reader.checkReferences(text, start);

    return .{ .text = text };
}

/// Checks each reference of a text or of a value.
fn checkReferences(
    /// The reader.
    reader: *const Reader,
    /// The text.
    text: []const u8,
    /// Its index in the input.
    start: usize,
) Error!void {
    var index: usize = 0;
    // Each turn takes one reference.
    while (std.mem.findScalarPos(u8, text, index, '&')) |at| {
        const reference = chars.readReference(text[at..]) catch |err| {
            return switch (err) {
                error.InvalidSyntax => reader.fail(error.InvalidSyntax, start + at, "`&amp;` in place of `&`"),
                error.UnknownEntity => reader.fail(error.UnknownEntity, start + at, "an entity of XML"),
                error.InvalidCharacter => reader.fail(error.InvalidCharacter, start + at, "a character that XML permits"),
            };
        };
        index = at + reference.len;
    }
}

/// Reads up to a mark, and moves past it.
///
/// Returns the bytes before the mark.
fn readTo(
    /// The reader.
    reader: *Reader,
    /// The mark that ends the part.
    comptime mark: []const u8,
    /// What the diagnostic says.
    comptime expected: []const u8,
) Error![]const u8 {
    const rest = reader.cursor.rest();
    const end = std.mem.find(u8, rest, mark) orelse {
        return reader.fail(error.UnexpectedEnd, reader.event_start, expected);
    };
    reader.cursor.index += end + mark.len;

    return rest[0..end];
}

/// Checks the end of a comment, after its `--`.
///
/// Returns the bytes of the comment.
fn readComment(
    /// The reader, after the `--`.
    reader: *const Reader,
    /// The comment with its marks.
    part: []const u8,
) Error![]const u8 {
    var cursor = reader.cursor;
    // XML does not permit `--` in a comment.
    if (!cursor.eat('>')) {
        if (cursor.isAtEnd()) return reader.failHere("`-->`");
        return reader.fail(error.InvalidSyntax, cursor.index - 2, "`-->`");
    }
    return part["<!--".len .. part.len - "--".len];
}

/// Skips a processing instruction or the XML declaration, after its `<?`.
fn skipInstruction(
    /// The reader.
    reader: *Reader,
) Error!void {
    const cursor = &reader.cursor;
    const length = chars.nameLength(cursor.rest());
    if (length == 0) return reader.failName();
    const target = cursor.rest()[0..length];
    const is_declaration = std.mem.eql(u8, target, "xml");
    // XML keeps this name in each other mix of capital and small letters.
    if (!is_declaration and std.ascii.eqlIgnoreCase(target, "xml")) {
        return reader.fail(error.InvalidSyntax, cursor.index, "a target that is not `xml`");
    }
    const at_start = reader.event_start == 0 or
        (reader.event_start == syntax.byte_order_mark.len and std.mem.startsWith(u8, cursor.text, syntax.byte_order_mark));
    if (is_declaration and !at_start) {
        return reader.fail(error.InvalidSyntax, reader.event_start, "the declaration at the start only");
    }
    cursor.index += length;

    const has_blank = cursor.takeWhile(tag.blanks).len > 0;
    if (is_declaration and !(has_blank and std.mem.startsWith(u8, cursor.rest(), "version"))) {
        return reader.failHere("`version`");
    }
    if (!has_blank and !std.mem.startsWith(u8, cursor.rest(), "?>")) {
        return reader.failHere("a blank or `?>`");
    }
    _ = try reader.readTo("?>", "`?>`");
}

/// Skips a `<!DOCTYPE>` with its internal subset, after its name.
fn skipDoctype(
    /// The reader.
    reader: *Reader,
) Error!void {
    if (reader.has_doctype or reader.has_root) {
        return reader.fail(error.InvalidSyntax, reader.event_start, "one `<!DOCTYPE>` before the root");
    }
    reader.has_doctype = true;

    var brackets: usize = 0;
    // Each turn takes one byte or more.
    while (!reader.cursor.isAtEnd()) {
        const token = (Doctype.take(&reader.cursor, .main) catch return reader.failOpenDoctype()) orelse break;
        switch (token.kind) {
            .skipped => {},
            .open => brackets += 1,
            .close => brackets -|= 1,
            .end => if (brackets == 0) return,
        }
    }
    return reader.fail(error.UnexpectedEnd, reader.event_start, "the end of the `<!DOCTYPE>`");
}

/// Fails for a part of a `<!DOCTYPE>` with no end.
fn failOpenDoctype(
    /// The reader, at the mark that opens the part.
    reader: *const Reader,
) Error {
    const rest = reader.cursor.rest();
    if (rest[0] != '<') return reader.fail(error.UnexpectedEnd, reader.event_start, "a closing quote");
    if (rest[1] == '!') return reader.fail(error.UnexpectedEnd, reader.event_start, "`-->`");

    return reader.fail(error.UnexpectedEnd, reader.event_start, "`?>`");
}

/// Reads an end tag after its `</`, and ends its element.
fn readEndTag(
    /// The reader.
    reader: *Reader,
) Error![]const u8 {
    const cursor = &reader.cursor;
    const length = chars.nameLength(cursor.rest());
    if (length == 0) return reader.failName();
    const name = cursor.rest()[0..length];
    // A name that the end of the text cuts is not a wrong name.
    const is_cut = length == cursor.rest().len and reader.depth > 0 and
        std.mem.startsWith(u8, reader.open[reader.depth - 1], name);
    if (is_cut) {
        cursor.index += length;
        return reader.failHere("a `>`");
    }
    if (reader.depth == 0 or !std.mem.eql(u8, reader.open[reader.depth - 1], name)) {
        return reader.fail(error.MismatchedTag, reader.event_start, "the end tag of the open element");
    }
    cursor.index += length;
    _ = cursor.takeWhile(tag.blanks);
    if (!cursor.eat('>')) return reader.failHere("a `>`");
    reader.depth -= 1;

    return name;
}

/// Reads a start tag after its `<`, and opens its element.
fn readStartTag(
    /// The reader.
    reader: *Reader,
) Error!tag.Element {
    const cursor = &reader.cursor;
    const length = chars.nameLength(cursor.rest());
    if (length == 0) return reader.failName();
    const name = cursor.rest()[0..length];
    if (reader.depth == 0 and reader.has_root) {
        return reader.fail(error.MultipleRoots, reader.event_start, "one root element");
    }
    if (reader.depth == reader.open.len) {
        return reader.fail(error.TooDeep, reader.event_start, "less nesting");
    }
    cursor.index += length;

    const start = cursor.index;
    const end = try reader.readAttributes();
    reader.open[reader.depth] = name;
    reader.depth += 1;
    reader.has_root = true;

    return .{ .name = name, .attributes_text = cursor.text[start..end] };
}

/// Reads and checks the attributes of a start tag, and its end.
///
/// Returns the index after the last attribute.
fn readAttributes(
    /// The reader, after the name of the element.
    reader: *Reader,
) Error!usize {
    const cursor = &reader.cursor;
    // The names so far, so that the check for a second one does not read the tag again.
    var names: [attributes_limit][]const u8 = undefined;
    const count_max = @min(reader.options.attributes_max, attributes_limit);
    var count: u32 = 0;
    // Each turn takes one attribute, or ends the tag.
    while (true) { // lint:allow unbounded_loops: the text ends the tag.
        const space = cursor.takeWhile(tag.blanks);
        const end = cursor.index;
        if (cursor.eat('>')) return end;
        if (cursor.eatText("/>")) {
            reader.is_empty_element = true;
            return end;
        }
        if (space.len == 0) return reader.failHere("a blank, `>` or `/>`");
        if (cursor.isAtEnd()) return reader.failHere("a `>`");

        const attribute = tag.readAttribute(cursor) catch |err| return switch (err) {
            error.InvalidName => reader.fail(error.InvalidName, cursor.index, "a name"),
            error.InvalidSyntax => reader.failHere("a `=` and a value in quotes"),
        };
        if (count == count_max) {
            return reader.fail(error.TooManyAttributes, end, "fewer attributes");
        }
        try reader.checkAttribute(attribute, names[0..count]);
        names[count] = attribute.name;
        count += 1;
    }
}

/// Checks the value of an attribute, and that no earlier one has its name.
fn checkAttribute(
    /// The reader, after the closing quote.
    reader: *const Reader,
    /// The attribute.
    attribute: tag.Attribute,
    /// The names of the attributes of the tag before it.
    earlier: []const []const u8,
) Error!void {
    const value_start = reader.cursor.index - 1 - attribute.value.len;
    if (std.mem.findScalar(u8, attribute.value, '<')) |at| {
        return reader.fail(error.InvalidSyntax, value_start + at, "`&lt;` in place of `<`");
    }
    try reader.checkReferences(attribute.value, value_start);

    for (earlier) |name| {
        if (!std.mem.eql(u8, name, attribute.name)) continue;
        const name_start = @intFromPtr(attribute.name.ptr) - @intFromPtr(reader.cursor.text.ptr);
        return reader.fail(error.DuplicateAttribute, name_start, "one attribute with this name");
    }
}

/// Refuses a mark such as `<!--` that the end of the text cuts.
fn checkCutMark(
    /// The reader, after a `<`.
    reader: *const Reader,
) Error!void {
    const rest = reader.cursor.text[reader.event_start..];
    if (rest.len < "<!".len) return;
    for ([_][]const u8{ "<!--", "<![CDATA[", "<!DOCTYPE" }) |mark| {
        if (rest.len < mark.len and std.mem.startsWith(u8, mark, rest)) {
            return reader.fail(error.UnexpectedEnd, reader.event_start, "the rest of the mark");
        }
    }
}

/// Fails where a name must be, with `error.UnexpectedEnd` when the text ends.
fn failName(
    /// The reader.
    reader: *const Reader,
) Error {
    if (reader.cursor.isAtEnd()) return reader.failHere("a name");

    return reader.fail(error.InvalidName, reader.cursor.index, "a name");
}

/// Fails at the cursor, with `error.UnexpectedEnd` when the text ends there.
fn failHere(
    /// The reader.
    reader: *const Reader,
    /// What the reader expected.
    comptime expected: []const u8,
) Error {
    if (reader.cursor.isAtEnd()) return reader.fail(error.UnexpectedEnd, reader.cursor.index, expected);

    return reader.fail(error.InvalidSyntax, reader.cursor.index, expected);
}

/// Fills the diagnostic of the caller, and gives the error.
fn fail(
    /// The reader.
    reader: *const Reader,
    /// The error to give.
    comptime err: Error,
    /// The index of the wrong byte.
    offset: usize,
    /// What the reader expected there.
    comptime expected: []const u8,
) Error {
    return syntax.Diagnostic.failAt(reader.options.diagnostic, err, reader.cursor.text, offset, expected);
}
