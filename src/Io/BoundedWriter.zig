//! A writer that keeps all its bytes in memory, up to a limit.
//!
//! `std.Io.Writer.fixed` needs a buffer of the full size, and
//! `std.Io.Writer.Allocating` has no limit. This writer starts with no memory,
//! grows as you write, and stops at `size_max`, a `stdx.mem.ByteSize`. At the
//! limit it can fail, cut the text, or send it on.
//!
//! ```zig
//! // A reply that another program controls can have at most 1 MiB.
//! var reply: stdx.Io.BoundedWriter = .init(gpa, .mib(1));
//! defer reply.deinit();
//!
//! try reply.print("{d} items\n", .{item_count});
//! const text = reply.written();
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const ByteSize = @import("../mem/mem.zig").ByteSize;

// docs:context var item_count: usize = undefined;
// docs:context var out: stdx.Io.BoundedWriter = undefined;
// docs:context var page: stdx.Io.BoundedWriter = undefined;
// docs:context var rows: []const []const u8 = undefined;
// docs:context var stdout: std.Io.File.Writer = undefined;
// docs:context var id: u32 = undefined;
// docs:context var name: []const u8 = undefined;
// docs:context var count: usize = undefined;

/// The type of this file.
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

/// What a write that does not fit does.
///
/// ```zig
/// // A log line is better short than absent.
/// var line: stdx.Io.BoundedWriter = .initOptions(gpa, .{
///     .size_max = .b(120),
///     .on_full = .truncate,
/// });
/// ```
pub const OnFull = enum {
    /// It returns an error, and adds nothing.
    fail,
    /// It adds what fits, ends the text with `truncation_marker`, and succeeds.
    /// The writer then drops the later writes of `writer`, `print` and the other
    /// functions here. A cut can leave some room, and a direct
    /// `writer.writableSlice` call can then still add bytes after the marker.
    truncate,
};

/// The settings of `initOptions`.
///
/// ```zig
/// const options: stdx.Io.BoundedWriter.Options = .{ .size_max = .kib(4) };
/// var out: stdx.Io.BoundedWriter = .initOptions(gpa, options);
/// ```
pub const Options = struct {
    /// The most bytes that the writer keeps.
    size_max: ByteSize,
    /// What a write that does not fit does.
    on_full: OnFull = .fail,
};

/// The end of a text that was cut. A `size_max` of less than 3 bytes keeps only a
/// part of it.
pub const truncation_marker = "...";

/// Owns the memory of the bytes.
gpa: Allocator,
/// For code that takes a `*std.Io.Writer`. Do not copy it out of the struct.
writer: Writer,
/// The most bytes that the writer keeps. Do not make it smaller after a write: a
/// later write can stop the program.
size_max: ByteSize,
/// What a write that does not fit does.
on_full: OnFull,
/// `true` after the writer cut its text.
truncated: bool = false,
/// The memory. `writer.buffer` is all of it, but only the text after a cut.
allocation: []u8 = &.{},
/// The cause of the last `error.WriteFailed` of `writer`, or `null`. `std`
/// permits only that one name there.
err: ?Error = null,

/// The functions of `writer`. There is no buffer to send on, so `flush` does
/// nothing.
const vtable: Writer.VTable = .{
    .drain = drain,
    .flush = Writer.noopFlush,
    .rebase = rebase,
};

/// Makes an empty writer. It allocates no memory before the first write.
///
/// ```zig
/// var out: stdx.Io.BoundedWriter = .init(gpa, .kib(4));
/// defer out.deinit();
/// ```
///
/// Returns the writer, which fails at the limit. The caller frees it with
/// `deinit`.
pub fn init(
    /// Owns the memory of the bytes.
    gpa: Allocator,
    /// The most bytes that the writer keeps, such as `.mib(1)`. 0 permits no
    /// bytes.
    size_max: ByteSize,
) BoundedWriter {
    return .initOptions(gpa, .{ .size_max = size_max });
}

/// Makes an empty writer, and selects what it does at the limit.
///
/// ```zig
/// // A preview of a message, which ends in "..." when the message is long.
/// var preview: stdx.Io.BoundedWriter = .initOptions(gpa, .{
///     .size_max = .b(80),
///     .on_full = .truncate,
/// });
/// defer preview.deinit();
/// ```
///
/// Returns the writer. The caller frees it with `deinit`.
pub fn initOptions(
    /// Owns the memory of the bytes.
    gpa: Allocator,
    /// The limit, and what occurs there.
    options: Options,
) BoundedWriter {
    return .{
        .gpa = gpa,
        .writer = .{ .buffer = &.{}, .vtable = &vtable },
        .size_max = options.size_max,
        .on_full = options.on_full,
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
    bounded.gpa.free(bounded.allocation);
    bounded.* = undefined;
}

/// Gets the bytes that are in the writer.
///
/// ```zig
/// const text = out.written();
/// ```
///
/// Returns a slice of the memory of the writer. It stays valid until the next
/// write, `flushTo`, `toOwnedSlice`, `clearRetainingCapacity` or `deinit`.
pub fn written(
    /// The writer.
    bounded: *const BoundedWriter,
) []u8 {
    return bounded.writer.buffer[0..bounded.writer.end];
}

/// Adds formatted text, as `std.Io.Writer.print` does. When `on_full` is
/// `.fail`, it adds all of the text or nothing. When `on_full` is `.truncate`,
/// it cuts a text that does not fit, and succeeds.
///
/// ```zig
/// try out.print("{s}: {d}\n", .{ name, count });
/// ```
///
/// Errors:
/// - `error.LimitExceeded`: the text does not fit below `size_max`, and
///   `on_full` is `.fail`.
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
    bounded.writer.print(format, args) catch return bounded.rollBack(end);
}

/// Adds `value` as compact JSON. It adds all of it or nothing, also when
/// `on_full` is `.truncate`, because a part of a value is not JSON. After a
/// cut, it adds nothing and succeeds.
///
/// ```zig
/// try out.writeJson(.{ .id = 7, .name = "Ada" });
/// ```
///
/// Errors: the same as `print`.
pub fn writeJson(
    /// The writer.
    bounded: *BoundedWriter,
    /// A value that `std.json.Stringify` can write.
    value: anytype,
) PrintError!void {
    const end = bounded.writer.end;
    const on_full = bounded.on_full;
    bounded.on_full = .fail;
    defer bounded.on_full = on_full;

    bounded.err = null;
    std.json.Stringify.value(value, .{}, &bounded.writer) catch return bounded.rollBack(end);
}

/// Adds `value` as ZON. It adds all of it or nothing, also when `on_full` is
/// `.truncate`. After a cut, it adds nothing and succeeds.
///
/// ```zig
/// try out.writeZon(.{ .port = 8080 });
/// ```
///
/// Errors: the same as `print`.
pub fn writeZon(
    /// The writer.
    bounded: *BoundedWriter,
    /// A value that `std.zon.stringify` can write.
    value: anytype,
) PrintError!void {
    const end = bounded.writer.end;
    const on_full = bounded.on_full;
    bounded.on_full = .fail;
    defer bounded.on_full = on_full;

    bounded.err = null;
    std.zon.stringify.serialize(value, .{}, &bounded.writer) catch return bounded.rollBack(end);
}

/// Sends the text to `destination`, and empties the writer. It does not flush
/// `destination`.
///
/// ```zig
/// // The last page, after the last `printOrFlush`.
/// try page.flushTo(&stdout.interface);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: `destination` failed. The writer keeps its text, but
///   `destination` can have a part of it.
pub fn flushTo(
    /// The writer.
    bounded: *BoundedWriter,
    /// Gets the text.
    destination: *Writer,
) Writer.Error!void {
    try destination.writeAll(bounded.written());
    bounded.clearRetainingCapacity();
}

/// Adds all of `bytes`. If they do not fit, or the text was cut, it first sends the text to
/// `destination`. Thus `bytes` is never in two parts.
///
/// ```zig
/// for (rows) |row| try page.writeAllOrFlush(&stdout.interface, row);
/// try page.flushTo(&stdout.interface);
/// ```
///
/// Errors:
/// - `error.LimitExceeded`: `bytes` is longer than `size_max`. Nothing changes.
/// - `error.OutOfMemory`: the allocator had no memory.
/// - `error.WriteFailed`: `destination` failed.
pub fn writeAllOrFlush(
    /// The writer.
    bounded: *BoundedWriter,
    /// Gets the text when the writer is full.
    destination: *Writer,
    /// Any bytes.
    bytes: []const u8,
) PrintError!void {
    try bounded.makeRoom(destination, bytes.len);
    try bounded.writeAll(bytes);
}

/// Adds formatted text. If it does not fit, or the text was cut, it first sends
/// the text of the writer to `destination`. It formats `args` two times.
///
/// ```zig
/// try page.printOrFlush(&stdout.interface, "{d},{s}\n", .{ id, name });
/// ```
///
/// Errors: the same as `writeAllOrFlush`, and `error.WriteFailed` when a
/// `format` method of an argument failed.
pub fn printOrFlush(
    /// The writer.
    bounded: *BoundedWriter,
    /// Gets the text when the writer is full.
    destination: *Writer,
    /// As for `std.Io.Writer.print`.
    comptime format: []const u8,
    /// The values that `format` names.
    args: anytype,
) PrintError!void {
    var buffer: [64]u8 = undefined;
    var counter: Writer.Discarding = .init(&buffer);
    try counter.writer.print(format, args);

    try bounded.makeRoom(destination, counter.fullCount());
    try bounded.print(format, args);
}

/// Empties the writer into `destination`, if `count` more bytes do not fit.
fn makeRoom(
    /// The writer.
    bounded: *BoundedWriter,
    /// Gets the text of the writer.
    destination: *Writer,
    /// The number of bytes that come next. More than `size_max` gives
    /// `error.LimitExceeded`.
    count: u64,
) PrintError!void {
    if (count > bounded.size_max.bytes) return error.LimitExceeded;
    if (bounded.truncated or count > bounded.size_max.bytes - bounded.writer.end) {
        try bounded.flushTo(destination);
    }
}

/// Removes the part that a failed call added, and gets the cause.
fn rollBack(
    /// The writer.
    bounded: *BoundedWriter,
    /// The length of the text before the call.
    end: usize,
) PrintError {
    // A cut replaced bytes before `end`, so that text stays.
    if (!bounded.truncated) bounded.writer.end = end;

    return bounded.err orelse error.WriteFailed;
}

/// Adds all of `bytes`, or nothing. When `on_full` is `.truncate`, it cuts bytes
/// that do not fit, and succeeds.
///
/// ```zig
/// try out.writeAll("ready\n");
/// ```
///
/// Errors:
/// - `error.LimitExceeded`: `bytes` does not fit below `size_max`, and
///   `on_full` is `.fail`.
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
/// - `error.LimitExceeded`: the writer is full, and `on_full` is `.fail`.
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
    const result = try bounded.gpa.realloc(bounded.allocation, bounded.writer.end);
    bounded.allocation = &.{};
    bounded.clearRetainingCapacity();

    return result;
}

/// Removes the bytes and `err`, and clears `truncated`. It keeps the memory for
/// the next writes.
///
/// ```zig
/// out.clearRetainingCapacity();
/// ```
pub fn clearRetainingCapacity(
    /// The writer.
    bounded: *BoundedWriter,
) void {
    bounded.writer.buffer = bounded.allocation;
    bounded.writer.end = 0;
    bounded.truncated = false;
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
    bounded.allocation = bounded.gpa.realloc(bounded.allocation, capacity) catch {
        return bounded.fail(error.OutOfMemory);
    };
    w.buffer = bounded.allocation;
}

/// Ends a full writer with `truncation_marker`, and closes it.
fn truncate(
    /// A writer with `size_max` bytes of text.
    bounded: *BoundedWriter,
) void {
    const w = &bounded.writer;
    const marker = truncation_marker[0..@min(truncation_marker.len, w.end)];
    var keep = w.end - marker.len;
    // Do not cut a UTF-8 character. Its later bytes start with the bits `10`.
    for (0..3) |_| {
        if (keep == 0 or w.buffer[keep] & 0xc0 != 0x80) break;
        keep -= 1;
    }

    @memcpy(w.buffer[keep..][0..marker.len], marker);
    w.end = keep + marker.len;
    // With no free room, each later write comes to `drain`, which drops it.
    w.buffer = w.buffer[0..w.end];
    bounded.truncated = true;
}

/// Copies the start of `data` to the buffer, which has room for `count` bytes.
fn copy(
    /// The writer in a `BoundedWriter`.
    w: *Writer,
    /// The slices to add. The last one occurs `splat` times.
    data: []const []const u8,
    /// The number of copies of the last slice.
    splat: usize,
    /// The number of bytes to copy.
    count: usize,
) void {
    const end = w.end + count;

    for (data[0 .. data.len - 1]) |bytes| {
        const part = bytes[0..@min(bytes.len, end - w.end)];
        @memcpy(w.buffer[w.end..][0..part.len], part);
        w.end += part.len;
    }
    const pattern = data[data.len - 1];
    for (0..splat) |_| {
        // An empty pattern has no limit on `splat`.
        if (pattern.len == 0 or w.end == end) break;
        const part = pattern[0..@min(pattern.len, end - w.end)];
        @memcpy(w.buffer[w.end..][0..part.len], part);
        w.end += part.len;
    }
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

/// Adds `data`. `std` calls it when the buffer is too small.
fn drain(
    /// The writer in a `BoundedWriter`.
    w: *Writer,
    /// The slices to add. The last one occurs `splat` times.
    data: []const []const u8,
    /// The number of copies of the last slice.
    splat: usize,
) Writer.Error!usize {
    const bounded: *BoundedWriter = @alignCast(@fieldParentPtr("writer", w));

    // A count that would overflow stays at the maximum, which is over each limit.
    var count: usize = data[data.len - 1].len *| splat;
    for (data[0 .. data.len - 1]) |bytes| count +|= bytes.len;
    if (bounded.truncated) return count;

    const room = bounded.size_max.bytes - w.end;
    if (count <= room) {
        try bounded.reserve(count);
        copy(w, data, splat, count);
        return count;
    }
    switch (bounded.on_full) {
        .fail => return bounded.fail(error.LimitExceeded),
        .truncate => {
            // `room` is less than `count`, so it fits in a `usize`.
            const part: usize = @intCast(room);
            try bounded.reserve(part);
            copy(w, data, splat, part);
            bounded.truncate();
            return count;
        },
    }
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
