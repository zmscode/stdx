//! A writer that keeps all its bytes in memory, up to a limit.
//!
//! `std.Io.Writer.fixed` needs a buffer of the full size, and
//! `std.Io.Writer.Allocating` has no limit. This writer starts with no memory,
//! grows as you write, and stops at `size_max`, a `stdx.mem.ByteSize`.
//!
//! ```zig
//! // A reply that another program controls can have at most 1 MiB.
//! var reply: stdx.Io.BoundedWriter = .init(gpa, try .of(1, .mib));
//! defer reply.deinit();
//!
//! try reply.print("{d} items\n", .{item_count});
//! const text = reply.written();
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const ByteSize = @import("../mem/mem.zig").ByteSize;

const BoundedWriter = @This();

/// Why a write failed.
pub const Error = error{
    /// The bytes did not fit below `size_max`.
    LimitExceeded,
    /// The allocator had no memory.
    OutOfMemory,
};

/// The errors of `print`.
pub const PrintError = Error || Writer.Error;

/// Owns the memory of the bytes.
gpa: Allocator,
/// For code that takes a `*std.Io.Writer`. Do not copy it out of the struct.
writer: Writer,
/// The most bytes that the writer keeps.
size_max: ByteSize,
/// The cause of the last `error.WriteFailed` of `writer`, or `null`. `std`
/// permits only that one name there.
err: ?Error = null,

const vtable: Writer.VTable = .{
    .drain = drain,
    .flush = Writer.noopFlush,
    .rebase = rebase,
};

/// Makes an empty writer. It allocates no memory before the first write.
///
/// ```zig
/// var out: stdx.Io.BoundedWriter = .init(gpa, try .of(4, .kib));
/// defer out.deinit();
/// ```
///
/// Returns the writer. The caller frees it with `deinit`.
pub fn init(
    /// Owns the memory of the bytes.
    gpa: Allocator,
    /// The most bytes that the writer keeps, such as `try .of(1, .mib)` or
    /// `.{ .bytes = 512 }`. 0 permits no bytes.
    size_max: ByteSize,
) BoundedWriter {
    return .{
        .gpa = gpa,
        .writer = .{ .buffer = &.{}, .vtable = &vtable },
        .size_max = size_max,
    };
}

/// Frees the bytes.
///
/// ```zig
/// defer out.deinit();
/// ```
pub fn deinit(
    /// The writer. Do not use it after this call.
    bounded: *BoundedWriter,
) void {
    bounded.gpa.free(bounded.writer.buffer);
    bounded.* = undefined;
}

/// Gets the bytes that are in the writer.
///
/// ```zig
/// const text = out.written();
/// ```
///
/// Returns a slice that stays valid until the next write or `deinit`.
pub fn written(
    /// The writer.
    bounded: *const BoundedWriter,
) []u8 {
    return bounded.writer.buffer[0..bounded.writer.end];
}

/// Adds formatted text, as `std.Io.Writer.print` does, but adds all of it or
/// nothing.
///
/// ```zig
/// try out.print("{s}: {d}\n", .{ name, count });
/// ```
///
/// Errors:
/// - `error.LimitExceeded`: the text does not fit below `size_max`.
/// - `error.OutOfMemory`: the allocator had no memory.
/// - `error.WriteFailed`: a `format` method of an argument failed.
pub fn print(
    /// The writer.
    bounded: *BoundedWriter,
    /// As for `std.Io.Writer.print`.
    comptime format: []const u8,
    /// The values that `format` names.
    args: anytype,
) PrintError!void {
    const end = bounded.writer.end;
    bounded.err = null;
    bounded.writer.print(format, args) catch {
        bounded.writer.end = end;
        return bounded.err orelse error.WriteFailed;
    };
}

/// Adds all of `bytes`, or nothing.
///
/// ```zig
/// try out.writeAll("ready\n");
/// ```
///
/// Errors:
/// - `error.LimitExceeded`: `bytes` does not fit below `size_max`.
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn writeAll(
    /// The writer.
    bounded: *BoundedWriter,
    /// Any bytes. The writer keeps a copy.
    bytes: []const u8,
) Error!void {
    // Only `drain` can fail here, and it sets `err`.
    bounded.writer.writeAll(bytes) catch return bounded.err.?;
}

/// Adds one byte.
///
/// ```zig
/// try out.writeByte('\n');
/// ```
///
/// Errors:
/// - `error.LimitExceeded`: the writer is full.
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn writeByte(
    /// The writer.
    bounded: *BoundedWriter,
    /// The byte.
    byte: u8,
) Error!void {
    // Only `drain` can fail here, and it sets `err`.
    bounded.writer.writeByte(byte) catch return bounded.err.?;
}

/// Takes the bytes out of the writer, which is then empty.
///
/// ```zig
/// const body = try out.toOwnedSlice();
/// defer gpa.free(body);
/// ```
///
/// Returns the bytes. The caller frees them with the allocator of `init`.
///
/// Errors:
/// - `error.OutOfMemory`: the allocator could not make the smaller copy. The
///   writer does not change.
pub fn toOwnedSlice(
    /// The writer.
    bounded: *BoundedWriter,
) Allocator.Error![]u8 {
    const result = try bounded.gpa.realloc(bounded.writer.buffer, bounded.writer.end);
    bounded.writer.buffer = &.{};
    bounded.writer.end = 0;

    return result;
}

/// Removes the bytes and `err`. It keeps the memory for the next writes.
///
/// ```zig
/// out.clearRetainingCapacity();
/// ```
pub fn clearRetainingCapacity(
    /// The writer.
    bounded: *BoundedWriter,
) void {
    bounded.writer.end = 0;
    bounded.err = null;
}

/// Makes room for `count` more bytes. The buffer is never longer than
/// `size_max`, so a write that fits in the buffer cannot pass the limit.
fn reserve(
    /// The writer.
    bounded: *BoundedWriter,
    /// The number of bytes that come next.
    count: usize,
) Writer.Error!void {
    const w = &bounded.writer;
    std.debug.assert(w.buffer.len <= bounded.size_max.bytes);
    if (count > bounded.size_max.bytes - w.end) return bounded.fail(error.LimitExceeded);

    const needed = w.end + count;
    if (needed <= w.buffer.len) return;

    const capacity = @min(bounded.size_max.bytes, std.ArrayList(u8).growCapacity(needed));
    w.buffer = bounded.gpa.realloc(w.buffer, capacity) catch return bounded.fail(error.OutOfMemory);
}

/// Records why a write of `writer` failed.
fn fail(
    /// The writer.
    bounded: *BoundedWriter,
    /// The cause.
    cause: Error,
) Writer.Error {
    bounded.err = cause;

    return error.WriteFailed;
}

/// Adds all of `data`, or nothing. `std` calls it when the buffer is too small.
fn drain(
    /// The writer in a `BoundedWriter`.
    w: *Writer,
    /// The slices to add. The last one occurs `splat` times.
    data: []const []const u8,
    /// The number of copies of the last slice.
    splat: usize,
) Writer.Error!usize {
    const bounded: *BoundedWriter = @alignCast(@fieldParentPtr("writer", w));
    const slices = data[0 .. data.len - 1];
    const pattern = data[data.len - 1];

    // A count that overflows is over each limit.
    var count = std.math.mul(usize, pattern.len, splat) catch return bounded.fail(error.LimitExceeded);
    for (slices) |bytes| {
        count = std.math.add(usize, count, bytes.len) catch return bounded.fail(error.LimitExceeded);
    }
    try bounded.reserve(count);

    for (slices) |bytes| {
        @memcpy(w.buffer[w.end..][0..bytes.len], bytes);
        w.end += bytes.len;
    }
    for (0..splat) |_| {
        // An empty pattern has no limit on `splat`.
        if (pattern.len == 0) break;
        @memcpy(w.buffer[w.end..][0..pattern.len], pattern);
        w.end += pattern.len;
    }

    return count;
}

/// Makes room for `std` to write in the buffer itself.
fn rebase(
    /// The writer in a `BoundedWriter`.
    w: *Writer,
    /// The writer keeps all its bytes, so this has no effect.
    preserve: usize,
    /// The number of bytes of room that `std` asks for.
    capacity: usize,
) Writer.Error!void {
    _ = preserve;
    const bounded: *BoundedWriter = @alignCast(@fieldParentPtr("writer", w));

    try bounded.reserve(capacity);
}
