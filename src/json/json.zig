//! JSON with comments and trailing commas, into your own type.
//!
//! The overview of the module is in `json.md`, beside this file.
//!
//! ```zig
//! const Settings = struct { port: u16 = 8080, name: []const u8 };
//!
//! // The text can have `//` and `/* */` comments and trailing commas.
//! const settings = try stdx.json.parse(Settings, arena, text, .{});
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const jsonc = @import("jsonc.zig");

/// Replaces the comments and trailing commas of JSONC text with spaces.
pub const blankComments = jsonc.blankComments;
/// A place in a text.
pub const Diagnostic = jsonc.Diagnostic;
/// Why a text cannot be made into JSON.
pub const SyntaxError = jsonc.SyntaxError;

/// The errors of `parse`: a comment with no end, and the errors of `std.json`.
pub const ParseError = SyntaxError || std.json.ParseError(std.json.Scanner);

/// The kind of text that `parse` accepts.
pub const Dialect = enum {
    /// JSON as RFC 8259 defines it.
    json,
    /// JSON with `//` and `/* */` comments, trailing commas and a byte order mark.
    jsonc,
};

/// The options of `parse`.
pub const ParseOptions = struct {
    /// The kind of text.
    dialect: Dialect = .jsonc,
    /// Accepts a key that the type has no field for. When `false`, such a key is
    /// `error.UnknownField`.
    ignore_unknown_fields: bool = false,
    /// Gets the place where the parse stopped with an error.
    diagnostic: ?*Diagnostic = null,
};

/// Reads JSON or JSONC text into a value of `T`. `std.json` does the parse, so
/// its rules for each type apply.
///
/// ```zig
/// var diagnostic: stdx.json.Diagnostic = .{};
/// const settings = stdx.json.parse(Settings, arena, text, .{
///     .diagnostic = &diagnostic,
/// }) catch |err| {
///     std.log.err("{t} at line {d}, column {d}", .{ err, diagnostic.line, diagnostic.column });
///     return err;
/// };
/// ```
///
/// Returns the value. Its memory is in `arena`, and it does not point into
/// `text`.
///
/// Errors:
/// - `error.UnterminatedComment`: a block comment has no end.
/// - `error.SyntaxError` and `error.UnexpectedEndOfInput`: the text is wrong.
/// - `error.UnknownField`, `error.MissingField`, `error.UnexpectedToken` and the
///   other errors of `std.json`: the text does not fit `T`.
/// - `error.OutOfMemory`: `arena` has no memory.
pub fn parse(
    /// The type of the result, such as a struct or `std.json.Value`.
    comptime T: type,
    /// Holds a copy of the text and the result. The function does not free them
    /// piece by piece, so use an arena.
    arena: Allocator,
    /// The full text. The function does not change it.
    text: []const u8,
    /// The dialect and the place for errors.
    options: ParseOptions,
) ParseError!T {
    const copy = try arena.dupe(u8, text);
    switch (options.dialect) {
        .json => {},
        .jsonc => try blankComments(copy, options.diagnostic),
    }

    var scanner: std.json.Scanner = .initCompleteInput(arena, copy);
    defer scanner.deinit();
    var place: std.json.Scanner.Diagnostics = .{};
    scanner.enableDiagnostics(&place);

    return std.json.parseFromTokenSourceLeaky(T, arena, &scanner, .{
        .ignore_unknown_fields = options.ignore_unknown_fields,
    }) catch |err| {
        if (options.diagnostic) |diagnostic| {
            diagnostic.* = .{ .line = place.getLine(), .column = place.getColumn() };
        }
        return err;
    };
}
