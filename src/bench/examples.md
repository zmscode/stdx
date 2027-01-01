# Examples of stdx.bench

Each block is a complete program. `zig build test` compiles it.

## Time a function and write the result

A benchmark hashes an input of a given size. The program finds it, runs it and writes the samples. The short times keep the run quick. Use the defaults to measure.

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

pub fn main(init: std.process.Init) !void {
    var buffer: [4096]u8 = undefined;
    var file_writer = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &file_writer.interface;

    for (comptime bench.cases(benchmarks)) |case| {
        for (case.sizes) |size| {
            var result = try bench.run(init.gpa, init.io, case.function, .{
                .size = size,
                .sample_count = 2,
                .sample_time_min = .fromMicroseconds(100),
            });
            defer result.deinit(init.gpa);
            try bench.writeResult(out, case.name, size, result);
        }
    }
    try out.flush();
}
```
