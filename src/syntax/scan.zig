//! Finds and copies runs of bytes, when the bytes that stop a run are known only at
//! run time, such as the delimiter of CSV.
//!
//! For a set that is known at `comptime`, use `stdx.simd.findAny`.

const std = @import("std");
const Io = std.Io;

// docs:context var source: *std.Io.Reader = undefined;

/// The number of bytes in one block: the vector length that the target suggests,
/// or 16.
const width = std.simd.suggestVectorLength(u8) orelse 16;

/// The errors of `takeRun`.
pub const TakeError = error{
    /// The source failed.
    ReadFailed,
    /// The run does not fit in the buffer of the caller.
    TooLong,
};

/// Finds the first byte of a text that is in a small set. It reads many bytes at a
/// time.
///
/// ```zig
/// const delimiter: u8 = ';';
/// const end = stdx.syntax.findAnyOf("lamp;2", 2, .{ delimiter, '\n' }); // 4
/// ```
///
/// Returns the index of the byte, or `null` when the text has none of the set.
pub fn findAnyOf(
    /// The text to search.
    text: []const u8,
    /// The number of bytes of the set, from 1.
    comptime count: usize,
    /// The bytes that you look for, in any order.
    set: [count]u8,
) ?usize {
    comptime std.debug.assert(count > 0);
    const Block = @Vector(width, u8);
    var index: usize = 0;

    while (text.len - index >= width) : (index += width) {
        const block: Block = text[index..][0..width].*;
        var found: @Vector(width, bool) = @splat(false);
        inline for (0..count) |member| found |= block == @as(Block, @splat(set[member]));

        if (std.simd.firstTrue(found)) |lane| return index + lane;
    }

    for (text[index..], index..) |byte, at| {
        inline for (0..count) |member| {
            if (byte == set[member]) return at;
        }
    }

    return null;
}

/// Copies bytes from a source to a buffer, up to the first byte of a set. It takes
/// that byte from the source, and does not copy it. A run can be longer than the
/// buffer of the source.
///
/// ```zig
/// var field: [256]u8 = undefined;
/// var len: usize = 0;
/// const stop = try stdx.syntax.takeRun(source, 2, .{ ',', '\n' }, &field, &len);
/// // field[0..len] is the field, and stop is ',', '\n' or null.
/// ```
///
/// Returns the byte that stopped the run, or `null` at the end of the source.
///
/// Errors:
/// - `error.ReadFailed`: the source failed.
/// - `error.TooLong`: the run does not fit. A part of it can be in `out`, and the
///   rest stays in the source.
pub fn takeRun(
    /// Gives the text. It needs a buffer of 1 byte or more.
    source: *Io.Reader,
    /// The number of bytes of the set, from 1.
    comptime count: usize,
    /// The bytes that stop the run.
    stops: [count]u8,
    /// Gets the run, from the index `len`.
    out: []u8,
    /// The number of bytes of `out` that are used, which the function increases.
    /// It must not be larger than the length of `out`.
    len: *usize,
) TakeError!?u8 {
    std.debug.assert(len.* <= out.len);

    // Each turn takes one byte or more, or returns.
    while (true) { // lint:allow unbounded_loops: the end of the source returns.
        const chunk = source.peekGreedy(1) catch |err| switch (err) {
            error.EndOfStream => return null,
            error.ReadFailed => return error.ReadFailed,
        };
        const found = findAnyOf(chunk, count, stops);
        const run = chunk[0 .. found orelse chunk.len];
        if (run.len > out.len - len.*) return error.TooLong;
        @memcpy(out[len.*..][0..run.len], run);
        len.* += run.len;

        const at = found orelse {
            source.toss(run.len);
            continue;
        };
        const stop = chunk[at];
        source.toss(at + 1);

        return stop;
    }
}
