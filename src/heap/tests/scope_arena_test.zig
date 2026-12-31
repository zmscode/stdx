const std = @import("std");
const ScopeArenaAllocator = @import("../ScopeArenaAllocator.zig");

const testing = std.testing;

test "end frees the scope, and its references give null" {
    var buffer: [256]u8 = undefined;
    var arena: ScopeArenaAllocator = .init(&buffer);
    const gpa = arena.allocator();

    const kept = try gpa.dupe(u8, "kept");
    const base = arena.ref(kept);
    const outer = arena.scope();
    const inner = arena.scope();
    const name = try gpa.dupe(u8, "secret");
    const held = arena.ref(name);
    try testing.expectEqualStrings("secret", held.get(&arena).?);

    inner.end();
    try testing.expectEqual(null, held.get(&arena));
    if (std.debug.runtime_safety) try testing.expectEqual(ScopeArenaAllocator.poison_byte, name[0]);

    // A new scope at the same depth is not the old one.
    const next = arena.scope();
    try testing.expectEqual(null, held.get(&arena));
    next.end();
    outer.end();

    try testing.expectEqualStrings("kept", base.get(&arena).?);
    arena.reset();
    try testing.expectEqual(null, base.get(&arena));
}

test "a free of outer memory in a scope does nothing" {
    var buffer: [256]u8 = undefined;
    var arena: ScopeArenaAllocator = .init(&buffer);
    const gpa = arena.allocator();

    const memory = try gpa.alloc(u8, 16);
    const open = arena.scope();
    try testing.expect(gpa.resize(memory, 8));
    gpa.free(memory);
    _ = try gpa.alloc(u8, 4);
    open.end();
    try testing.expectEqual(16, arena.fixed.end_index);
}

test "a full buffer is OutOfMemory" {
    var buffer: [16]u8 = undefined;
    var arena: ScopeArenaAllocator = .init(&buffer);

    try testing.expectError(error.OutOfMemory, arena.allocator().alloc(u8, 17));
}

test "it obeys the rules of an allocator" {
    var buffer: [256 * 1024]u8 = undefined;
    var arena: ScopeArenaAllocator = .init(&buffer);

    try std.heap.testAllocator(arena.allocator());
    arena.reset();
    try std.heap.testAllocatorAlignedShrink(arena.allocator());
}
