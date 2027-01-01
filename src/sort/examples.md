# Examples of stdx.sort

Each block is a complete program. `zig build test` compiles it.

## Report the slow requests of a server

A server keeps the time of each request, then reports the median and the slowest.

```zig
const std = @import("std");
const stdx = @import("stdx");

const count_max = 1024;

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var buffer: [count_max]u32 = .{ 31, 12, 250, 14, 13, 19, 16 } ++ @as([count_max - 7]u32, @splat(0));
    var count: usize = 7;
    // Each argument is the time of one request, in milliseconds.
    if (arguments.len > 1) {
        count = arguments.len - 1;
        if (count > count_max) return error.TooManyTimes;
        for (arguments[1..], buffer[0..count]) |text, *time| {
            time.* = try std.fmt.parseInt(u32, text, 10);
        }
    }
    const times_ms = buffer[0..count];
    const lessThan = std.sort.asc(u32);

    // The median shows the usual case. It is the item in the middle of the order.
    const median_ms = stdx.sort.select(u32, times_ms, times_ms.len / 2, {}, lessThan);

    // After `nth`, the last items are the slowest ones, in any order.
    const slow_count = @min(3, times_ms.len);
    if (slow_count < times_ms.len) {
        stdx.sort.nth(u32, times_ms, times_ms.len - slow_count, {}, lessThan);
    }
    const slowest = times_ms[times_ms.len - slow_count ..];
    // Sort only these, for the report.
    std.mem.sort(u32, slowest, {}, lessThan);
    std.debug.print("median {d} ms, slowest {any}\n", .{ median_ms, slowest });
}
```
