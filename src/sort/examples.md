# Examples of stdx.sort

Each block is a complete test. `zig build test` compiles and runs it.

## Report the slow requests of a server

A server keeps the time of each request, then reports the median and the slowest.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "report the slow requests of a server" {
    var times_ms = [_]u32{ 31, 12, 250, 14, 13, 19, 16 };
    const lessThan = std.sort.asc(u32);

    // The median shows the usual case. It is the item in the middle of the order.
    const median_ms = stdx.sort.select(u32, &times_ms, times_ms.len / 2, {}, lessThan);
    try std.testing.expectEqual(16, median_ms);

    // After `nth`, the last three items are the three slowest ones, in any order.
    stdx.sort.nth(u32, &times_ms, times_ms.len - 3, {}, lessThan);
    const slowest = times_ms[times_ms.len - 3 ..];
    // Sort only these three, for the report.
    std.mem.sort(u32, slowest, {}, lessThan);
    try std.testing.expectEqualSlices(u32, &.{ 19, 31, 250 }, slowest);
}
```
