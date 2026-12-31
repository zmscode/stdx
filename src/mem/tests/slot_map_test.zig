const std = @import("std");
const mem = @import("../mem.zig");

const testing = std.testing;
const Map = mem.SlotMap(u32);

test "add, get and remove" {
    var slots: [2]Map.Slot = undefined;
    var map: Map = .init(&slots);

    const first = try map.add(10);
    const second = try map.add(20);

    try testing.expect(first != second);
    try testing.expectEqual(10, map.get(first).?.*);
    try testing.expectEqual(20, map.get(second).?.*);
    try testing.expectEqual(2, map.count());
    try testing.expectError(error.NoSpaceLeft, map.add(30));

    try testing.expectEqual(10, map.remove(first));
    try testing.expectEqual(null, map.get(first));
    try testing.expectEqual(null, map.remove(first));
    try testing.expectEqual(1, map.count());
}

test "an old handle does not find the new value of its slot" {
    var slots: [1]Map.Slot = undefined;
    var map: Map = .init(&slots);

    const old = try map.add(1);
    _ = map.remove(old);
    const new = try map.add(2);

    try testing.expectEqual(old.index, new.index);
    try testing.expectEqual(null, map.get(old));
    try testing.expectEqual(null, map.remove(old));
    try testing.expectEqual(2, map.get(new).?.*);
}

test "handles that add did not return find nothing" {
    var slots: [2]Map.Slot = undefined;
    var map: Map = .init(&slots);

    try testing.expectEqual(null, map.get(.none));
    try testing.expectEqual(null, map.get(.{ .index = 1, .generation = 1 }));
    try testing.expectEqual(null, map.get(.{ .index = 9, .generation = 1 }));

    const handle = try map.add(1);
    _ = map.remove(handle);

    // The generation of the free slot.
    try testing.expectEqual(null, map.get(.{ .index = 0, .generation = 2 }));
}

test "a pointer stays valid when other values are added and removed" {
    var slots: [3]Map.Slot = undefined;
    var map: Map = .init(&slots);

    const kept = try map.add(1);
    const pointer = map.get(kept).?;
    const other = try map.add(2);
    _ = map.remove(other);
    _ = try map.add(3);
    _ = try map.add(4);

    try testing.expectEqual(pointer, map.get(kept).?);
    try testing.expectEqual(1, pointer.*);
}

test "a slot at its last generation is not used again" {
    var slots: [1]Map.Slot = undefined;
    var map: Map = .init(&slots);

    _ = map.remove(try map.add(1));
    // As after many uses of the slot.
    slots[0].generation = std.math.maxInt(u32) - 1;

    const last = try map.add(2);
    try testing.expectEqual(std.math.maxInt(u32), last.generation);
    try testing.expectEqual(2, map.remove(last));
    try testing.expectEqual(null, map.get(last));
    try testing.expectError(error.NoSpaceLeft, map.add(3));
}

test "each type of value has its own handle type" {
    try testing.expect(mem.SlotMap(u8).Handle != mem.SlotMap(u16).Handle);
}

test "a map with no slots is full" {
    var map: Map = .init(&.{});

    try testing.expectError(error.NoSpaceLeft, map.add(1));
}

test "random adds and removes agree with a list" {
    var slots: [32]Map.Slot = undefined;
    var map: Map = .init(&slots);

    var live: [32]struct { handle: Map.Handle, value: u32 } = undefined;
    var live_len: usize = 0;
    var random: std.Random.DefaultPrng = .init(testing.random_seed);

    for (0..10_000) |turn| {
        if (random.random().boolean() and live_len < live.len) {
            const value: u32 = @intCast(turn);
            live[live_len] = .{ .handle = try map.add(value), .value = value };
            live_len += 1;
        } else if (live_len > 0) {
            const index = random.random().uintLessThan(usize, live_len);
            const removed = live[index];
            try testing.expectEqual(removed.value, map.remove(removed.handle));
            try testing.expectEqual(null, map.get(removed.handle));
            live_len -= 1;
            live[index] = live[live_len];
        }

        try testing.expectEqual(live_len, map.count());
        for (live[0..live_len]) |entry| {
            try testing.expectEqual(entry.value, map.get(entry.handle).?.*);
        }
    }
}
