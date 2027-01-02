//! The attributes of one start tag, which a reader gives without a copy.

const std = @import("std");
const syntax = @import("../../syntax/syntax.zig");
const chars = @import("chars.zig");

// docs:context var width: ?[]const u8 = null;
// docs:context var count: usize = 0;
// docs:context var cursor: stdx.syntax.Cursor = .{ .text = "a='1'" };
// docs:context const show = struct { fn call(_: anytype) !void {} }.call;

/// The blanks of XML.
pub const blanks: syntax.ByteSet = .init(" \t\r\n");

/// One attribute of a start tag.
///
/// ```zig
/// const attribute: stdx.grammars.xml.Attribute = .{ .name = "width", .value = "10" };
/// std.log.info("{s}={s}", .{ attribute.name, attribute.value });
/// ```
pub const Attribute = struct {
    /// The name.
    name: []const u8,
    /// The bytes between the quotes. Decode them with `decode` and `.attribute`.
    value: []const u8,
};

/// The start tag of an element.
///
/// ```zig
/// if (std.mem.eql(u8, element.name, "rect")) width = element.attribute("width");
/// ```
pub const Element = struct {
    /// The name of the element.
    name: []const u8,
    /// The bytes of the tag after the name, with each attribute.
    attributes_text: []const u8,

    /// Gives the attributes, in the order of the tag.
    ///
    /// ```zig
    /// var attributes = element.attributes();
    /// while (attributes.next()) |attribute| try show(attribute);
    /// ```
    ///
    /// Returns the iterator.
    pub fn attributes(
        /// The element.
        element: Element,
    ) Attributes {
        return .{ .cursor = .{ .text = element.attributes_text } };
    }

    /// Finds an attribute by its name.
    ///
    /// ```zig
    /// const id = element.attribute("id") orelse "";
    /// ```
    ///
    /// Returns the bytes between its quotes, or `null` when the tag has none.
    pub fn attribute(
        /// The element.
        element: Element,
        /// The name.
        name: []const u8,
    ) ?[]const u8 {
        var iterator = element.attributes();
        // Each turn takes one attribute.
        while (iterator.next()) |found| {
            if (std.mem.eql(u8, found.name, name)) return found.value;
        }
        return null;
    }
};

/// The attributes of one tag, one at a time.
///
/// ```zig
/// var found: stdx.grammars.xml.Attributes = element.attributes();
/// while (found.next()) |attribute| std.log.info("{s}", .{attribute.name});
/// ```
pub const Attributes = struct {
    /// The place in the bytes of the tag.
    cursor: syntax.Cursor,

    /// Gives the next attribute.
    ///
    /// ```zig
    /// while (attributes.next()) |_| count += 1;
    /// ```
    ///
    /// Returns the attribute, or `null` after the last one.
    pub fn next(
        /// The iterator.
        iterator: *Attributes,
    ) ?Attribute {
        _ = iterator.cursor.takeWhile(blanks);
        if (iterator.cursor.isAtEnd()) return null;

        // A reader checked each tag that it gave.
        return readAttribute(&iterator.cursor) catch null;
    }
};

/// Reads one attribute at the cursor: a name, `=` and a value in quotes.
///
/// ```zig
/// const attribute = try readAttribute(&cursor);
/// ```
///
/// Returns the attribute.
///
/// Errors:
/// - `error.InvalidName`: no name is at the cursor.
/// - `error.InvalidSyntax`: the `=` or a quote is absent.
pub fn readAttribute(
    /// The cursor, at the first byte of the name.
    cursor: *syntax.Cursor,
) error{
    /// No name is at the cursor.
    InvalidName,
    /// The `=` or a quote is absent.
    InvalidSyntax,
}!Attribute {
    const length = chars.nameLength(cursor.rest());
    if (length == 0) return error.InvalidName;
    const name = cursor.rest()[0..length];
    cursor.index += length;

    _ = cursor.takeWhile(blanks);
    if (!cursor.eat('=')) return error.InvalidSyntax;
    _ = cursor.takeWhile(blanks);
    const quote = cursor.next() orelse return error.InvalidSyntax;
    const value = switch (quote) {
        '"' => cursor.takeUntil("\""),
        '\'' => cursor.takeUntil("'"),
        // lint:allow switch_else: each other byte is not a quote.
        else => {
            cursor.index -= 1;
            return error.InvalidSyntax;
        },
    };
    if (!cursor.eat(quote)) return error.InvalidSyntax;

    return .{ .name = name, .value = value };
}
