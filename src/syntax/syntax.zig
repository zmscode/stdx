//! The shared parts of readers and writers: a cursor, runs of bytes, escapes, a
//! lexer, a parser, a tree and the place of an error.
//!
//! The overview of the module is in `docs/syntax.md`, beside this file.
//!
//! ```zig
//! // Read the key and the value of a line such as "port=8080".
//! const digits: stdx.syntax.ByteSet = comptime .range('0', '9');
//! var cursor: stdx.syntax.Cursor = .{ .text = line };
//! const key = cursor.takeUntil("=");
//! if (!cursor.eat('=')) return error.MissingEquals;
//! const value = cursor.takeWhile(digits);
//! ```

const escape = @import("escape.zig");
const lexer = @import("lexer.zig");
const number = @import("number.zig");
const parser = @import("parser.zig");
const scan = @import("scan.zig");
const stream = @import("stream.zig");
const text = @import("text.zig");
const tree = @import("tree.zig");

// docs:context const line: []const u8 = "port=8080";

/// A set of byte values, for a test of one byte.
pub const ByteSet = @import("ByteSet.zig");
/// A position in a slice of text, which moves forward.
pub const Cursor = @import("Cursor.zig");
/// A text between two marks, which a rule takes.
pub const Delimited = lexer.Delimited;
/// The place of an error, and what the parser expected there.
pub const Diagnostic = @import("Diagnostic.zig");
/// A byte that a format cannot hold as it is, and what to write for it.
pub const Escape = escape.Escape;
/// Finds the first byte of a text that is in a set that is known at run time.
pub const findAnyOf = scan.findAnyOf;
/// Makes a lexer type from a table of rules.
pub const Lexer = lexer.Lexer;
/// The bytes that a rule of a lexer takes.
pub const Match = lexer.Match;
/// Makes a parser type over a lexer.
pub const Parser = parser.Parser;
/// A line, a column and a byte offset in a text.
pub const Place = Diagnostic.Place;
/// One way to make a token, in one mode.
pub const Rule = lexer.Rule;
/// A run of bytes of two sets, which a rule takes.
pub const Run = lexer.Run;
/// The errors of `takeRun`.
pub const TakeError = scan.TakeError;
/// Copies bytes from a source to a buffer, up to a byte of a set.
pub const takeRun = scan.takeRun;
/// Makes a tree type for the parts of a text.
pub const Tree = tree.Tree;
/// Writes a text, with some bytes replaced.
pub const writeEscaped = escape.writeEscaped;
/// A position in a `std.Io.Reader`.
pub const Stream = stream.Stream;
/// The mark that some programs put at the start of a UTF-8 file.
pub const byte_order_mark = text.byte_order_mark;
/// Finds the first byte that is not UTF-8.
pub const findInvalidUtf8 = text.findInvalidUtf8;
/// Tells the line of places that move forward.
pub const Lines = text.Lines;
/// Gives the length of the number at the start of a text.
pub const numberLength = number.numberLength;
/// An escape that `matchEscape` found.
pub const Escaped = escape.Escaped;
/// Finds which escape starts a text.
pub const matchEscape = escape.matchEscape;
