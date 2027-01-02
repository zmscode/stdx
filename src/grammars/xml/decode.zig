//! The text that a part of an XML file stands for.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const chars = @import("chars.zig");

// docs:context var out: *std.Io.Writer = undefined;
// docs:context const raw: []const u8 = "a &lt; b";

/// Where the text is in the file, which decides what changes.
///
/// ```zig
/// // An attribute value turns each line end and tab into a space.
/// const how: stdx.grammars.xml.Decoding = .attribute;
/// try stdx.grammars.xml.decode(out, "a\tb", how);
/// ```
pub const Decoding = enum {
    /// Between tags: references and line ends.
    text,
    /// A value of an attribute: references, and each blank becomes a space.
    attribute,
    /// In `<![CDATA[`: line ends only.
    cdata,
};

/// Why a text cannot be decoded. Text that a `Reader` gave always can.
pub const DecodeError = chars.ReferenceError;

/// Writes the text that a part of the file stands for. A `\r\n` and a lone `\r`
/// become one line end.
///
/// ```zig
/// try stdx.grammars.xml.decode(out, "a &lt; b", .text); // a < b
/// ```
///
/// Errors:
/// - Those of `DecodeError`.
/// - `error.WriteFailed`: `out` refused.
pub fn decode(
    /// Gets the text.
    out: *Io.Writer,
    /// The bytes of the file.
    raw: []const u8,
    /// Where they are.
    how: Decoding,
) (DecodeError || Io.Writer.Error)!void {
    var index: usize = 0;
    // Each turn takes one byte or more.
    while (index < raw.len) {
        const byte = raw[index];
        if (byte == '&' and how != .cdata) {
            const reference = try chars.readReference(raw[index..]);
            var bytes: [4]u8 = undefined;
            const len = std.unicode.utf8Encode(reference.code, &bytes) catch return error.InvalidCharacter;
            try out.writeAll(bytes[0..len]);
            index += reference.len;
            continue;
        }
        index += 1;
        // The `\r` of `\r\n` goes away.
        if (byte == '\r' and index < raw.len and raw[index] == '\n') continue;

        const is_blank = byte == '\t' or byte == '\n' or byte == '\r';
        if (how == .attribute and is_blank) {
            try out.writeByte(' ');
        } else {
            try out.writeByte(if (byte == '\r') '\n' else byte);
        }
    }
}

/// Gives the text that a part of the file stands for.
///
/// ```zig
/// const title = try stdx.grammars.xml.decodeAlloc(arena, raw, .text);
/// ```
///
/// Returns `raw` itself when nothing changes, and a new text in `gpa` when
/// something does. Use an arena, so that you need not know which.
///
/// Errors:
/// - Those of `DecodeError`.
/// - `error.OutOfMemory`.
pub fn decodeAlloc(
    /// Holds a changed text.
    gpa: Allocator,
    /// The bytes of the file.
    raw: []const u8,
    /// Where they are.
    how: Decoding,
) (DecodeError || Allocator.Error)![]const u8 {
    const changes: []const u8 = switch (how) {
        .text => "&\r",
        .attribute => "&\r\n\t",
        .cdata => "\r",
    };
    if (std.mem.findAny(u8, raw, changes) == null) return raw;

    var out: Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    decode(&out.writer, raw, how) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        error.InvalidSyntax, error.UnknownEntity, error.InvalidCharacter => |found| return found,
    };

    return out.toOwnedSlice();
}
