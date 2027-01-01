//! Example benchmarks. The tests run one of them through `src/bench/runner.zig`.

const std = @import("std");
const Bench = @import("bench").Bench;

pub const sizes = [_]usize{ 1_000, 10_000 };

pub fn benchHash(b: *Bench) !void {
    const bytes = try b.gpa.alloc(u8, b.size); // setup, not timed
    defer b.gpa.free(bytes);
    @memset(bytes, 'a');
    while (b.loop()) b.keep(std.hash.Wyhash.hash(0, bytes));
}
