//! Writes a text with some bytes replaced, as the writer of a format does.

const std = @import("std");
const Io = std.Io;
const simd = @import("../simd/simd.zig");

/// A byte that a format cannot hold as it is, and what to write for it.
///
/// ```zig
/// const less: stdx.syntax.Escape = .{ .byte = '<', .text = "&lt;" };
/// ```
pub const Escape = struct {
    /// The byte to replace.
    byte: u8,
    /// The text that takes its place.
    text: []const u8,
};

/// Writes a text, with each byte of a set replaced by its text. It writes the runs
/// between those bytes in one call each.
///
/// ```zig
/// // The quotes of a CSV field: each `"` becomes two.
/// try stdx.syntax.writeEscaped(out, "a \"b\"", &.{.{ .byte = '"', .text = "\"\"" }});
/// ```
///
/// The build fails if two escapes have the same byte.
///
/// Errors:
/// - `error.WriteFailed`: `out` refused. A part of the text can be in it.
pub fn writeEscaped(
    /// Gets the text.
    out: *Io.Writer,
    /// The text to write.
    text: []const u8,
    /// The bytes to replace. An empty list writes the text as it is.
    comptime escapes: []const Escape,
) Io.Writer.Error!void {
    const set = comptime bytesOf(escapes);

    var rest = text;
    // Each turn removes one byte or more from `rest`.
    while (find(rest, &set)) |at| {
        try out.writeAll(rest[0..at]);
        inline for (escapes) |escape| {
            if (rest[at] == escape.byte) try out.writeAll(escape.text);
        }
        rest = rest[at + 1 ..];
    }
    try out.writeAll(rest);
}

/// The index of the first byte of `text` that is in `set`.
fn find(
    /// The text to search.
    text: []const u8,
    /// The bytes to find.
    comptime set: []const u8,
) ?usize {
    // The search of `std` for one byte is faster for a short text.
    if (set.len == 1) return std.mem.findScalar(u8, text, set[0]);

    return simd.findAny(text, set);
}

/// The bytes of the escapes, each one time.
fn bytesOf(
    /// The escapes.
    comptime escapes: []const Escape,
) [escapes.len]u8 {
    var bytes: [escapes.len]u8 = undefined;
    for (escapes, 0..) |escape, index| {
        if (std.mem.findScalar(u8, bytes[0..index], escape.byte) != null) {
            @compileError("writeEscaped: two escapes have the same byte");
        }
        bytes[index] = escape.byte;
    }

    return bytes;
}
