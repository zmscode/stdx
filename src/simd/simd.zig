//! SIMD for work on whole slices that `std` does one item at a time.
//!
//! The overview of the module is in `simd.md`, beside this file.
//!
//! ```zig
//! // Find where the first field of a log line ends, many bytes at a time.
//! const line = "2027-01-01T10:00:00Z level=warn";
//! std.debug.assert(stdx.simd.findAny(line, " =").? == 20);
//! ```

const std = @import("std");
const debug = @import("../debug/debug.zig");

/// The sum of the values.
///
/// ```zig
/// // Add the sizes of all requests, in bytes.
/// const sizes = [_]u64{ 512, 2048, 128 };
/// std.debug.assert(stdx.simd.sum(u64, &sizes) == 2688);
/// ```
///
/// Returns 0 for an empty slice. It does not allocate memory.
///
/// It adds in a different order from a simple loop, so the last digits of a float
/// result can differ, and can differ between targets.
///
/// An integer sum must fit in `T`. With a signed type, the positive values alone
/// and the negative values alone must fit too, because the order is different.
/// When they do not, the function can panic, or return a wrong number with no
/// panic.
pub fn sum(
    /// The type of one value: an integer or a float type.
    comptime T: type,
    /// The values to add.
    values: []const T,
) T {
    const lanes = laneCount(T);
    const Block = @Vector(lanes, T);
    // Four totals let the CPU do four additions at the same time.
    var totals: [4]Block = @splat(@splat(0));
    var index: usize = 0;

    while (values.len - index >= 4 * lanes) : (index += 4 * lanes) {
        inline for (&totals, 0..) |*total, part| {
            total.* += @as(Block, values[index + part * lanes ..][0..lanes].*);
        }
    }

    var result = @reduce(.Add, (totals[0] + totals[1]) + (totals[2] + totals[3]));
    for (values[index..]) |value| result += value;

    return result;
}

/// The sum of `left[i] * right[i]`. The slices must have the same length.
///
/// ```zig
/// // A grade from three scores and their weights.
/// const scores = [_]f32{ 80, 60, 100 };
/// const weights = [_]f32{ 0.5, 0.25, 0.25 };
/// std.debug.assert(stdx.simd.dot(f32, &scores, &weights) == 80);
/// ```
///
/// Returns 0 for empty slices. It panics when the lengths differ.
///
/// The order of the additions is not that of a simple loop, as for `sum`.
pub fn dot(
    /// The type of one value: a float type.
    comptime T: type,
    /// The first slice.
    left: []const T,
    /// The second slice, of the same length as `left`.
    right: []const T,
) T {
    debug.assert(left.len == right.len, "lengths are {d} and {d}", .{ left.len, right.len });

    const lanes = laneCount(T);
    const Block = @Vector(lanes, T);
    var totals: [4]Block = @splat(@splat(0));
    var index: usize = 0;

    while (left.len - index >= 4 * lanes) : (index += 4 * lanes) {
        inline for (&totals, 0..) |*total, part| {
            const at = index + part * lanes;
            const a: Block = left[at..][0..lanes].*;
            const b: Block = right[at..][0..lanes].*;
            total.* = @mulAdd(Block, a, b, total.*);
        }
    }

    var result = @reduce(.Add, (totals[0] + totals[1]) + (totals[2] + totals[3]));
    for (left[index..], right[index..]) |a, b| result += a * b;

    return result;
}

/// The index of the first byte that is in `set`, or `null`. It does the work of
/// `std.mem.findAny` for a set that is known at compile time.
///
/// ```zig
/// // Find the end of the first field of a CSV line.
/// const line = "name,42";
/// std.debug.assert(stdx.simd.findAny(line, ",\n").? == 4);
/// ```
///
/// Returns `null` when no byte of `bytes` is in `set`.
pub fn findAny(
    /// The bytes to search.
    bytes: []const u8,
    /// The bytes that you look for, in any order. An empty set finds nothing.
    comptime set: []const u8,
) ?usize {
    const lanes = laneCount(u8);
    const Block = @Vector(lanes, u8);
    var index: usize = 0;

    while (bytes.len - index >= lanes) : (index += lanes) {
        const block: Block = bytes[index..][0..lanes].*;
        var found: @Vector(lanes, bool) = @splat(false);
        inline for (set) |byte| found |= block == @as(Block, @splat(byte));

        if (std.simd.firstTrue(found)) |lane| return index + lane;
    }

    for (bytes[index..], index..) |byte, at| {
        if (std.mem.findScalar(u8, set, byte) != null) return at;
    }

    return null;
}

/// The number of values in one vector of this target, or 1 when it has no
/// vector for the type. For `u8` on an Apple M6 it is 16.
fn laneCount(
    /// The type of one value.
    comptime T: type,
) comptime_int {
    return std.simd.suggestVectorLength(T) orelse 1;
}
