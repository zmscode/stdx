# Examples of stdx.trace

Each block is a complete program. `zig build test` compiles it.

## Trace the work of a program

The program marks a span, a counter and a point. Then it writes the events to a JSON file. Without `-Dtrace=true`, the calls do nothing and there is no file.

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

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const path = if (arguments.len > 1) arguments[1] else "trace.json";

    trace.start(init.io, .{ .crash_path = null });
    defer trace.stop();

    loadIndex();

    try trace.writeFile(init.io, path);
    if (trace.enabled) {
        std.debug.print("wrote {s}, {d} events lost\n", .{ path, trace.droppedCount() });
    } else {
        std.debug.print("tracing is off\n", .{});
    }
}
```
