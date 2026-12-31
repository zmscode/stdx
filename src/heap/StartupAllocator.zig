//! An allocator that refuses new memory after the startup of a program.
//!
//! ```zig
//! var startup: stdx.heap.StartupAllocator = .init(std.heap.page_allocator);
//! var server: Server = try .init(startup.allocator());
//! defer server.deinit();
//!
//! startup.lock();
//! defer startup.unlock();
//! try server.run();
//! ```

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

const StartupAllocator = @This();

/// What the allocator permits now.
pub const State = enum {
    /// All requests go to the child. This is the start.
    open,
    /// Requests for memory fail, and a `free` is a bug.
    locked,
    /// Only `free` is permitted, for the end of the program.
    closing,
};

/// Gives and takes back the memory.
child: Allocator,
/// Change it with `lock` and `unlock` only.
state: State,
/// The number of refused allocations. Read it with `refusedCount`.
refused: std.atomic.Value(usize),

/// An open allocator on top of `child`.
///
/// It is as safe for threads as `child`. Call `lock` and `unlock` while no
/// other thread uses the allocator, for example before you start the threads.
///
/// ```zig
/// var startup: stdx.heap.StartupAllocator = .init(std.heap.page_allocator);
/// ```
pub fn init(
    /// Gives and takes back the memory.
    child: Allocator,
) StartupAllocator {
    return .{ .child = child, .state = .open, .refused = .init(0) };
}

/// The `std.mem.Allocator`. Do not move the `StartupAllocator` while code has it.
///
/// ```zig
/// const gpa = startup.allocator();
/// ```
pub fn allocator(
    /// The wrapper.
    startup: *StartupAllocator,
) Allocator {
    return .{
        .ptr = startup,
        .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free },
    };
}

/// Ends the startup. From now on, each request for memory fails with
/// `error.OutOfMemory`. The state must be `open`.
///
/// A `free` in this state stops a safe build: a program that frees memory is
/// likely to need it again.
///
/// ```zig
/// startup.lock();
/// ```
pub fn lock(
    /// The wrapper.
    startup: *StartupAllocator,
) void {
    assert(startup.state == .open);
    startup.state = .locked;
}

/// Starts the end of the program: `free` is permitted again, and allocation is
/// not. The state must be `locked`.
///
/// ```zig
/// startup.lock();
/// defer startup.unlock();
/// ```
pub fn unlock(
    /// The wrapper.
    startup: *StartupAllocator,
) void {
    assert(startup.state == .locked);
    startup.state = .closing;
}

/// The number of allocations that failed because the allocator was not open. A
/// value above 0 shows that some code allocates too late.
///
/// ```zig
/// if (startup.refusedCount() > 0) std.log.warn("late allocation", .{});
/// ```
pub fn refusedCount(
    /// The wrapper.
    startup: *const StartupAllocator,
) usize {
    return startup.refused.load(.monotonic);
}

fn alloc(context: *anyopaque, len: usize, alignment: Alignment, return_address: usize) ?[*]u8 {
    const startup: *StartupAllocator = @ptrCast(@alignCast(context));
    if (startup.state != .open) {
        _ = startup.refused.fetchAdd(1, .monotonic);
        return null;
    }
    return startup.child.rawAlloc(len, alignment, return_address);
}

fn resize(
    context: *anyopaque,
    memory: []u8,
    alignment: Alignment,
    new_len: usize,
    return_address: usize,
) bool {
    const startup: *StartupAllocator = @ptrCast(@alignCast(context));
    if (startup.state != .open) return false;
    return startup.child.rawResize(memory, alignment, new_len, return_address);
}

fn remap(
    context: *anyopaque,
    memory: []u8,
    alignment: Alignment,
    new_len: usize,
    return_address: usize,
) ?[*]u8 {
    const startup: *StartupAllocator = @ptrCast(@alignCast(context));
    if (startup.state != .open) return null;
    return startup.child.rawRemap(memory, alignment, new_len, return_address);
}

fn free(context: *anyopaque, memory: []u8, alignment: Alignment, return_address: usize) void {
    const startup: *StartupAllocator = @ptrCast(@alignCast(context));
    assert(startup.state != .locked);
    startup.child.rawFree(memory, alignment, return_address);
}
