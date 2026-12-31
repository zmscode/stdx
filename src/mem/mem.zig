//! Operations on slices and bytes that `std.mem` does not have. See mem.md.
//!
//! `findWord` and `findLastNonZero` come from baskingspot/stdx. See THIRD_PARTY.md.

const std = @import("std");

/// One line of a text.
pub const Line = struct {
    /// The line without `\n` or `\r\n`.
    text: []const u8,
    /// The first line is 1.
    number: usize,
    /// The index of the first byte of the line in the input.
    offset: usize,
};

/// Made by `lines`. The lines point into the input.
pub const LineIterator = struct {
    buffer: []const u8,
    /// The first byte of the next line.
    index: usize,
    /// The number of the last line that `next` returned.
    number: usize,

    pub fn next(iterator: *LineIterator) ?Line {
        const line = iterator.peek() orelse return null;
        const end = std.mem.findScalarPos(u8, iterator.buffer, iterator.index, '\n');

        iterator.index = if (end) |newline| newline + 1 else iterator.buffer.len;
        iterator.number = line.number;

        return line;
    }

    /// The line that `next` returns, without a step.
    pub fn peek(iterator: *const LineIterator) ?Line {
        if (iterator.index == iterator.buffer.len) return null;

        const tail = iterator.rest();
        const end = std.mem.findScalar(u8, tail, '\n');
        const text = if (end) |newline| std.mem.cutSuffix(u8, tail[0..newline], "\r") orelse
            tail[0..newline] else tail;

        return .{ .text = text, .number = iterator.number + 1, .offset = iterator.index };
    }

    /// The input that `next` did not return yet.
    pub fn rest(iterator: *const LineIterator) []const u8 {
        return iterator.buffer[iterator.index..];
    }
};

/// Iterates the lines of `buffer`. A final newline does not add an empty line,
/// and a `\r` without a `\n` is text.
pub fn lines(buffer: []const u8) LineIterator {
    return .{ .buffer = buffer, .index = 0, .number = 0 };
}

test lines {
    var iterator = lines("name\r\nada\n");

    try std.testing.expectEqualStrings("name", iterator.next().?.text);
    try std.testing.expectEqual(6, iterator.next().?.offset);
    try std.testing.expectEqual(null, iterator.next());
}

/// The index of the first `needle` in `haystack` that is a whole word, or null.
///
/// `isWord` tells which bytes are part of a word. The bytes before and after a
/// match are not. An empty `needle` gives null.
pub fn findWord(
    haystack: []const u8,
    needle: []const u8,
    comptime isWord: fn (byte: u8) bool,
) ?usize {
    if (needle.len == 0) return null;

    var start: usize = 0;
    // Each match moves `start` forward, so the loop ends.
    while (std.mem.findPos(u8, haystack, start, needle)) |index| : (start = index + 1) {
        const end = index + needle.len;
        const starts_word = index == 0 or !isWord(haystack[index - 1]);
        const ends_word = end == haystack.len or !isWord(haystack[end]);

        if (starts_word and ends_word) return index;
    }

    return null;
}

test findWord {
    const index = findWord("source_env x source", "source", isTestName);

    try std.testing.expectEqual(13, index);
}

fn isTestName(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

/// The index of the last byte that is not zero, or null.
///
/// It gives the result of `std.mem.findLastNone(u8, bytes, &.{0})`, but it reads
/// one vector at a time. Use it for large blocks with zeros at the end.
pub fn findLastNonZero(bytes: []const u8) ?usize {
    var end = bytes.len;

    if (std.simd.suggestVectorLength(u8)) |block_len| {
        const Block = @Vector(block_len, u8);
        const Mask = @Int(.unsigned, block_len);

        while (end >= block_len) : (end -= block_len) {
            const block: Block = bytes[end - block_len ..][0..block_len].*;
            const mask: Mask = @bitCast(block != @as(Block, @splat(0)));

            // `std.simd.lastTrue` gives slower code on aarch64.
            if (mask != 0) return end - 1 - @clz(mask);
        }
    }

    while (end > 0) {
        end -= 1;

        if (bytes[end] != 0) return end;
    }

    return null;
}

test findLastNonZero {
    const block = [_]u8{ 'h', 'i', 0, 0, 0, 0 };

    try std.testing.expectEqual(1, findLastNonZero(&block));
    try std.testing.expectEqual(null, findLastNonZero(""));
}
