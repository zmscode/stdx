//! Replaces the comments and trailing commas of JSONC text with spaces.

const std = @import("std");
const scan = @import("scan.zig");

// docs:context const jsonc = @import("jsonc.zig");
// docs:context const Settings = struct { port: u16 = 8080 };
// docs:context const text: []const u8 = "{}";

/// The three bytes of the UTF-8 byte order mark. Some editors write them at the
/// start of a file.
pub const byte_order_mark = "\xEF\xBB\xBF";

/// Why a text cannot be made into JSON.
pub const SyntaxError = error{
    /// A `/*` has no `*/` after it.
    UnterminatedComment,
};

/// A place in a text.
///
/// ```zig
/// // After an error of `parse`, print where the parse stopped.
/// var diagnostic: stdx.json.Diagnostic = .{};
/// _ = stdx.json.parse(Settings, arena, text, .{ .diagnostic = &diagnostic }) catch |err| {
///     std.log.err("{t} at {d}:{d}", .{ err, diagnostic.line, diagnostic.column });
///     return err;
/// };
/// ```
pub const Diagnostic = struct {
    /// The line, from 1. It is 0 before an error.
    line: u64 = 0,
    /// The column in bytes, from 1. It is 0 before an error.
    column: u64 = 0,
};

/// Makes JSON from JSONC, in place. Each comment, each trailing comma and a byte
/// order mark at the start become spaces. Line breaks stay. Thus each other byte
/// keeps its place, and an error position in the result is correct for the
/// original text.
///
/// A trailing comma is a comma after a value and before `]` or `}`. The function
/// does not check the JSON. A wrong text such as `[,]` stays wrong, and a JSON
/// parser then refuses it.
///
/// ```zig
/// var text = "[1, 2,] // two".*;
/// try stdx.json.blankComments(&text, null); // "[1, 2 ]       "
/// ```
///
/// Errors:
/// - `error.UnterminatedComment`: a block comment has no end. A part of the text
///   can already be changed.
pub fn blankComments(
    /// The JSONC text. The function changes it.
    text: []u8,
    /// When it is not `null`, gets the place of the `/*` that has no end.
    diagnostic: ?*Diagnostic,
) SyntaxError!void {
    if (std.mem.startsWith(u8, text, byte_order_mark)) @memset(text[0..byte_order_mark.len], ' ');

    // A comma that is trailing, if the next byte of JSON closes a list.
    var comma: ?usize = null;
    // The last byte of JSON before this one.
    var previous: u8 = 0;
    var index: usize = 0;
    // Each step moves `index` forward.
    while (index < text.len) {
        const byte = text[index];
        if (std.ascii.isWhitespace(byte)) {
            index += 1;
            continue;
        }
        if (commentEnd(text, index)) |end| {
            const stop = end catch |err| {
                if (diagnostic) |place| place.* = placeOf(text, index);
                return err;
            };
            blank(text[index..stop]);
            index = stop;
            continue;
        }

        if (byte == ']' or byte == '}') {
            if (comma) |at| text[at] = ' ';
        }
        comma = if (byte == ',' and endsValue(previous)) index else null;
        previous = byte;
        index = if (byte == '"') stringEnd(text, index) else index + 1;
    }
}

/// Finds the end of the comment that starts at `start`.
///
/// Returns the index after the comment, or `null` when no comment starts there. A
/// line comment stops before its line break.
///
/// Errors:
/// - `error.UnterminatedComment`: a block comment has no end.
///
/// ```zig
/// // "// a" is a comment of four bytes.
/// const end = try jsonc.commentEnd("// a\n1", 0).?; // 4
/// ```
pub fn commentEnd(
    /// The text.
    text: []const u8,
    /// The byte where the comment can start. It must not be more than the length
    /// of the text.
    start: usize,
) ?SyntaxError!usize {
    const rest = text[start..];
    if (std.mem.startsWith(u8, rest, "//")) {
        return std.mem.findAnyPos(u8, text, start, "\r\n") orelse text.len;
    }
    if (!std.mem.startsWith(u8, rest, "/*")) return null;

    const close = std.mem.findPos(u8, text, start + 2, "*/") orelse return error.UnterminatedComment;
    return close + 2;
}

/// Returns the index after the string that starts at `start`, or the length of
/// the text when the string has no end. The JSON parser reports that error.
fn stringEnd(
    /// The text.
    text: []const u8,
    /// The index of the quote that opens the string.
    start: usize,
) usize {
    var index = start + 1;
    // Each turn moves `index` forward.
    while (index < text.len) {
        index = scan.plainRun(text, index).end;
        if (index == text.len) break;
        switch (text[index]) {
            // The next byte is a part of the string, also when it is a quote.
            '\\' => index += 2,
            '"' => return index + 1,
            // lint:allow switch_else: a control byte, which the JSON parser refuses.
            else => index += 1,
        }
    }

    return text.len;
}

/// Tells if a value can stop with `byte`, so that a comma can follow it.
///
/// Returns `false` for 0, `[`, `{`, `,` and `:`, and `true` for each other byte.
///
/// ```zig
/// // `1,` can be a trailing comma, but `[,` cannot.
/// const after_number = jsonc.endsValue('1'); // true
/// const after_bracket = jsonc.endsValue('['); // false
/// ```
pub fn endsValue(
    /// The last byte of JSON before the comma, not a space. 0 when there is no
    /// byte before it.
    byte: u8,
) bool {
    return switch (byte) {
        0, '[', '{', ',', ':' => false,
        // lint:allow switch_else: a string, a number, a word or a closed list.
        else => true,
    };
}

/// Writes spaces over a comment, and keeps its line breaks.
fn blank(
    /// The bytes of one comment. The function changes them.
    comment: []u8,
) void {
    for (comment) |*byte| {
        if (byte.* != '\n' and byte.* != '\r') byte.* = ' ';
    }
}

/// Gives the line and column of byte `index`. Only `\n` starts a new line.
///
/// Returns the place. The line and the column start at 1, and the column counts
/// bytes.
///
/// ```zig
/// // Byte 4 is the first byte of the second line.
/// const place = jsonc.placeOf("[1,\n2]", 4); // .{ .line = 2, .column = 1 }
/// ```
pub fn placeOf(
    /// The text.
    text: []const u8,
    /// The index of the byte. It can be the length of the text. A larger value is
    /// out of bounds, which panics in a build with safety checks.
    index: usize,
) Diagnostic {
    const before = text[0..index];
    const line_start = if (std.mem.findScalarLast(u8, before, '\n')) |at| at + 1 else 0;

    return .{
        .line = std.mem.countScalar(u8, before, '\n') + 1,
        .column = index - line_start + 1,
    };
}
