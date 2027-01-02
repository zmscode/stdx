//! An allocator that counts allocations and the memory in use, and can set a
//! limit on it.
//!
//! ```zig
//! var counting: stdx.heap.CountingAllocator = .initLimit(gpa, 64 * 1024 * 1024);
//! try parseRequest(counting.allocator());
//! std.log.info("peak: {d} bytes", .{counting.peakSize()});
//! ```

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

// docs:context var parseRequest: *const fn (std.mem.Allocator) anyerror!void = undefined;
// docs:context var handleRequest: *const fn (std.mem.Allocator) anyerror!void = undefined;
// docs:context var parse: *const fn (std.mem.Allocator, []const u8) anyerror!void = undefined;
// docs:context var counting: stdx.heap.CountingAllocator = undefined;
// docs:context var text: []const u8 = undefined;
// docs:context var runs: usize = undefined;

/// The counter, which is this file.
const CountingAllocator = @This();

/// Gives and takes back the memory.
child: Allocator,
/// The most bytes that can be live at one time.
size_max: usize,
/// Read it with `liveSize`.
live: std.atomic.Value(usize),
/// Read it with `peakSize`.
peak: std.atomic.Value(usize),
/// Read it with `refusedCount`.
refused: std.atomic.Value(usize),
/// Read it with `allocationCount`.
allocations: std.atomic.Value(usize),

/// A counter on top of `child`, with no limit.
///
/// It is as safe for threads as `child`. It counts the sizes that callers ask
/// for, and not the overhead of `child`.
///
/// ```zig
/// var counting: stdx.heap.CountingAllocator = .init(gpa);
/// ```
pub fn init(
    /// Gives and takes back the memory.
    child: Allocator,
) CountingAllocator {
    return .initLimit(child, std.math.maxInt(usize));
}

/// As `init`, but a request that takes the live bytes above `size_max` fails
/// with `error.OutOfMemory`.
///
/// ```zig
/// var budget: stdx.heap.CountingAllocator = .initLimit(gpa, 1024 * 1024);
/// ```
pub fn initLimit(
    /// Gives and takes back the memory.
    child: Allocator,
    /// The most live bytes. 0 refuses all requests.
    size_max: usize,
) CountingAllocator {
    return .{
        .child = child,
        .size_max = size_max,
        .live = .init(0),
        .peak = .init(0),
        .refused = .init(0),
        .allocations = .init(0),
    };
}

/// The `std.mem.Allocator`. Do not move the `CountingAllocator` while code has it.
///
/// ```zig
/// const counted = counting.allocator();
/// ```
pub fn allocator(
    /// The counter.
    counting: *CountingAllocator,
) Allocator {
    return .{
        .ptr = counting,
        .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free },
    };
}

/// The bytes that are allocated and not freed. A value above 0 after all `free`
/// calls shows a leak.
///
/// ```zig
/// std.debug.assert(counting.liveSize() == 0);
/// ```
pub fn liveSize(
    /// The counter.
    counting: *const CountingAllocator,
) usize {
    return counting.live.load(.monotonic);
}

/// The largest number of live bytes since `init` or `resetPeak`.
///
/// With many threads, the value can include the bytes of a request that then
/// fails, and it can miss a maximum that lasts a very short time.
///
/// ```zig
/// const peak = counting.peakSize();
/// ```
pub fn peakSize(
    /// The counter.
    counting: *const CountingAllocator,
) usize {
    return counting.peak.load(.monotonic);
}

/// The number of allocations that the limit or the child refused. A refused
/// `resize` or `remap` is not in the number.
///
/// ```zig
/// if (counting.refusedCount() > 0) std.log.warn("out of budget", .{});
/// ```
pub fn refusedCount(
    /// The counter.
    counting: *const CountingAllocator,
) usize {
    return counting.refused.load(.monotonic);
}

/// The number of allocations that succeeded since `init`. It never goes down.
///
/// A change of size by `resize` or `remap` is not an allocation. A `realloc`
/// that moves the memory with a new allocation is one.
///
/// ```zig
/// const before = counting.allocationCount();
/// for (0..runs) |_| try parse(counting.allocator(), text);
/// const per_run = (counting.allocationCount() - before) / runs;
/// ```
pub fn allocationCount(
    /// The counter.
    counting: *const CountingAllocator,
) usize {
    return counting.allocations.load(.monotonic);
}

/// Sets the peak to the live bytes, to measure the next part of a program.
///
/// ```zig
/// counting.resetPeak();
/// try handleRequest(counting.allocator());
/// const request_peak = counting.peakSize();
/// ```
pub fn resetPeak(
    /// The counter.
    counting: *CountingAllocator,
) void {
    counting.peak.store(counting.liveSize(), .monotonic);
}

/// Adds `size` to the live bytes, or returns false when the limit does not
/// permit it.
fn reserve(
    /// The counter.
    counting: *CountingAllocator,
    /// The number of bytes to add.
    size: usize,
) bool {
    var live = counting.liveSize();
    // Each turn follows a change by a different thread, or a spurious failure.
    while (size <= counting.size_max - live) {
        live = counting.live.cmpxchgWeak(live, live + size, .monotonic, .monotonic) orelse
            return true;
    }
    return false;
}

/// Takes `size` from the live bytes. A safe build stops when `size` is above them.
fn release(
    /// The counter.
    counting: *CountingAllocator,
    /// The number of bytes to remove.
    size: usize,
) void {
    const before = counting.live.fetchSub(size, .monotonic);
    assert(before >= size);
}

/// Raises the peak to the live bytes, when they are above it.
fn updatePeak(
    /// The counter.
    counting: *CountingAllocator,
) void {
    _ = counting.peak.fetchMax(counting.liveSize(), .monotonic);
}

/// The `alloc` of the allocator. It returns null when the limit or `child` refuses,
/// and counts the refusal.
fn alloc(
    /// The `CountingAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The number of bytes.
    len: usize,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) ?[*]u8 {
    const counting: *CountingAllocator = @ptrCast(@alignCast(context));
    if (counting.reserve(len)) {
        if (counting.child.rawAlloc(len, alignment, return_address)) |memory| {
            counting.updatePeak();
            _ = counting.allocations.fetchAdd(1, .monotonic);
            return memory;
        }
        counting.release(len);
    }
    _ = counting.refused.fetchAdd(1, .monotonic);
    return null;
}

/// The `resize` of the allocator. It returns false when the limit or `child`
/// refuses. Then the figures do not change.
fn resize(
    /// The `CountingAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The allocation to change.
    memory: []u8,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The new number of bytes.
    new_len: usize,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) bool {
    const counting: *CountingAllocator = @ptrCast(@alignCast(context));
    const growth = new_len -| memory.len;
    if (!counting.reserve(growth)) return false;
    if (!counting.child.rawResize(memory, alignment, new_len, return_address)) {
        counting.release(growth);
        return false;
    }
    counting.release(memory.len -| new_len);
    counting.updatePeak();
    return true;
}

/// The `remap` of the allocator. It returns null when the limit or `child`
/// refuses. Then the figures do not change.
fn remap(
    /// The `CountingAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The allocation to change.
    memory: []u8,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The new number of bytes.
    new_len: usize,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) ?[*]u8 {
    const counting: *CountingAllocator = @ptrCast(@alignCast(context));
    const growth = new_len -| memory.len;
    if (!counting.reserve(growth)) return null;
    const moved = counting.child.rawRemap(memory, alignment, new_len, return_address) orelse {
        counting.release(growth);
        return null;
    };
    counting.release(memory.len -| new_len);
    counting.updatePeak();
    return moved;
}

/// The `free` of the allocator.
fn free(
    /// The `CountingAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The allocation to free.
    memory: []u8,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) void {
    const counting: *CountingAllocator = @ptrCast(@alignCast(context));
    counting.child.rawFree(memory, alignment, return_address);
    counting.release(memory.len);
}
