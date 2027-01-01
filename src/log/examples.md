# Examples of stdx.log

Each block is a complete test. `zig build test` compiles and runs it.

## Keep a copy of the log in a file

A server reads its log settings, and writes its records to a file. The file needs a build with `-Dlog_export=txt` or `zon`. In another build, `apply` returns an error.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "keep a copy of the log in a file" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    // Put these back, because they are for the whole program.
    const level = stdx.log.getLevel();
    defer stdx.log.setLevel(level);
    const stream = stdx.log.getStream();
    defer stdx.log.setStream(stream);

    const settings: stdx.log.Settings = .{ .level = .warn, .path = "server.log" };
    if (stdx.log.export_format == .none) {
        try std.testing.expectError(error.ExportDisabled, settings.apply(io, tmp.dir));
        return;
    }
    try settings.apply(io, tmp.dir);
    defer stdx.log.closeExport();

    // A program calls `std.log`, with `.logFn = stdx.log.logFn` in `std_options`.
    stdx.log.logFn(.warn, .net, "slow peer={s}", .{"a"});

    var buffer: [1024]u8 = undefined;
    const written = try tmp.dir.readFile(io, "server.log", &buffer);
    try std.testing.expect(std.mem.indexOf(u8, written, "slow peer=a") != null);
}
```

## Write one line for a failure that repeats

A server cannot accept connections. It writes one line each second, with a count of the others.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "write one line for a failure that repeats" {
    var throttle: stdx.log.Throttle = .default;

    // The first failure gets a line.
    try std.testing.expectEqual(0, throttle.admit(.zero).?);
    // The next two come too soon.
    try std.testing.expectEqual(null, throttle.admit(.fromNanoseconds(1)));
    try std.testing.expectEqual(null, throttle.admit(.fromNanoseconds(2)));
    // One second later, a line goes, and tells about the two.
    try std.testing.expectEqual(2, throttle.admit(.fromNanoseconds(std.time.ns_per_s)).?);
}
```
