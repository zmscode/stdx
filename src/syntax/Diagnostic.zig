//! The place of an error in a text, and what the parser expected there.
//!
//! The error that a function returns tells the kind. A diagnostic tells the place.
//! No field holds text from the input, because an input can hold secrets.

const std = @import("std");

const byte_order_mark = @import("text.zig").byte_order_mark;

const Diagnostic = @This();

// docs:context var options: struct { diagnostic: ?*stdx.syntax.Diagnostic } = undefined;
// docs:context var diagnostic: ?*stdx.syntax.Diagnostic = null;
// docs:context const place: stdx.syntax.Place = .{};
// docs:context const text: []const u8 = "";
// docs:context const at: usize = 0;
// docs:context var cursor: stdx.syntax.Cursor = .{ .text = "" };

/// Where the error is. It is all zeros before an error.
place: Place = .{},
/// What the parser expected, such as `a closing quote`. It is empty when the error
/// says enough.
expected: []const u8 = "",
/// The field, column or variable of the program that the error is about, or empty.
name: []const u8 = "",

/// A position in a text.
///
/// ```zig
/// // Tell the user where a file is wrong.
/// const place: stdx.syntax.Place = .of("a,b\nc,\"d", 6);
/// std.log.err("line {d}, column {d}", .{ place.line, place.column }); // line 2, column 3
/// ```
pub const Place = struct {
    /// The index of the byte, from 0.
    offset: u64 = 0,
    /// The line, from 1. Only `\n` starts a new line. It is 0 when there is no place.
    line: u64 = 0,
    /// The column in bytes, from 1. It is 0 when there is no place.
    column: u64 = 0,

    /// Finds the line and the column of a byte. It reads the text up to that byte,
    /// so call it after an error, and not for each token.
    ///
    /// ```zig
    /// // Byte 4 is the first byte of the second line.
    /// const place: stdx.syntax.Place = .of("[1,\n2]", 4); // line 2, column 1
    /// ```
    ///
    /// Returns the place.
    pub fn of(
        /// The full text.
        text: []const u8,
        /// The index of the byte, from 0. It can be the length of the text. A
        /// larger value is a bug of the caller, and stops the program in a build
        /// with safety checks.
        offset: usize,
    ) Place {
        std.debug.assert(offset <= text.len);

        const before = text[0..offset];
        var line_start = if (std.mem.findScalarLast(u8, before, '\n')) |at| at + 1 else 0;
        // A byte order mark at the start of a file has no column.
        if (line_start == 0 and std.mem.startsWith(u8, before, byte_order_mark)) {
            line_start = byte_order_mark.len;
        }

        return .{
            .offset = offset,
            .line = std.mem.countScalar(u8, before, '\n') + 1,
            .column = offset - line_start + 1,
        };
    }
};

/// Fills the diagnostic of a caller, when there is one, and gives the error. Each
/// reader fails through this.
///
/// ```zig
/// return stdx.syntax.Diagnostic.fail(options.diagnostic, error.InvalidQuote, place, "a closing quote", "");
/// ```
///
/// Returns `err`.
pub fn fail(
    /// Gets the place, when it is not `null`.
    into: ?*Diagnostic,
    /// The error to give.
    comptime err: anytype,
    /// Where the error is.
    place: Place,
    /// What the reader expected, or empty.
    comptime expected: []const u8,
    /// The field, column or variable of the program, or empty.
    comptime name: []const u8,
) @TypeOf(err) {
    if (into) |diagnostic| diagnostic.* = .init(place, expected, name);

    return err;
}

/// Is `fail` for a byte of a text. It finds the line and the column only when the
/// caller wants them.
///
/// ```zig
/// return stdx.syntax.Diagnostic.failAt(diagnostic, error.InvalidSyntax, text, at, "a `=`");
/// ```
///
/// Returns `err`.
pub fn failAt(
    /// Gets the place, when it is not `null`.
    into: ?*Diagnostic,
    /// The error to give.
    comptime err: anytype,
    /// The full text.
    text: []const u8,
    /// The index of the wrong byte.
    offset: usize,
    /// What the reader expected.
    comptime expected: []const u8,
) @TypeOf(err) {
    if (into) |diagnostic| diagnostic.* = .init(.of(text, offset), expected, "");

    return err;
}

/// Makes a diagnostic. Both texts must be known at `comptime`, so that no text from
/// the input can get into them.
///
/// ```zig
/// const diagnostic: stdx.syntax.Diagnostic = .init(cursor.place(), "a closing quote", "");
/// ```
///
/// Returns the diagnostic.
pub fn init(
    /// Where the error is.
    place: Place,
    /// What the parser expected, or empty.
    comptime expected: []const u8,
    /// The field, column or variable of the program, or empty.
    comptime name: []const u8,
) Diagnostic {
    return .{ .place = place, .expected = expected, .name = name };
}
