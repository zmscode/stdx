//! The shared parts of readers and writers: a cursor, runs of bytes, escapes and the
//! place of an error.
//!
//! The overview of the module is in `docs/syntax.md`, beside this file.
//!
//! ```zig
//! // Read the key and the value of a line such as "port=8080".
//! const digits: stdx.syntax.ByteSet = .range('0', '9');
//! var cursor: stdx.syntax.Cursor = .{ .text = line };
//! const key = cursor.takeUntil("=");
//! if (!cursor.eat('=')) return error.MissingEquals;
//! const value = cursor.takeWhile(digits);
//! ```

const escape = @import("escape.zig");
const scan = @import("scan.zig");

/// A set of byte values, for a test of one byte.
pub const ByteSet = @import("ByteSet.zig");
/// A position in a slice of text, which moves forward.
pub const Cursor = @import("Cursor.zig");
/// The place of an error, and what the parser expected there.
pub const Diagnostic = @import("Diagnostic.zig");
/// A byte that a format cannot hold as it is, and what to write for it.
pub const Escape = escape.Escape;
/// Finds the first byte of a text that is in a set that is known at run time.
pub const findAnyOf = scan.findAnyOf;
/// A line, a column and a byte offset in a text.
pub const Place = Diagnostic.Place;
/// The errors of `takeRun`.
pub const TakeError = scan.TakeError;
/// Copies bytes from a source to a buffer, up to a byte of a set.
pub const takeRun = scan.takeRun;
/// Writes a text, with some bytes replaced.
pub const writeEscaped = escape.writeEscaped;
