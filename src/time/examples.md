# Examples of stdx.time

Each block is a complete test. `zig build test` compiles and runs it.

## Work out when an invoice is due

A program reads the date of an invoice, and finds the due date and its weekday.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "work out when an invoice is due" {
    const issued = try stdx.time.Date.parse("2024-04-28");
    var due = try issued.addDays(30);
    // Do not ask for payment on a weekend.
    while (due.weekday() == .saturday or due.weekday() == .sunday) due = try due.addDays(1);

    var buffer: [64]u8 = undefined;
    const line = try std.fmt.bufPrint(&buffer, "{f} due {f}", .{ issued, due });
    try std.testing.expectEqualStrings("2024-04-28 due 2024-05-28", line);

    const today = try stdx.time.Date.init(2024, 6, 1);
    try std.testing.expectEqual(.gt, today.order(due));
    try std.testing.expectEqual(4, today.toEpochDay() - due.toEpochDay());
}
```

## Write a log line with the time

A program writes the time of an event, and shows the time of day alone.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "write a log line with the time" {
    // A test gives a fixed time. A program gives `.now(io, .real)`.
    const ns = 1_714_321_980_500 * std.time.ns_per_ms;
    const moment: std.Io.Timestamp = .fromNanoseconds(ns);

    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try stdx.time.writeRfc3339(&out, moment, .milliseconds);
    const time = try stdx.time.Time.fromDayNanosecond(ns % std.time.ns_per_day);
    try out.print(" job started at {f}", .{time});

    try std.testing.expectEqualStrings(
        "2024-04-28T16:33:00.500Z job started at 16:33:00.500000000",
        out.buffered(),
    );
}
```
