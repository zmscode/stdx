//! Example benchmarks. The tests run one of them through `src/bench/runner.zig`.

const std = @import("std");
const Bench = @import("bench").Bench;

/// The sizes that each benchmark runs with.
pub const sizes = [_]usize{ 1_000, 10_000 };

/// Hashes `b.size` bytes.
pub fn benchHash(
    /// Runs the loop and times it.
    b: *Bench,
) !void {
    const bytes = try b.gpa.alloc(u8, b.size); // setup, not timed
    defer b.gpa.free(bytes);
    @memset(bytes, 'a');
    while (b.loop()) b.keep(std.hash.Wyhash.hash(0, bytes));
}
