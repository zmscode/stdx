//! The shared parts of a parser: a cursor, sets of bytes and the place of an error.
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

/// A set of byte values, for a test of one byte.
pub const ByteSet = @import("ByteSet.zig");
/// A position in a slice of text, which moves forward.
pub const Cursor = @import("Cursor.zig");
/// The place of an error, and what the parser expected there.
pub const Diagnostic = @import("Diagnostic.zig");
/// A line, a column and a byte offset in a text.
pub const Place = Diagnostic.Place;
