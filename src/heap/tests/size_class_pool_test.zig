const std = @import("std");
const SizeClassPool = @import("../SizeClassPool.zig").SizeClassPool;

const testing = std.testing;
const Pool = SizeClassPool(&.{ 1, 64 });

test "a destroyed block serves the next request of its class" {
    var buffer: [512]u8 = undefined;
    var pool: Pool = .init(&buffer);

    const small = try pool.create(1);
    const large = try pool.create(2);
    try testing.expectEqual(2, large.len);
    try testing.expectEqual(2, pool.liveCount());

    const address = large.ptr;
    pool.destroy(large);
    try testing.expectEqual(address, (try pool.create(64)).ptr);
    pool.destroy(small);
    try testing.expectEqual(1, pool.liveCount());
}

test "a full buffer and a large size are errors" {
    var buffer: [256]u8 = undefined;
    var pool: Pool = .init(&buffer);
    try testing.expectError(error.OutOfMemory, pool.create(Pool.size_max + 1));

    var blocks_count: usize = 0;
    var last: []align(16) u8 = undefined;
    for (0..buffer.len) |_| {
        last = pool.create(64) catch break;
        @memset(last, 1);
        blocks_count += 1;
    }
    try testing.expect(blocks_count >= 3);
    try testing.expectError(error.OutOfMemory, pool.create(64));
    try testing.expectEqual(blocks_count, pool.liveCount());

    pool.destroy(last);
    try testing.expectEqual(last.ptr, (try pool.create(64)).ptr);

    pool.reset();
    try testing.expectEqual(0, pool.liveCount());
    _ = try pool.create(64);
}
