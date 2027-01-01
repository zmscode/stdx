# Examples of stdx.bench

Each block is a complete test. `zig build test` compiles and runs it.

## Time a function and write the result

A benchmark hashes an input of a given size. A tool finds it, runs it and writes the samples. The short times keep this test quick. Use the defaults to measure.

```zig
const std = @import("std");
const stdx = @import("stdx");

const bench = stdx.bench;

// A benchmark file of a project holds only this part.
const benchmarks = struct {
    pub const sizes = [_]usize{ 1_000, 10_000 };

    pub fn benchHash(b: *bench.Bench) !void {
        const bytes = try b.gpa.alloc(u8, b.size); // setup, not timed
        defer b.gpa.free(bytes);
        @memset(bytes, 'a');
        b.setIterationBytes(bytes.len);
        while (b.loop()) b.keep(std.hash.Wyhash.hash(0, bytes));
    }
};

test "time a function and write the result" {
    const gpa = std.testing.allocator;
    const found = comptime bench.cases(benchmarks);
    try std.testing.expectEqualStrings("benchHash", found[0].name);

    var result = try bench.run(gpa, std.testing.io, found[0].function, .{
        .size = found[0].sizes[0],
        .sample_count = 2,
        .sample_time_min = .fromMicroseconds(100),
    });
    defer result.deinit(gpa);

    // The setup is not in the loop, so it does not count.
    try std.testing.expectEqual(0, result.allocations);

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try bench.writeResult(&out.writer, found[0].name, found[0].sizes[0], result);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "samples_ns") != null);
}
```
