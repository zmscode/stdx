//! A writer that keeps all its bytes in memory, up to a limit.
//!
//! `std.Io.Writer.fixed` needs a buffer of the full size, and
//! `std.Io.Writer.Allocating` has no limit. This writer starts with no memory,
//! grows as you write, and stops at `size_max`.
//!
//! ```zig
//! // A reply that another program controls can have at most 1 MiB.
//! var reply: stdx.Io.BoundedWriter = .init(gpa, 1024 * 1024);
//! defer reply.deinit();
//!
//! try reply.writer.print("{d} items\n", .{item_count});
//! const text = reply.written();
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

const BoundedWriter = @This();

/// Why a write returned `error.WriteFailed`.
pub const Failure = enum {
    /// The bytes did not fit below `size_max`.
    limit_exceeded,
    /// The allocator had no memory.
    out_of_memory,
};

/// Owns the memory of the bytes.
gpa: Allocator,
/// Write to this. Do not copy it out of the struct.
writer: Writer,
/// The most bytes that the writer keeps.
size_max: usize,
/// The cause of the last failed write, or `null` if no write failed.
failure: ?Failure = null,

const vtable: Writer.VTable = .{
    .drain = drain,
    .flush = Writer.noopFlush,
    .rebase = rebase,
};

/// Makes an empty writer. It allocates no memory before the first write.
///
/// ```zig
/// var out: stdx.Io.BoundedWriter = .init(gpa, 4096);
/// defer out.deinit();
/// ```
///
/// Returns the writer. The caller frees it with `deinit`.
pub fn init(
    /// Owns the memory of the bytes.
    gpa: Allocator,
    /// The most bytes that the writer keeps. 0 permits no bytes.
    size_max: usize,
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

/// Removes the bytes and the failure. It keeps the memory for the next writes.
///
/// ```zig
/// out.clearRetainingCapacity();
/// ```
pub fn clearRetainingCapacity(
    /// The writer.
    bounded: *BoundedWriter,
) void {
    bounded.writer.end = 0;
    bounded.failure = null;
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
    std.debug.assert(w.buffer.len <= bounded.size_max);
    if (count > bounded.size_max - w.end) return bounded.fail(.limit_exceeded);

    const needed = w.end + count;
    if (needed <= w.buffer.len) return;

    const capacity = @min(bounded.size_max, std.ArrayList(u8).growCapacity(needed));
    w.buffer = bounded.gpa.realloc(w.buffer, capacity) catch return bounded.fail(.out_of_memory);
}

/// Records why a write failed.
fn fail(
    /// The writer.
    bounded: *BoundedWriter,
    /// The cause.
    failure: Failure,
) Writer.Error {
    bounded.failure = failure;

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
    var count = std.math.mul(usize, pattern.len, splat) catch return bounded.fail(.limit_exceeded);
    for (slices) |bytes| {
        count = std.math.add(usize, count, bytes.len) catch return bounded.fail(.limit_exceeded);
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
