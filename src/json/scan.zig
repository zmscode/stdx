//! Finds bytes in JSON text, many bytes at a time.

const std = @import("std");

const width = std.simd.suggestVectorLength(u8) orelse 16;
const Block = @Vector(width, u8);
const Mask = @Int(.unsigned, width);

/// A run of string bytes that stand for themselves.
pub const Run = struct {
    /// The index of the first `"`, `\` or control byte, or the length of the text.
    end: usize,
    /// `true` when each byte of the run is ASCII.
    ascii: bool,
};

/// Finds where the run of plain string bytes that starts at `start` stops.
pub fn plainRun(
    /// The text.
    text: []const u8,
    /// The first byte of the run. It can be the length of the text.
    start: usize,
) Run {
    var index = start;
    var high: u8 = 0;
    // Each turn moves `index` forward by one block.
    while (text.len - index >= width) : (index += width) {
        const block: Block = text[index..][0..width].*;
        const quote = block == @as(Block, @splat('"'));
        const backslash = block == @as(Block, @splat('\\'));
        const control = block < @as(Block, @splat(0x20));
        const stops: Mask = @bitCast(quote | backslash | control);
        const highs: Mask = @bitCast(block >= @as(Block, @splat(0x80)));
        if (stops != 0) {
            const count = @ctz(stops);
            const before = (@as(Mask, 1) << @intCast(count)) - 1;

            return .{ .end = index + count, .ascii = high < 0x80 and highs & before == 0 };
        }
        if (highs != 0) high = 0x80;
    }
    // The last bytes, fewer than one block.
    while (index < text.len) : (index += 1) {
        const byte = text[index];
        if (byte == '"' or byte == '\\' or byte < 0x20) break;
        high |= byte;
    }

    return .{ .end = index, .ascii = high < 0x80 };
}
