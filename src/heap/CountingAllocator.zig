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
/// ```zig
/// const peak = counting.peakSize();
/// ```
pub fn peakSize(
    /// The counter.
    counting: *const CountingAllocator,
) usize {
    return counting.peak.load(.monotonic);
}

/// The number of allocations that the limit or the child refused.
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
fn reserve(counting: *CountingAllocator, size: usize) bool {
    var live = counting.liveSize();
    // Each turn follows a change by a different thread.
    while (size <= counting.size_max - live) {
        live = counting.live.cmpxchgWeak(live, live + size, .monotonic, .monotonic) orelse
            return true;
    }
    return false;
}

fn release(counting: *CountingAllocator, size: usize) void {
    const before = counting.live.fetchSub(size, .monotonic);
    assert(before >= size);
}

fn updatePeak(counting: *CountingAllocator) void {
    _ = counting.peak.fetchMax(counting.liveSize(), .monotonic);
}

fn alloc(context: *anyopaque, len: usize, alignment: Alignment, return_address: usize) ?[*]u8 {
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

fn resize(
    context: *anyopaque,
    memory: []u8,
    alignment: Alignment,
    new_len: usize,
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

fn remap(
    context: *anyopaque,
    memory: []u8,
    alignment: Alignment,
    new_len: usize,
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

fn free(context: *anyopaque, memory: []u8, alignment: Alignment, return_address: usize) void {
    const counting: *CountingAllocator = @ptrCast(@alignCast(context));
    counting.child.rawFree(memory, alignment, return_address);
    counting.release(memory.len);
}
