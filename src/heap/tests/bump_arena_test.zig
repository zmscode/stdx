const std = @import("std");
const BumpArenaAllocator = @import("../BumpArenaAllocator.zig");

const testing = std.testing;

test "it obeys the rules of an allocator" {
    var arena: BumpArenaAllocator = .initOptions(testing.allocator, .{ .chunk_size_min = 64 });
    defer arena.deinit();
    const gpa = arena.allocator();

    try std.heap.testAllocator(gpa);
    try std.heap.testAllocatorAligned(gpa);
    try std.heap.testAllocatorLargeAlignment(gpa);
    try std.heap.testAllocatorAlignedShrink(gpa);
}

test "only the last allocation changes size in place" {
    var arena: BumpArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const first = try gpa.alloc(u8, 8);
    const last = try gpa.alloc(u8, 8);
    try testing.expect(!gpa.resize(first, 16));
    try testing.expect(gpa.resize(last, 16));
    try testing.expect(!gpa.resize(last.ptr[0..16], 1 << 30));
}

test "reset keeps the chunks or frees them" {
    var child: testing.FailingAllocator = .init(testing.allocator, .{});
    var arena: BumpArenaAllocator = .initOptions(child.allocator(), .{
        .chunk_size_min = 64,
        .chunk_size_max = 128,
    });
    defer arena.deinit();
    const gpa = arena.allocator();

    const first = try gpa.create(u64);
    for (0..50) |_| _ = try gpa.create(u64);
    _ = try gpa.alloc(u8, 1000);
    const chunk_count = child.allocations;

    arena.reset(.retain_capacity);
    try testing.expectEqual(first, try gpa.create(u64));
    for (0..50) |_| _ = try gpa.create(u64);
    _ = try gpa.alloc(u8, 1000);
    try testing.expectEqual(chunk_count, child.allocations);

    arena.reset(.free_all);
    try testing.expectEqual(child.allocated_bytes, child.freed_bytes);
    _ = try gpa.create(u64);
}

test "a failure of the child is OutOfMemory" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 0 });
    var arena: BumpArenaAllocator = .init(failing.allocator());
    defer arena.deinit();

    try testing.expectError(error.OutOfMemory, arena.allocator().create(u64));
}
