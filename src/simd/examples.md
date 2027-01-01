# Examples of stdx.simd

Each block is a complete test. `zig build test` compiles and runs it.

## Read samples and measure them

A program finds the end of each field in a line, then measures the signal.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "read samples and measure them" {
    var samples: [4]f32 = undefined;
    var count: usize = 0;
    var rest: []const u8 = "1;2,3;4";
    while (true) {
        // `findAny` gives the next separator, of either kind.
        const end = stdx.simd.findAny(rest, ",;") orelse rest.len;
        samples[count] = try std.fmt.parseFloat(f32, rest[0..end]);
        count += 1;
        if (end == rest.len) break;
        rest = rest[end + 1 ..];
    }

    const values = samples[0..count];
    // The mean is the sum, divided by the number of samples.
    const mean = stdx.simd.sum(f32, values) / @as(f32, @floatFromInt(values.len));
    // The energy is the sum of the squares: the samples times themselves.
    const energy = stdx.simd.dot(f32, values, values);

    try std.testing.expectEqual(2.5, mean);
    try std.testing.expectEqual(30, energy);

    // An integer sum is exact. A part of it can be larger than the type.
    try std.testing.expectEqual(100, stdx.simd.sum(i8, &.{ 100, 100, -100 }));
}
```
