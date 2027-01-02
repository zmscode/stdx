//! An allocator for tests that stops the program at a use of freed memory.
//! `stdx.testing.GuardAllocator` is its public name.
//!
//! ```zig
//! var guard: stdx.testing.GuardAllocator = try .init(.{});
//! defer std.testing.expectEqual(.ok, guard.deinit()) catch @panic("leak");
//!
//! try runTheCodeUnderTest(guard.allocator());
//! ```

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const posix = std.posix;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

// docs:context var guard: GuardAllocator = undefined;
// docs:context var runTheCodeUnderTest: *const fn (std.mem.Allocator) anyerror!void = undefined;

/// Each allocation gets its own pages, and one more page after them that no code
/// can use. A small allocation ends where that page starts.
///
/// `free` removes all access to the pages, gives their memory back and keeps the
/// addresses. Thus these stop the program at the bad line:
///
/// - a read or a write of freed memory
/// - a second `free` through `std.mem.Allocator.free` in a safe build
/// - a pointer into a list that grew, because memory never grows in place
/// - a read or a write past the end, except in the gap that an alignment needs
///
/// In an unsafe build, a second `free` is silent and makes `liveCount` wrong.
///
/// It does not find a use of memory after an arena reset, of a local after its
/// function returned, or of memory with no value.
///
/// It is for tests on macOS and Linux, and does not compile for other systems.
/// Each allocation uses at least two pages of addresses. Threads can share it.
/// Do not move it while code has its allocator.
///
/// ```zig
/// var guard: stdx.testing.GuardAllocator = try .init(.{});
/// ```
pub const GuardAllocator = @This();

/// The limits of one `GuardAllocator`.
///
/// ```zig
/// const options: stdx.testing.GuardAllocator.Options = .{ .allocation_count_max = 100 };
/// ```
pub const Options = struct {
    /// The most allocations in the life of the allocator, freed ones included.
    /// Above 0. Linux limits the mappings of a process (`vm.max_map_count`).
    allocation_count_max: usize = 10_000,
};

/// The pages of one allocation, with the page after them.
const Region = []align(std.heap.page_size_min) u8;

/// One entry for each allocation, for `deinit`. An entry is empty until the
/// system gives the pages.
regions: []?Region,
/// The number of entries that were taken. It can pass the length of `regions`.
taken: std.atomic.Value(usize),
/// Read it with `liveCount`.
live: std.atomic.Value(usize),

/// A guard with no allocations. Call `deinit` at the end.
///
/// ```zig
/// var guard: stdx.testing.GuardAllocator = try .init(.{ .allocation_count_max = 100 });
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: no memory for the list of allocations.
pub fn init(
    /// The limits. `.{}` gives the defaults.
    options: Options,
) Allocator.Error!GuardAllocator {
    if (comptime !(builtin.os.tag == .linux or builtin.os.tag.isDarwin())) {
        @compileError("GuardAllocator supports macOS and Linux only");
    }
    assert(options.allocation_count_max > 0);

    const regions = try std.heap.page_allocator.alloc(?Region, options.allocation_count_max);
    @memset(regions, null);

    return .{ .regions = regions, .taken = .init(0), .live = .init(0) };
}

/// Gives all addresses back to the system. It returns `.leak` when an allocation
/// was not freed.
///
/// A pointer to freed memory is not safe to check after this call, because the
/// system can use its address again.
///
/// ```zig
/// try std.testing.expectEqual(.ok, guard.deinit());
/// ```
pub fn deinit(
    /// The guard.
    guard: *GuardAllocator,
) std.heap.Check {
    const result: std.heap.Check = if (guard.liveCount() == 0) .ok else .leak;

    const used = @min(guard.taken.load(.monotonic), guard.regions.len);
    for (guard.regions[0..used]) |entry| {
        if (entry) |region| posix.munmap(region);
    }
    std.heap.page_allocator.free(guard.regions);
    guard.* = undefined;

    return result;
}

/// The `std.mem.Allocator`. A request gets `error.OutOfMemory` above
/// `allocation_count_max`, or with an alignment above the page size. It also
/// gets it when the system gives no pages.
///
/// ```zig
/// const gpa = guard.allocator();
/// ```
pub fn allocator(
    /// The guard.
    guard: *GuardAllocator,
) Allocator {
    return .{
        .ptr = guard,
        .vtable = &.{
            .alloc = alloc,
            .resize = Allocator.noResize,
            .remap = Allocator.noRemap,
            .free = free,
        },
    };
}

/// The number of allocations that are not freed.
///
/// ```zig
/// try std.testing.expectEqual(0, guard.liveCount());
/// ```
pub fn liveCount(
    /// The guard.
    guard: *const GuardAllocator,
) usize {
    return guard.live.load(.monotonic);
}

/// Replaces `pages` with new pages that no code can use. The old memory goes
/// back to the system, and the addresses stay taken.
fn block(
    /// Whole pages of one region.
    pages: Region,
) bool {
    _ = posix.mmap(
        pages.ptr,
        pages.len,
        .{},
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .FIXED = true },
        -1,
        0,
    ) catch return false;

    return true;
}

/// The `alloc` of the vtable. Returns null when it cannot give the memory.
fn alloc(
    /// The guard.
    context: *anyopaque,
    /// The number of bytes.
    len: usize,
    /// The alignment of the result.
    alignment: Alignment,
    /// The return address of the caller, which is not used.
    _: usize,
) ?[*]u8 {
    const guard: *GuardAllocator = @ptrCast(@alignCast(context));
    const page_size = std.heap.pageSize();
    const align_bytes = alignment.toByteUnits();
    if (align_bytes > page_size or len > std.math.maxInt(usize) / 2) return null;

    const entry_index = guard.taken.fetchAdd(1, .monotonic);
    if (entry_index >= guard.regions.len) return null;

    const data_size = std.mem.alignForward(usize, len, page_size);
    const region = posix.mmap(
        null,
        data_size + page_size,
        .{ .READ = true, .WRITE = true },
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true },
        -1,
        0,
    ) catch return null;

    if (!block(@alignCast(region[data_size..]))) {
        posix.munmap(region);
        return null;
    }
    guard.regions[entry_index] = region;
    _ = guard.live.fetchAdd(1, .monotonic);

    // As near to the blocked page as the alignment permits.
    return region.ptr + std.mem.alignBackward(usize, data_size - len, align_bytes);
}

/// The `free` of the vtable.
fn free(
    /// The guard.
    context: *anyopaque,
    /// An allocation of this guard.
    memory: []u8,
    /// The alignment, which is not used.
    _: Alignment,
    /// The return address of the caller, which is not used.
    _: usize,
) void {
    const guard: *GuardAllocator = @ptrCast(@alignCast(context));
    const page_size = std.heap.pageSize();

    // The memory starts in the first page of its region.
    const base = std.mem.alignBackward(usize, @intFromPtr(memory.ptr), page_size);
    const end = std.mem.alignForward(usize, @intFromPtr(memory.ptr) + memory.len, page_size);
    const region_ptr: [*]align(std.heap.page_size_min) u8 = @ptrFromInt(base);

    // A failure would let a use of freed memory pass without a sign.
    if (!block(region_ptr[0 .. end - base])) @panic("GuardAllocator cannot block freed memory");

    const before = guard.live.fetchSub(1, .monotonic);
    assert(before > 0);
}
