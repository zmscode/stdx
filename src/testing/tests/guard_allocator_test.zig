const std = @import("std");
const builtin = @import("builtin");
const GuardAllocator = @import("../GuardAllocator.zig");

const testing = std.testing;
const is_supported = builtin.os.tag == .linux or builtin.os.tag.isDarwin();

// A test cannot continue after a use of freed memory, so these tests do not
// check that the program stops.

test "it obeys the rules of an allocator" {
    if (comptime !is_supported) return error.SkipZigTest;

    var guard: GuardAllocator = try .init(.{});
    const gpa = guard.allocator();

    try std.heap.testAllocator(gpa);
    try std.heap.testAllocatorAligned(gpa);
    try std.heap.testAllocatorAlignedShrink(gpa);
    try testing.expectEqual(.ok, guard.deinit());
}

test "an allocation ends at the blocked page and never grows in place" {
    if (comptime !is_supported) return error.SkipZigTest;

    var guard: GuardAllocator = try .init(.{});
    defer _ = guard.deinit();
    const gpa = guard.allocator();

    const memory = try gpa.alloc(u8, 10);
    defer gpa.free(memory);
    try testing.expectEqual(0, (@intFromPtr(memory.ptr) + memory.len) % std.heap.pageSize());
    try testing.expect(!gpa.resize(memory, 5));
    try testing.expectEqual(null, gpa.remap(memory, 20));

    const large = try gpa.alloc(u64, std.heap.pageSize());
    defer gpa.free(large);
    @memset(large, 1);
}

test "deinit finds a leak" {
    if (comptime !is_supported) return error.SkipZigTest;

    var guard: GuardAllocator = try .init(.{});
    _ = try guard.allocator().create(u64);

    try testing.expectEqual(1, guard.liveCount());
    try testing.expectEqual(.leak, guard.deinit());
}

test "the limit counts freed allocations" {
    if (comptime !is_supported) return error.SkipZigTest;

    var guard: GuardAllocator = try .init(.{ .allocation_count_max = 2 });
    const gpa = guard.allocator();

    gpa.destroy(try gpa.create(u8));
    gpa.destroy(try gpa.create(u8));
    try testing.expectError(error.OutOfMemory, gpa.create(u8));
    try testing.expectEqual(.ok, guard.deinit());
}
