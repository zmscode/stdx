# Examples of stdx.simd

Each block is a complete program. `zig build test` compiles it.

## Read samples and measure them

A program finds the end of each field in a line, then measures the signal.

```zig
const std = @import("std");
const stdx = @import("stdx");

const count_max = 256;

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var rest: []const u8 = if (arguments.len > 1) arguments[1] else "1;2,3;4";
    var samples: [count_max]f32 = undefined;
    var count: usize = 0;
    while (true) {
        if (count == count_max) return error.TooManySamples;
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
    std.debug.print("{d} samples, mean {d}, energy {d}\n", .{ count, mean, energy });

    // An integer sum is exact. A part of it can be larger than the type.
    const total = stdx.simd.sum(i8, &.{ 100, 100, -100 });
    std.debug.print("integer sum {d}\n", .{total});
}
```
