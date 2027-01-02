//! Puts values in the place of `$NAME` in a text.
//!
//! The idea comes from baskingspot/stdx, which has it from `os.Expand` of Go.

const std = @import("std");
const Io = std.Io;

// docs:context var out: *std.Io.Writer = undefined;
// docs:context var init: std.process.Init = undefined;

/// Writes `text` with the value of each `$NAME` and `${NAME}`.
///
/// A name is letters, digits and `_`, and does not start with a digit. A name
/// that `lookup` does not know stays as it is, as does each other `$`. It does
/// not read quotes: `'$HOME'` changes too.
///
/// ```zig
/// const lookup = struct {
///     fn call(environ: *const std.process.Environ.Map, name: []const u8) ?[]const u8 {
///         return environ.get(name);
///     }
/// }.call;
///
/// try stdx.shell.expand(out, "$HOME/notes", init.environ_map, lookup);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn expand(
    /// Gets the result.
    out: *Io.Writer,
    /// The text with the names.
    text: []const u8,
    /// Goes to `lookup` as it is.
    context: anytype,
    /// Returns the value of a name, or null when it has none.
    comptime lookup: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The name, without `$` or braces.
        []const u8,
    ) ?[]const u8,
) Io.Writer.Error!void {
    var rest = text;
    // Each turn removes at least one byte.
    while (std.mem.findScalar(u8, rest, '$')) |dollar| {
        try out.writeAll(rest[0..dollar]);
        rest = rest[dollar..];

        const reference = read(rest) orelse {
            try out.writeByte('$');
            rest = rest[1..];
            continue;
        };
        try out.writeAll(lookup(context, reference.name) orelse rest[0..reference.len]);
        rest = rest[reference.len..];
    }
    try out.writeAll(rest);
}

/// A `$NAME` or `${NAME}` in a text, and the number of bytes that it takes.
const Reference = struct { name: []const u8, len: usize };

/// The reference at the start of `text`, which starts with `$`.
/// Null when no valid name follows the `$`, or a `{` has no `}`.
fn read(
    /// A text that starts with `$`.
    text: []const u8,
) ?Reference {
    const is_braced = text.len > 1 and text[1] == '{';
    const start: usize = if (is_braced) 2 else 1;
    var end = start;
    while (end < text.len and isNameByte(text[end])) end += 1;

    if (end == start or std.ascii.isDigit(text[start])) return null;
    if (!is_braced) return .{ .name = text[start..end], .len = end };
    if (end == text.len or text[end] != '}') return null;

    return .{ .name = text[start..end], .len = end + 1 };
}

/// Whether a variable name can have this byte.
///
/// ```zig
/// const is_name = isNameByte('_'); // true
/// ```
pub fn isNameByte(
    /// The byte to check.
    byte: u8,
) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}
