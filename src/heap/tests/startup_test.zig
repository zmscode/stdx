const std = @import("std");
const StartupAllocator = @import("../StartupAllocator.zig");

const testing = std.testing;

test "requests fail after lock, and free works after unlock" {
    var startup: StartupAllocator = .init(testing.allocator);
    const gpa = startup.allocator();

    var memory = try gpa.alloc(u8, 8);
    startup.lock();
    try testing.expectError(error.OutOfMemory, gpa.alloc(u8, 1));
    try testing.expect(!gpa.resize(memory, 4));
    try testing.expectEqual(null, gpa.remap(memory, 16));
    try testing.expectError(error.OutOfMemory, gpa.realloc(memory, 16));
    try testing.expectEqual(2, startup.refusedCount());

    startup.unlock();
    try testing.expectError(error.OutOfMemory, gpa.alloc(u8, 1));
    gpa.free(memory);
    memory = undefined;
}

test "an open allocator works as its child" {
    var startup: StartupAllocator = .init(testing.allocator);

    try std.heap.testAllocator(startup.allocator());
}
