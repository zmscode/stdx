const std = @import("std");
const mem = @import("../mem.zig");

const testing = std.testing;

/// Lengths around each change of method, and some long ones.
const long_lengths = [_]usize{ 1023, 1024, 1025, 4095, 4096, 4097, 65_535, 65_537 };

/// Fills `buffer` with bytes that differ from their neighbours.
fn fill(buffer: []u8, seed: u8) void {
    for (buffer, 0..) |*byte, index| byte.* = @truncate(index *% 31 +% index / 251 +% seed);
}

fn checkCopy(len: usize, dest_offset: usize, source_offset: usize) !void {
    const size = len + 96;
    const source = try testing.allocator.alloc(u8, size);
    defer testing.allocator.free(source);
    const actual = try testing.allocator.alloc(u8, size);
    defer testing.allocator.free(actual);
    const expected = try testing.allocator.alloc(u8, size);
    defer testing.allocator.free(expected);

    fill(source, 7);
    fill(actual, 99);
    fill(expected, 99);

    mem.copy(u8, actual[dest_offset..][0..len], source[source_offset..][0..len]);
    @memcpy(expected[dest_offset..][0..len], source[source_offset..][0..len]);

    // The whole buffer, so that a byte outside the range is also checked.
    try testing.expectEqualSlices(u8, expected, actual);
}

test "copy writes the range and no other byte" {
    for (0..700) |len| {
        for ([_]usize{ 0, 1, 7, 15, 31, 33 }) |offset| {
            try checkCopy(len, offset, 3);
            try checkCopy(len, 5, offset);
        }
    }
    for (long_lengths) |len| try checkCopy(len, 1, 2);
}

fn checkMove(len: usize, dest_offset: usize, source_offset: usize) !void {
    const size = len + @max(dest_offset, source_offset) + 64;
    const actual = try testing.allocator.alloc(u8, size);
    defer testing.allocator.free(actual);
    const expected = try testing.allocator.alloc(u8, size);
    defer testing.allocator.free(expected);

    fill(actual, 7);
    fill(expected, 7);

    mem.move(u8, actual[dest_offset..][0..len], actual[source_offset..][0..len]);
    @memmove(expected[dest_offset..][0..len], expected[source_offset..][0..len]);

    try testing.expectEqualSlices(u8, expected, actual);
}

test "move agrees with @memmove when the ranges overlap" {
    const shifts = [_]usize{ 0, 1, 2, 7, 8, 15, 16, 31, 32, 33, 63, 64, 127, 128, 129, 300 };

    for (0..600) |len| {
        for (shifts) |shift| {
            try checkMove(len, 40 + shift, 40);
            try checkMove(len, 40, 40 + shift);
        }
    }
    for (long_lengths) |len| {
        for (shifts) |shift| {
            try checkMove(len, 3 + shift, 3);
            try checkMove(len, 3, 3 + shift);
        }
    }
}

fn checkSet(len: usize, offset: usize) !void {
    const size = len + offset + 64;
    const actual = try testing.allocator.alloc(u8, size);
    defer testing.allocator.free(actual);
    const expected = try testing.allocator.alloc(u8, size);
    defer testing.allocator.free(expected);

    fill(actual, 7);
    fill(expected, 7);

    mem.set(u8, actual[offset..][0..len], 0x5c);
    @memset(expected[offset..][0..len], 0x5c);

    try testing.expectEqualSlices(u8, expected, actual);
}

test "set writes the range and no other byte" {
    for (0..700) |len| {
        for ([_]usize{ 0, 1, 7, 15, 31, 33 }) |offset| try checkSet(len, offset);
    }
    for (long_lengths) |len| try checkSet(len, 1);
}

test "copy, move and set work with items larger than one byte" {
    var items: [100]u32 = @splat(0);
    var source: [90]u32 = undefined;
    for (&source, 0..) |*item, index| item.* = @intCast(index + 1);

    mem.copy(u32, &items, &source);
    try testing.expectEqualSlices(u32, &source, items[0..90]);
    try testing.expectEqual(0, items[90]);

    mem.move(u32, items[1..], items[0..90]);
    try testing.expectEqualSlices(u32, &source, items[1..91]);

    mem.set(u32, &items, 0x01020304);
    try testing.expect(std.mem.allEqual(u32, &items, 0x01020304));

    mem.set(u32, &items, 0xffff_ffff);
    try testing.expect(std.mem.allEqual(u32, &items, 0xffff_ffff));
}

test "copy, move and set work at compile time" {
    const result = comptime blk: {
        var buffer: [4]u8 = undefined;
        mem.set(u8, &buffer, '.');
        mem.copy(u8, &buffer, "ab");
        mem.move(u8, buffer[1..], buffer[0..2]);
        break :blk buffer;
    };

    try testing.expectEqualStrings("aab.", &result);
}
