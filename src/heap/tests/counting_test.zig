const std = @import("std");
const CountingAllocator = @import("../CountingAllocator.zig");

const testing = std.testing;

test "live and peak bytes follow each call" {
    var counting: CountingAllocator = .init(testing.allocator);
    const gpa = counting.allocator();

    const first = try gpa.alloc(u8, 100);
    var second = try gpa.alloc(u8, 50);
    try testing.expectEqual(150, counting.liveSize());
    gpa.free(first);
    second = try gpa.realloc(second, 80);
    try testing.expectEqual(80, counting.liveSize());
    try testing.expectEqual(150, counting.peakSize());

    counting.resetPeak();
    try testing.expectEqual(80, counting.peakSize());
    second = try gpa.realloc(second, 10);
    gpa.free(second);
    try testing.expectEqual(0, counting.liveSize());
    try testing.expectEqual(0, counting.refusedCount());
}

test "the limit refuses a request and a growth" {
    var counting: CountingAllocator = .initLimit(testing.allocator, 64);
    const gpa = counting.allocator();

    const memory = try gpa.alloc(u8, 64);
    defer gpa.free(memory);

    try testing.expectError(error.OutOfMemory, gpa.alloc(u8, 1));
    try testing.expect(!gpa.resize(memory, 65));
    try testing.expectEqual(null, gpa.remap(memory, 65));
    try testing.expectEqual(64, counting.liveSize());
    try testing.expectEqual(1, counting.refusedCount());
}

test "allocations are counted, and changes of size and failures are not" {
    // The last allocation of a fixed buffer changes its size in place.
    var buffer: [256]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    var counting: CountingAllocator = .initLimit(fixed.allocator(), 64);
    const gpa = counting.allocator();

    const memory = try gpa.alloc(u8, 32);
    try testing.expect(gpa.resize(memory, 16));
    try testing.expectError(error.OutOfMemory, gpa.alloc(u8, 64));
    gpa.free(memory[0..16]);
    gpa.destroy(try gpa.create(u64));

    try testing.expectEqual(2, counting.allocationCount());
}

test "a failure of the child does not change the live bytes" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 0 });
    var counting: CountingAllocator = .init(failing.allocator());

    try testing.expectError(error.OutOfMemory, counting.allocator().alloc(u8, 8));
    try testing.expectEqual(0, counting.liveSize());
    try testing.expectEqual(0, counting.peakSize());
}

test "it obeys the rules of an allocator" {
    var counting: CountingAllocator = .init(testing.allocator);

    try std.heap.testAllocator(counting.allocator());
    try testing.expectEqual(0, counting.liveSize());
}
