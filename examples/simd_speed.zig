//! Measures `stdx.simd` against simple loops and `std`, for
//! `src/simd/docs/benchmark.md`.
//!
//! ```bash
//! zig build simd-speed -Doptimize=ReleaseFast
//! ```

const std = @import("std");
const builtin = @import("builtin");
const simd = @import("stdx").simd;

/// The number of values or bytes of each input.
const item_count = 65_536;

/// The number of timed calls of each case. The median counts.
const run_count = 2_001;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stdout.interface;
    if (builtin.mode == .debug) try out.writeAll("A Debug build: the times mean little.\n");

    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    const floats = try arena.alloc(f32, item_count);
    const weights = try arena.alloc(f32, item_count);
    const integers = try arena.alloc(u32, item_count);
    const text = try arena.alloc(u8, item_count);
    for (floats, weights, integers, text) |*float, *weight, *integer, *byte| {
        float.* = random.float(f32);
        weight.* = random.float(f32);
        // Small enough that the sum of all values fits in a `u32`.
        integer.* = random.uintLessThan(u32, 60_000);
        byte.* = 'a' + random.uintLessThan(u8, 26);
    }
    const input: Input = .{ .floats = floats, .weights = weights, .integers = integers, .text = text };

    try out.print("{s:<24}{s:>12}{s:>12}\n", .{ "case", "before", "stdx.simd" });
    try compare(init.io, out, "f32 sum", input, loopSumFloats, simdSumFloats);
    try compare(init.io, out, "u32 sum", input, loopSumIntegers, simdSumIntegers);
    try compare(init.io, out, "f32 dot product", input, loopDot, simdDot);
    try compare(init.io, out, "4 bytes, no match", input, stdFind, simdFind);
    try out.flush();
}

const Input = struct { floats: []const f32, weights: []const f32, integers: []const u32, text: []const u8 };

fn loopSumFloats(input: *const Input) f32 {
    var total: f32 = 0;
    for (input.floats) |value| total += value;
    return total;
}

fn simdSumFloats(input: *const Input) f32 {
    return simd.sum(f32, input.floats);
}

fn loopSumIntegers(input: *const Input) u32 {
    var total: u32 = 0;
    for (input.integers) |value| total = std.math.add(u32, total, value) catch unreachable; // The values are small.
    return total;
}

fn simdSumIntegers(input: *const Input) u32 {
    return simd.sum(u32, input.integers);
}

fn loopDot(input: *const Input) f32 {
    var total: f32 = 0;
    for (input.floats, input.weights) |a, b| total += a * b;
    return total;
}

fn simdDot(input: *const Input) f32 {
    return simd.dot(f32, input.floats, input.weights);
}

fn stdFind(input: *const Input) ?usize {
    return std.mem.findAny(u8, input.text, ",;\t\n");
}

fn simdFind(input: *const Input) ?usize {
    return simd.findAny(input.text, ",;\t\n");
}

/// Writes one row: the median time of each of the two functions.
fn compare(
    io: std.Io,
    out: *std.Io.Writer,
    label: []const u8,
    input: Input,
    comptime before: anytype,
    comptime after: anytype,
) !void {
    const before_ns = median(io, input, before);
    const after_ns = median(io, input, after);
    try out.print("{s:<24}{d:>9.1} us{d:>9.1} us\n", .{
        label,
        @as(f64, @floatFromInt(before_ns)) / 1000,
        @as(f64, @floatFromInt(after_ns)) / 1000,
    });
    try out.flush();
}

fn median(io: std.Io, input: Input, comptime work: anytype) u64 {
    var times: [run_count]u64 = undefined;
    var local = input;
    for (&times) |*time| {
        // The compiler must not move the work out of the loop.
        std.mem.doNotOptimizeAway(&local);
        const start = std.Io.Clock.awake.now(io);
        const result = work(&local);
        std.mem.doNotOptimizeAway(&result);
        time.* = @intCast(start.durationTo(std.Io.Clock.awake.now(io)).nanoseconds);
    }
    std.mem.sortUnstable(u64, &times, {}, std.sort.asc(u64));

    return times[run_count / 2];
}
