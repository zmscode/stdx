//! An arena for one thread, which does not use atomic operations.
//!
//! Adapted from `Bump` of baskingspot/stdx. See THIRD_PARTY.md.
//!
//! ```zig
//! var arena: stdx.heap.BumpArenaAllocator = .init(gpa);
//! defer arena.deinit();
//!
//! for (lines) |line| {
//!     defer arena.reset(.retain_capacity);
//!     try parse(arena.allocator(), line);
//! }
//! ```

const std = @import("std");
const assert = std.debug.assert;
const mem = std.mem;
const Allocator = mem.Allocator;
const Alignment = mem.Alignment;

const BumpArenaAllocator = @This();

/// The sizes of the chunks that the arena gets from its child.
pub const Options = struct {
    /// The bytes of the first chunk. Each next chunk is two times larger.
    chunk_size_min: usize = 64 * 1024,
    /// The limit of that growth. A larger request gets a chunk of its own size.
    chunk_size_max: usize = 4 * 1024 * 1024,
};

/// What `reset` does with the chunks.
pub const ResetMode = enum {
    /// Give all chunks back to the child.
    free_all,
    /// Keep the chunks for the next allocations.
    retain_capacity,
};

/// The start of each chunk. The bytes for allocations follow it.
const Chunk = struct {
    next: ?*Chunk,
    used: usize,
    capacity: usize,

    fn bytes(chunk: *Chunk) [*]u8 {
        return @as([*]u8, @ptrCast(chunk)) + @sizeOf(Chunk);
    }
};

/// Gives the chunks.
child: Allocator,
/// Set by `init` or `initOptions`.
options: Options,
/// The first chunk of the list.
first: ?*Chunk,
/// The chunk of the last allocation.
current: ?*Chunk,

/// An empty arena with the default chunk sizes. It does not allocate.
///
/// One thread at a time can use it. `std.heap.ArenaAllocator` is thread-safe.
///
/// ```zig
/// var arena: stdx.heap.BumpArenaAllocator = .init(gpa);
/// defer arena.deinit();
/// ```
pub fn init(
    /// Gives the chunks.
    child: Allocator,
) BumpArenaAllocator {
    return .initOptions(child, .{});
}

/// As `init`, with your chunk sizes.
///
/// ```zig
/// var arena: stdx.heap.BumpArenaAllocator = .initOptions(gpa, .{ .chunk_size_min = 1024 });
/// ```
pub fn initOptions(
    /// Gives the chunks.
    child: Allocator,
    /// `chunk_size_min` is above 0 and not above `chunk_size_max`.
    options: Options,
) BumpArenaAllocator {
    assert(options.chunk_size_min > 0);
    assert(options.chunk_size_min <= options.chunk_size_max);

    return .{ .child = child, .options = options, .first = null, .current = null };
}

/// Frees all chunks.
///
/// ```zig
/// defer arena.deinit();
/// ```
pub fn deinit(
    /// The arena.
    arena: *BumpArenaAllocator,
) void {
    arena.freeChunks();
    arena.* = undefined;
}

/// The `std.mem.Allocator`. A `free` does nothing. Do not move the arena while
/// code has the allocator.
///
/// ```zig
/// const scratch = arena.allocator();
/// ```
pub fn allocator(
    /// The arena.
    arena: *BumpArenaAllocator,
) Allocator {
    return .{
        .ptr = arena,
        .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free },
    };
}

/// Makes all allocations invalid, and the arena empty.
///
/// ```zig
/// arena.reset(.retain_capacity);
/// ```
pub fn reset(
    /// The arena.
    arena: *BumpArenaAllocator,
    mode: ResetMode,
) void {
    switch (mode) {
        .free_all => {
            arena.freeChunks();
            arena.first = null;
        },
        .retain_capacity => {
            var next = arena.first;
            // The list is as long as the number of chunks.
            while (next) |chunk| : (next = chunk.next) chunk.used = 0;
        },
    }
    arena.current = arena.first;
}

fn alloc(context: *anyopaque, len: usize, alignment: Alignment, _: usize) ?[*]u8 {
    const arena: *BumpArenaAllocator = @ptrCast(@alignCast(context));
    const align_bytes = alignment.toByteUnits();
    // The most bytes that the request can need, with its alignment.
    const needed = std.math.add(usize, len, align_bytes - 1) catch return null;
    const chunk = arena.chunkFor(needed) orelse return null;

    const base = @intFromPtr(chunk.bytes());
    const start = mem.alignForward(usize, base + chunk.used, align_bytes) - base;
    assert(start + len <= chunk.capacity);
    chunk.used = start + len;

    return chunk.bytes() + start;
}

/// Changes the length of the last allocation in place.
fn resize(context: *anyopaque, memory: []u8, _: Alignment, new_len: usize, _: usize) bool {
    const arena: *BumpArenaAllocator = @ptrCast(@alignCast(context));
    const chunk = arena.current orelse return false;

    const base = @intFromPtr(chunk.bytes());
    const address = @intFromPtr(memory.ptr);
    if (address < base) return false;

    const start = address - base;
    if (start > chunk.used or start + memory.len != chunk.used) return false;
    if (new_len > chunk.capacity - start) return false;

    chunk.used = start + new_len;
    return true;
}

fn remap(
    context: *anyopaque,
    memory: []u8,
    alignment: Alignment,
    new_len: usize,
    return_address: usize,
) ?[*]u8 {
    return if (resize(context, memory, alignment, new_len, return_address)) memory.ptr else null;
}

fn free(_: *anyopaque, _: []u8, _: Alignment, _: usize) void {}

/// A chunk with `needed` free bytes: the current one, a later one, or a new one.
fn chunkFor(arena: *BumpArenaAllocator, needed: usize) ?*Chunk {
    var next = arena.current;
    while (next) |chunk| : (next = chunk.next) {
        if (chunk.capacity - chunk.used >= needed) {
            arena.current = chunk;
            return chunk;
        }
    }
    return arena.addChunk(needed);
}

/// Puts a new chunk after the current one.
fn addChunk(arena: *BumpArenaAllocator, needed: usize) ?*Chunk {
    const grown = if (arena.current) |chunk|
        @min(chunk.capacity *| 2, arena.options.chunk_size_max)
    else
        arena.options.chunk_size_min;
    const capacity = @max(grown, needed);
    const total = std.math.add(usize, @sizeOf(Chunk), capacity) catch return null;
    const memory = arena.child.alignedAlloc(u8, .of(Chunk), total) catch return null;

    const chunk: *Chunk = @ptrCast(memory.ptr);
    chunk.* = .{ .next = null, .used = 0, .capacity = capacity };
    if (arena.current) |current| {
        chunk.next = current.next;
        current.next = chunk;
    } else {
        arena.first = chunk;
    }
    arena.current = chunk;

    return chunk;
}

fn freeChunks(arena: *BumpArenaAllocator) void {
    var next = arena.first;
    while (next) |chunk| {
        next = chunk.next;
        const start: [*]align(@alignOf(Chunk)) u8 = @ptrCast(chunk);
        arena.child.free(start[0 .. @sizeOf(Chunk) + chunk.capacity]);
    }
}
