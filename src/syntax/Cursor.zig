//! A position in a slice of text, which moves forward.
//!
//! A cursor does not allocate, and each text that it gives is a part of the input.

const std = @import("std");
const simd = @import("../simd/simd.zig");
const ByteSet = @import("ByteSet.zig");
const Place = @import("Diagnostic.zig").Place;

const byte_order_mark = @import("text.zig").byte_order_mark;

const Cursor = @This();

// docs:context const file: []const u8 = "";
// docs:context var value: enum { none, some } = .some;
// docs:context const blanks: stdx.syntax.ByteSet = comptime .init(" \t");
// docs:context var lines: usize = 0;

/// The full text. The caller keeps it while it uses the cursor.
text: []const u8,
/// The index of the next byte. It is never larger than the length of `text`.
index: usize = 0,

/// Moves past a byte order mark at the start of the text.
///
/// ```zig
/// var cursor: stdx.syntax.Cursor = .{ .text = file };
/// cursor.skipByteOrderMark();
/// ```
pub fn skipByteOrderMark(
    /// The cursor. It moves only when it is at the start.
    cursor: *Cursor,
) void {
    if (cursor.index == 0) _ = cursor.eatText(byte_order_mark);
}

/// Moves past a text if the next bytes are it, in capital or small letters of
/// ASCII, as CSS and HTML read a word.
///
/// ```zig
/// if (cursor.eatTextIgnoreCase("none")) value = .none;
/// ```
///
/// Returns `true` when it moved.
pub fn eatTextIgnoreCase(
    /// The cursor.
    cursor: *Cursor,
    /// The text to find.
    text: []const u8,
) bool {
    if (!std.ascii.startsWithIgnoreCase(cursor.rest(), text)) return false;
    cursor.index += text.len;

    return true;
}

/// Moves past the separator of a list: bytes of a set, one mark at most, and bytes
/// of the set again. So it reads `1 2`, `1,2` and `1 , 2`.
///
/// ```zig
/// const had_comma = cursor.skipSeparator(blanks, ',');
/// ```
///
/// Returns `true` when the mark was there. Then an item must follow.
pub fn skipSeparator(
    /// The cursor.
    cursor: *Cursor,
    /// The bytes that can be around the mark.
    comptime around: ByteSet,
    /// The mark.
    mark: u8,
) bool {
    _ = cursor.takeWhile(around);
    const had_mark = cursor.eat(mark);
    _ = cursor.takeWhile(around);

    return had_mark;
}

/// Tells if each byte is read. Use it as the condition of a loop.
///
/// ```zig
/// while (!cursor.isAtEnd()) lines += @intFromBool(cursor.next() == '\n');
/// ```
///
/// Returns `true` at the end of the text.
pub fn isAtEnd(
    /// The cursor.
    cursor: Cursor,
) bool {
    return cursor.index == cursor.text.len;
}

/// Gives the text that is not read.
///
/// ```zig
/// const is_exported = std.mem.startsWith(u8, cursor.rest(), "export ");
/// ```
///
/// Returns a part of `text`, which is empty at the end.
pub fn rest(
    /// The cursor.
    cursor: Cursor,
) []const u8 {
    return cursor.text[cursor.index..];
}

/// Gives the next byte, and does not move.
///
/// ```zig
/// const is_quoted = cursor.peek() == '"';
/// ```
///
/// Returns the byte, or `null` at the end.
pub fn peek(
    /// The cursor.
    cursor: Cursor,
) ?u8 {
    return cursor.peekAt(0);
}

/// Gives a byte after the next one, and does not move.
///
/// ```zig
/// // A comment starts with two slashes.
/// const is_comment = cursor.peek() == '/' and cursor.peekAt(1) == '/';
/// ```
///
/// Returns the byte, or `null` when it is past the end.
pub fn peekAt(
    /// The cursor.
    cursor: Cursor,
    /// The number of bytes after the next one. 0 is the next byte. All values are
    /// permitted.
    ahead: usize,
) ?u8 {
    if (ahead >= cursor.text.len - cursor.index) return null;

    return cursor.text[cursor.index + ahead];
}

/// Gives the next byte, and moves past it.
///
/// ```zig
/// const byte = cursor.next() orelse return error.UnexpectedEnd;
/// ```
///
/// Returns the byte, or `null` at the end.
pub fn next(
    /// The cursor.
    cursor: *Cursor,
) ?u8 {
    const byte = cursor.peek() orelse return null;
    cursor.index += 1;

    return byte;
}

/// Moves past the next byte if it is the byte that you give.
///
/// ```zig
/// if (!cursor.eat('=')) return error.MissingEquals;
/// ```
///
/// Returns `true` when it moved.
pub fn eat(
    /// The cursor.
    cursor: *Cursor,
    /// The byte that must be next.
    byte: u8,
) bool {
    if (cursor.peek() != byte) return false;
    cursor.index += 1;

    return true;
}

/// Moves past a text if it is next.
///
/// ```zig
/// const is_exported = cursor.eatText("export ");
/// ```
///
/// Returns `true` when it moved. It does not move for a part of the text.
pub fn eatText(
    /// The cursor.
    cursor: *Cursor,
    /// The text that must be next.
    comptime literal: []const u8,
) bool {
    if (!std.mem.startsWith(u8, cursor.rest(), literal)) return false;
    cursor.index += literal.len;

    return true;
}

/// Reads the bytes that are in a set.
///
/// ```zig
/// const number = cursor.takeWhile(.range('0', '9'));
/// ```
///
/// Returns the run, which is a part of `text`. It is empty when the next byte is
/// not in the set.
pub fn takeWhile(
    /// The cursor.
    cursor: *Cursor,
    /// The bytes of the run. It is `comptime`, so that its table is made one time.
    comptime set: ByteSet,
) []const u8 {
    const start = cursor.index;
    for (cursor.rest()) |byte| {
        if (!set.has(byte)) break;
        cursor.index += 1;
    }

    return cursor.text[start..cursor.index];
}

/// Reads the bytes before the first byte of a set. It reads many bytes at a time.
///
/// ```zig
/// const name = cursor.takeUntil("=\n");
/// ```
///
/// Returns the run, which is a part of `text`. The cursor stops at the byte of the
/// set, or at the end when the text has none.
pub fn takeUntil(
    /// The cursor.
    cursor: *Cursor,
    /// The bytes that stop the run, in any order. An empty set reads all the rest.
    comptime set: []const u8,
) []const u8 {
    const start = cursor.index;
    cursor.index += simd.findAny(cursor.rest(), set) orelse cursor.rest().len;

    return cursor.text[start..cursor.index];
}

/// Gives the line and the column of the next byte. It reads the text up to that
/// byte, so call it after an error.
///
/// ```zig
/// const place = cursor.place();
/// std.log.err("line {d}, column {d}", .{ place.line, place.column });
/// ```
///
/// Returns the place.
pub fn place(
    /// The cursor.
    cursor: Cursor,
) Place {
    return .of(cursor.text, cursor.index);
}
