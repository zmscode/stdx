# Examples of stdx.time

Each block is a complete program. `zig build test` compiles it.

## Work out when an invoice is due

A program reads the date of an invoice, and finds the due date and its weekday.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const text = if (arguments.len > 1) arguments[1] else "2024-04-28";

    const issued = try stdx.time.Date.parse(text);
    var due = try issued.addDays(30);
    // Do not ask for payment on a weekend.
    while (due.weekday() == .saturday or due.weekday() == .sunday) due = try due.addDays(1);
    std.debug.print("{f} due {f} ({t})\n", .{ issued, due, due.weekday() });

    const now: std.Io.Timestamp = .now(init.io, .real);
    const today_day = @divFloor(now.nanoseconds, std.time.ns_per_day);
    const late_days = today_day - due.toEpochDay();
    if (late_days > 0) std.debug.print("late by {d} days\n", .{late_days});
}
```

## Write a log line with the time

A program writes the time of an event, and shows the time of day alone.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const moment: std.Io.Timestamp = .now(init.io, .real);

    var buffer: [128]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    try stdx.time.writeRfc3339(out, moment, .milliseconds);
    const day_ns = @mod(moment.nanoseconds, std.time.ns_per_day);
    const time = try stdx.time.Time.fromDayNanosecond(@intCast(day_ns));
    try out.print(" job started at {f}\n", .{time});
    try out.flush();
}
```
