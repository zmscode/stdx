# Examples of stdx.log

Each block is a complete program. `zig build test` compiles it.

## Keep a copy of the log in a file

A server reads its log settings, and writes its records to a file. The file needs a build with `-Dlog_export=txt` or `zon`. In another build, `apply` returns an error.

```zig
const std = @import("std");
const stdx = @import("stdx");

// `std.log` then uses this module.
pub const std_options: std.Options = .{ .logFn = stdx.log.logFn };

const log = std.log.scoped(.net);

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const path = if (arguments.len > 1) arguments[1] else "server.log";

    const settings: stdx.log.Settings = .{ .level = .warn, .path = path };
    settings.apply(init.io, .cwd()) catch |err| switch (err) {
        // Without an export, the records go to stdout only.
        error.ExportDisabled => std.debug.print("this build writes no log file\n", .{}),
        else => return err,
    };
    defer stdx.log.closeExport();

    log.warn("slow peer={s}", .{"a"});
}
```

## Write one line for a failure that repeats

A server cannot accept connections. It writes one line each second, with a count of the others.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var throttle: stdx.log.Throttle = .default;
    const start = std.Io.Clock.awake.now(init.io);

    // Each turn stands for one `accept` that fails.
    for (0..12) |_| {
        const now = start.durationTo(std.Io.Clock.awake.now(init.io));
        if (throttle.admit(.fromNanoseconds(now.nanoseconds))) |skipped| {
            std.debug.print("cannot accept, {d} more failures not shown\n", .{skipped});
        }
        try init.io.sleep(.fromMilliseconds(100), .awake);
    }
}
```
