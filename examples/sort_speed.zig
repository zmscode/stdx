//! Measures `stdx.sort.select` against a full sort, for
//! `src/sort/docs/benchmark.md`.
//!
//! ```bash
//! zig build sort-speed -Doptimize=ReleaseFast
//! ```

const std = @import("std");
const builtin = @import("builtin");
const sort = @import("stdx").sort;

/// The number of values of the input.
const item_count = 1_000_000;

/// The number of timed calls of each case. The median counts.
const run_count = 21;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stdout.interface;
    if (builtin.mode == .debug) try out.writeAll("A Debug build: the times mean little.\n");

    var prng: std.Random.DefaultPrng = .init(1);
    const source = try arena.alloc(u64, item_count);
    for (source) |*value| value.* = prng.random().int(u64);
    const items = try arena.alloc(u64, item_count);

    var select_ns: [run_count]u64 = undefined;
    var sort_ns: [run_count]u64 = undefined;
    for (&select_ns, &sort_ns) |*selected, *sorted| {
        // Each call gets the same values in the same order.
        @memcpy(items, source);
        var start = std.Io.Clock.awake.now(init.io);
        std.mem.doNotOptimizeAway(sort.select(u64, items, item_count / 2, {}, std.sort.asc(u64)));
        selected.* = @intCast(start.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds);

        @memcpy(items, source);
        start = std.Io.Clock.awake.now(init.io);
        std.mem.sortUnstable(u64, items, {}, std.sort.asc(u64));
        std.mem.doNotOptimizeAway(items[item_count / 2]);
        sorted.* = @intCast(start.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds);
    }

    try out.print("{s:<24}{d:>9.1} ms\n", .{ "select", median(&select_ns) });
    try out.print("{s:<24}{d:>9.1} ms\n", .{ "std.mem.sortUnstable", median(&sort_ns) });
    try out.flush();
}

/// The median of the times, in milliseconds.
fn median(times: []u64) f64 {
    std.mem.sortUnstable(u64, times, {}, std.sort.asc(u64));

    return @as(f64, @floatFromInt(times[times.len / 2])) / std.time.ns_per_ms;
}
