//! A position in a `std.Io.Reader`, with its line and column. It is the `Cursor`
//! of a source that is read as it comes.

const std = @import("std");
const Io = std.Io;
const Place = @import("Diagnostic.zig").Place;
const scan = @import("scan.zig");

// docs:context var record: [256]u8 = undefined;
// docs:context var len: usize = 0;

/// A source and the place of its next byte. It does not allocate.
///
/// ```zig
/// var stream: stdx.syntax.Stream = .{ .source = reader };
/// var line: [256]u8 = undefined;
/// var len: usize = 0;
/// const stop = try stream.takeRun(1, .{'\n'}, &line, &len);
/// if (stop != null) stream.countLine();
/// ```
pub const Stream = struct {
    /// Gives the text. It needs a buffer of 1 byte or more.
    source: *Io.Reader,
    /// The number of bytes that are taken.
    offset: u64 = 0,
    /// The number of line ends that the caller has counted.
    line_ends: usize = 0,
    /// The offset of the first byte of the current line.
    line_start: u64 = 0,

    /// Gives the next byte, and does not take it.
    ///
    /// ```zig
    /// if (try stream.peek() == '"') stream.toss(1);
    /// ```
    ///
    /// Returns the byte, or `null` at the end.
    ///
    /// Errors: `error.ReadFailed`.
    pub fn peek(
        /// The stream.
        stream: *Stream,
    ) error{
        /// The source failed.
        ReadFailed,
    }!?u8 {
        return stream.source.peekByte() catch |err| switch (err) {
            error.EndOfStream => null,
            error.ReadFailed => error.ReadFailed,
        };
    }

    /// Takes bytes that the source holds, such as the one that `peek` gave.
    ///
    /// ```zig
    /// stream.toss(1);
    /// ```
    pub fn toss(
        /// The stream.
        stream: *Stream,
        /// The number of bytes, which are buffered.
        count: usize,
    ) void {
        stream.source.toss(count);
        stream.offset += count;
    }

    /// Takes the next byte if it is `byte`.
    ///
    /// ```zig
    /// if (try stream.eat('\n')) stream.countLine();
    /// ```
    ///
    /// Returns `true` when it took it.
    ///
    /// Errors: `error.ReadFailed`.
    pub fn eat(
        /// The stream.
        stream: *Stream,
        /// The byte that must be next.
        byte: u8,
    ) error{
        /// The source failed.
        ReadFailed,
    }!bool {
        if (try stream.peek() != byte) return false;
        stream.toss(1);

        return true;
    }

    /// Copies a run of bytes, and takes the byte that stops it. It is
    /// `stdx.syntax.takeRun`, and counts the offset.
    ///
    /// ```zig
    /// const stop = try stream.takeRun(2, .{ ',', '\n' }, &record, &len);
    /// ```
    ///
    /// Returns the byte that stopped the run, or `null` at the end.
    ///
    /// Errors: those of `takeRun`.
    pub fn takeRun(
        /// The stream.
        stream: *Stream,
        /// The number of stops.
        comptime count: usize,
        /// The bytes that stop the run.
        stops: [count]u8,
        /// Gets the run.
        out: []u8,
        /// The bytes of `out` that are used. It grows.
        len: *usize,
    ) scan.TakeError!?u8 {
        const start = len.*;
        const stop = scan.takeRun(stream.source, count, stops, out, len) catch |err| {
            stream.offset += len.* - start;
            return err;
        };
        stream.offset += len.* - start + @intFromBool(stop != null);

        return stop;
    }

    /// Notes that a line ended with the last byte that was taken.
    ///
    /// ```zig
    /// stream.countLine();
    /// ```
    pub fn countLine(
        /// The stream.
        stream: *Stream,
    ) void {
        stream.line_ends += 1;
        stream.line_start = stream.offset;
    }

    /// Gives the place of a byte of the current line.
    ///
    /// ```zig
    /// const place = stream.placeAt(stream.offset - 1);
    /// ```
    ///
    /// Returns the place.
    pub fn placeAt(
        /// The stream.
        stream: Stream,
        /// The offset of the byte in the source.
        offset: u64,
    ) Place {
        return .{ .offset = offset, .line = stream.line_ends + 1, .column = offset -| stream.line_start + 1 };
    }
};
