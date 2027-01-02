//! The byte kernels of `stdx.mem.copy`, `move` and `set`.
//!
//! A short range uses loads and stores that overlap, so that no loop is
//! necessary. A long range uses a loop with stores that are aligned. On AArch64
//! with NEON, a fill or a forward copy of 128 KiB or more uses stores that keep
//! the bytes out of the cache. A backward copy does not.
//!
//! The idea to have our own kernels comes from baskingspot/fastmem. The code is
//! not from it.
//!
//! Measured on an Apple M6 with Zig 0.17.1, `ReleaseFast` and random lengths,
//! against `@memcpy`, `@memmove` and `@memset`. Those gave the times of the
//! macOS C library.
//!
//! - 0 to 64 bytes: 2 to 4 times as fast, because no function is called.
//! - 65 to 512 bytes: 10% to 25% slower. Fills of 129 to 512 bytes are 8% slower.
//! - 513 bytes to 64 KiB, and 1 MiB or more: equal, within 7%.
//! - 128 KiB to 512 KiB: copies are up to 8% slower, and fills 20% to 40%.
//!
//! No other machine was measured.

const std = @import("std");
const builtin = @import("builtin");

// docs:context const kernels = @import("bytes.zig");
// docs:context var dest: []u8 = undefined;
// docs:context var source: []const u8 = undefined;
// docs:context var buffer: []u8 = undefined;

/// The bytes of one load or store in a long loop. It is two vectors on a
/// machine with 16-byte vectors.
const lane = @max(32, std.simd.suggestVectorLength(u8) orelse 16);
/// The bytes of one turn of a long loop.
const step = 4 * lane;

/// AArch64 has a store that tells the CPU not to keep the bytes in its cache.
const has_streaming_store = builtin.cpu.arch == .aarch64 and builtin.cpu.has(.aarch64, .neon);
/// A fill of this length or more uses the streaming store.
const streaming_len = 128 * 1024;

/// Writes the `step` bytes of `block` with `stnp`. Only AArch64 compiles it.
inline fn streamingStore(
    /// The first byte to write. It gets `step` bytes.
    dest: [*]u8,
    /// The bytes to write.
    block: [step / 16]@Vector(16, u8),
) void {
    comptime var index = 0;
    inline while (index < block.len) : (index += 2) {
        asm volatile ("stnp %[first:q], %[second:q], [%[dest]]"
            :
            : [first] "w" (block[index]),
              [second] "w" (block[index + 1]),
              [dest] "r" (dest + index * 16),
            : .{ .memory = true });
    }
}

/// `len` bytes that one instruction can load or store.
fn Chunk(
    /// The number of bytes: a power of 2.
    comptime len: usize,
) type {
    return if (len < 16) @Int(.unsigned, len * 8) else @Vector(len, u8);
}

/// Reads `len` bytes from an address with any alignment.
inline fn load(
    /// The number of bytes, as `Chunk` takes.
    comptime len: usize,
    /// The first byte to read.
    source: [*]const u8,
) Chunk(len) {
    return @as(*align(1) const Chunk(len), @ptrCast(source)).*;
}

/// Writes `chunk` to an address with any alignment.
inline fn store(
    /// The number of bytes, as `Chunk` takes.
    comptime len: usize,
    /// The first byte to write.
    dest: [*]u8,
    /// The bytes to write.
    chunk: Chunk(len),
) void {
    @as(*align(1) Chunk(len), @ptrCast(dest)).* = chunk;
}

/// A chunk in which each byte is `byte`.
inline fn splat(
    /// The number of bytes, as `Chunk` takes.
    comptime len: usize,
    /// The value of each byte.
    byte: u8,
) Chunk(len) {
    if (len < 16) return @as(Chunk(len), byte) * (std.math.maxInt(Chunk(len)) / 0xff);

    return @splat(byte);
}

/// Copies `len` bytes, where `size <= len <= 2 * size`. It loads all of them
/// before it stores one, so the ranges can overlap.
inline fn copyPair(
    /// The bytes of one load or store: a power of 2, as `Chunk` takes.
    comptime size: usize,
    /// The first byte to write.
    dest: [*]u8,
    /// The first byte to read.
    source: [*]const u8,
    /// The number of bytes, from `size` to `2 * size`.
    len: usize,
) void {
    const head = load(size, source);
    const tail = load(size, source + len - size);

    store(size, dest, head);
    store(size, dest + len - size, tail);
}

/// `copyPair` for `2 * size <= len <= 4 * size`.
inline fn copyQuad(
    /// The bytes of one load or store: a power of 2, as `Chunk` takes.
    comptime size: usize,
    /// The first byte to write.
    dest: [*]u8,
    /// The first byte to read.
    source: [*]const u8,
    /// The number of bytes, from `2 * size` to `4 * size`.
    len: usize,
) void {
    const first = load(size, source);
    const second = load(size, source + size);
    const third = load(size, source + len - 2 * size);
    const last = load(size, source + len - size);

    store(size, dest, first);
    store(size, dest + size, second);
    store(size, dest + len - 2 * size, third);
    store(size, dest + len - size, last);
}

/// Copies `len` bytes. With `may_overlap` false, the ranges must not overlap.
/// It has no safety checks, so the caller must give valid ranges.
///
/// ```zig
/// kernels.copy(dest.ptr, source.ptr, source.len, false);
/// ```
pub inline fn copy(
    /// The first byte to write.
    dest: [*]u8,
    /// The first byte to read.
    source: [*]const u8,
    /// The number of bytes. 0 copies nothing.
    len: usize,
    /// Selects a copy that is correct when the ranges overlap.
    comptime may_overlap: bool,
) void {
    @setRuntimeSafety(false);

    if (len <= 16) {
        if (len >= 8) return copyPair(8, dest, source, len);
        if (len >= 4) return copyPair(4, dest, source, len);
        if (len == 0) return;

        // 1 to 3 bytes: the first, the middle and the last.
        const first = source[0];
        const middle = source[len / 2];
        const last = source[len - 1];
        dest[0] = first;
        dest[len / 2] = middle;
        dest[len - 1] = last;
        return;
    }
    if (len <= 32) return copyPair(16, dest, source, len);
    if (len <= 64) return copyQuad(16, dest, source, len);
    if (len <= 128) return copyQuad(32, dest, source, len);

    copyLong(dest, source, len, may_overlap);
}

/// Copies more than 64 bytes. It is not inline, so a call costs little code.
noinline fn copyLong(
    /// The first byte to write.
    dest: [*]u8,
    /// The first byte to read.
    source: [*]const u8,
    /// The number of bytes, more than 64.
    len: usize,
    /// Selects a copy that is correct when the ranges overlap.
    comptime may_overlap: bool,
) void {
    @setRuntimeSafety(false);
    // The compiler must not change a loop here into a call to `memcpy`.
    @disableIntrinsics();

    if (len <= step) return copyQuad(lane, dest, source, len);

    // `dest` starts in the source range. A loop from the start would write
    // over bytes before it reads them.
    if (may_overlap and @intFromPtr(dest) -% @intFromPtr(source) < len) {
        copyBackward(dest, source, len);
    } else {
        copyForward(dest, source, len);
    }
}

/// Copies more than `step` bytes from the start to the end.
inline fn copyForward(
    /// The first byte to write.
    dest: [*]u8,
    /// The first byte to read.
    source: [*]const u8,
    /// The number of bytes, more than `step`.
    len: usize,
) void {
    // Load the two ends first, because the loop can write over them.
    const head = load(lane, source);
    var tail: [4]Chunk(lane) = undefined;
    inline for (0..4) |index| tail[index] = load(lane, source + len - step + index * lane);

    // The first offset at which a store is aligned.
    var offset = lane - (@intFromPtr(dest) & (lane - 1));
    if (has_streaming_store and len >= streaming_len) {
        while (offset < len - step) : (offset += step) {
            var block: [step / 16]@Vector(16, u8) = undefined;
            inline for (&block, 0..) |*vector, index| vector.* = load(16, source + offset + index * 16);
            streamingStore(dest + offset, block);
        }
    } else while (offset < len - step) : (offset += step) {
        var block: [4]Chunk(lane) = undefined;
        inline for (0..4) |index| block[index] = load(lane, source + offset + index * lane);
        inline for (0..4) |index| store(lane, dest + offset + index * lane, block[index]);
    }

    store(lane, dest, head);
    inline for (0..4) |index| store(lane, dest + len - step + index * lane, tail[index]);
}

/// Copies more than `step` bytes from the end to the start.
inline fn copyBackward(
    /// The first byte to write.
    dest: [*]u8,
    /// The first byte to read.
    source: [*]const u8,
    /// The number of bytes, more than `step`.
    len: usize,
) void {
    var head: [4]Chunk(lane) = undefined;
    inline for (0..4) |index| head[index] = load(lane, source + index * lane);
    const tail = load(lane, source + len - lane);

    // The last offset at which a store ends on an aligned address.
    var end = len - (@intFromPtr(dest + len) & (lane - 1));
    while (end > step) {
        end -= step;

        var block: [4]Chunk(lane) = undefined;
        inline for (0..4) |index| block[index] = load(lane, source + end + index * lane);
        inline for (0..4) |index| store(lane, dest + end + index * lane, block[index]);
    }

    store(lane, dest + len - lane, tail);
    inline for (0..4) |index| store(lane, dest + index * lane, head[index]);
}

/// Writes `byte` to `len` bytes. It has no safety checks.
///
/// ```zig
/// kernels.set(buffer.ptr, 0, buffer.len);
/// ```
pub inline fn set(
    /// The first byte to write.
    dest: [*]u8,
    /// The value of each byte.
    byte: u8,
    /// The number of bytes. 0 writes nothing.
    len: usize,
) void {
    @setRuntimeSafety(false);

    if (len <= 16) {
        if (len >= 8) return setPair(8, dest, byte, len);
        if (len >= 4) return setPair(4, dest, byte, len);
        if (len == 0) return;

        dest[0] = byte;
        dest[len / 2] = byte;
        dest[len - 1] = byte;
        return;
    }
    if (len <= 32) return setPair(16, dest, byte, len);
    if (len <= 64) return setQuad(16, dest, byte, len);
    if (len <= 128) return setQuad(32, dest, byte, len);

    setLong(dest, byte, len);
}

/// Writes `len` bytes, where `size <= len <= 2 * size`.
inline fn setPair(
    /// The bytes of one load or store: a power of 2, as `Chunk` takes.
    comptime size: usize,
    /// The first byte to write.
    dest: [*]u8,
    /// The value of each byte.
    byte: u8,
    /// The number of bytes, from `size` to `2 * size`.
    len: usize,
) void {
    store(size, dest, splat(size, byte));
    store(size, dest + len - size, splat(size, byte));
}

/// Writes more than 64 bytes.
noinline fn setLong(
    /// The first byte to write.
    dest: [*]u8,
    /// The value of each byte.
    byte: u8,
    /// The number of bytes, more than 64.
    len: usize,
) void {
    @setRuntimeSafety(false);
    @disableIntrinsics();

    if (len <= step) return setQuad(lane, dest, byte, len);

    const chunk = splat(lane, byte);
    store(lane, dest, chunk);

    var offset = lane - (@intFromPtr(dest) & (lane - 1));
    if (has_streaming_store and len >= streaming_len) {
        while (offset < len - step) : (offset += step) {
            streamingStore(dest + offset, @splat(@splat(byte)));
        }
    } else while (offset < len - step) : (offset += step) {
        inline for (0..4) |index| store(lane, dest + offset + index * lane, chunk);
    }

    inline for (0..4) |index| store(lane, dest + len - step + index * lane, chunk);
}

/// Writes `len` bytes, where `2 * size <= len <= 4 * size`.
inline fn setQuad(
    /// The bytes of one load or store: a power of 2, as `Chunk` takes.
    comptime size: usize,
    /// The first byte to write.
    dest: [*]u8,
    /// The value of each byte.
    byte: u8,
    /// The number of bytes, from `2 * size` to `4 * size`.
    len: usize,
) void {
    setPair(size, dest, byte, 2 * size);
    setPair(size, dest + len - 2 * size, byte, 2 * size);
}
