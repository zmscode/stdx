# Examples of stdx.trace

Each block is a complete test. `zig build test` compiles and runs it.

## Trace the work of a program

The program marks a span, a counter and a point. Then it writes the events as JSON. Without `-Dtrace=true`, the calls do nothing and the output is empty. A program calls `writeFile` in the place of `write`.

```zig
const std = @import("std");
const stdx = @import("stdx");

const trace = stdx.trace;

// A program puts these two in its root file, to get a dump after a crash.
pub const panic = std.debug.FullPanic(trace.onPanic);
pub const debug = struct {
    pub const handleSegfault = trace.onSegfault;
};

fn loadIndex() void {
    const span = trace.begin(@src(), "load index");
    defer span.end();

    trace.counter("files", 42);
    trace.instant("cache miss");
}

test "trace the work of a program" {
    trace.start(std.testing.io, .{ .crash_path = null });
    defer trace.stop();

    loadIndex();

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try trace.write(&out.writer);

    const found = std.mem.indexOf(u8, out.written(), "load index") != null;
    try std.testing.expectEqual(trace.enabled, found);
    try std.testing.expectEqual(0, trace.droppedCount());
}
```
