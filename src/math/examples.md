# Examples of stdx.math

Each block is a complete test. `zig build test` compiles and runs it.

## Report the speed of a change

A team changes a program. They have the times of requests before and after, and
want to know if the change made it faster.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "report the speed of a change" {
    // Times in milliseconds. One old request is much slower than the others.
    const old_ms = [_]u64{ 101, 99, 100, 102, 98, 400 };
    const new_ms = [_]u64{ 81, 79, 80, 82, 78, 80 };

    var latency: stdx.math.Histogram(5) = .{};
    var before: stdx.math.Summary = .{};
    var after: stdx.math.Summary = .{};
    for (old_ms) |ms| {
        latency.add(ms);
        before.add(@floatFromInt(ms));
    }
    for (new_ms) |ms| after.add(@floatFromInt(ms));

    // The mean hides the slow request. The median does not move, and p99 shows it.
    try std.testing.expectEqual(150, before.mean);
    try std.testing.expect(latency.percentile(50).? < 105);
    try std.testing.expect(latency.percentile(99).? >= 400);

    // One slow value gives much noise, so this comparison cannot decide.
    const noisy: stdx.math.Comparison = .of(before, after);
    try std.testing.expectEqual(.within_noise, noisy.verdict);

    // Without that value, the difference is clear.
    var clean: stdx.math.Summary = .{};
    for (old_ms[0..5]) |ms| clean.add(@floatFromInt(ms));
    const result: stdx.math.Comparison = .of(clean, after);
    try std.testing.expectEqual(.lower, result.verdict);
    try std.testing.expectApproxEqAbs(0.8, result.ratio.?, 1e-9);

    // Describe one list in full. `of` sorts the list.
    var samples = [_]f64{ 101, 99, 100, 102, 98, 400 };
    const summary = stdx.math.SampleSummary.of(&samples).?;
    try std.testing.expectEqual(1, summary.outliers_high);
}
```

## Check the settings of a server

A server reads its settings from text. Each number has a rule, so a wrong value
stops at the start and not later.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Port = stdx.math.Bounded(u16, 1, 65535);

test "check the settings of a server" {
    const port: Port = try .parse("8080");
    try std.testing.expectEqual(8080, port.value);
    try std.testing.expectError(error.OutOfRange, Port.parse("0"));

    const clients: stdx.math.Limit(u32) = try .parse("unlimited");
    try std.testing.expect(clients.allows(1_000_000));

    // The same types can be fields of a `config.zon` file.
    const Settings = struct { retries: stdx.math.Limit(u32), port: Port };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const settings = try std.zon.parse.fromSlice(Settings, .{
        .gpa = std.testing.allocator,
        .arena = arena.allocator(),
        .source = ".{ .retries = .{ .finite = 3 }, .port = .{ .value = 0 } }",
        .diagnostics = &diagnostics,
    });
    // `std.zon` does not check the range, so check it here.
    try std.testing.expectError(error.OutOfRange, Port.init(settings.port.value));
    try std.testing.expect(!settings.retries.allows(4));

    // A sample rate of 25 % of the requests.
    const rate: stdx.math.Percent = try .init(25);
    try std.testing.expectEqual(50, rate.of(200));
}
```

## Lay out a window and find a click

A program divides a window into a header and a body, then finds which part the
user clicked.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "lay out a window and find a click" {
    const ui = stdx.math.Geometry(i32, .{});
    const window = ui.rect(0, 0, 800, 600);

    // A header of 40 units, then the rest.
    const header, const body = window.splitRows(.{ .{ .fixed = 40 }, .fill });
    try std.testing.expectEqual(560, body.size.height);

    // A side bar of 25 % of the body.
    const side, const content = body.splitColumns(.{ .{ .percent = 25 }, .fill });
    try std.testing.expectEqual(200, side.size.width);

    // Rectangles are half open, so the edge between them has one owner.
    const click: ui.Point = .{ .x = 10, .y = 40 };
    try std.testing.expect(!header.contains(click));
    try std.testing.expect(side.contains(click));
    try std.testing.expect(!content.contains(click));
}
```

## Show the share of a very large total

A program adds many large counts. The total does not fit in a `u64`, and it must
still show a percentage.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "show the share of a very large total" {
    const gpa = std.testing.allocator;

    var total: stdx.math.BigInt = try .init(gpa, std.math.maxInt(u64));
    defer total.deinit();
    try total.add(std.math.maxInt(u64));
    try std.testing.expectEqual(null, total.toInt(u64));

    const text = try total.toString(gpa);
    defer gpa.free(text);
    try std.testing.expectEqualStrings("36893488147419103230", text);

    // For one part and one total in a `u64`, `mulDiv` needs no allocator.
    const half = std.math.maxInt(u64) / 2;
    const percent = try stdx.math.mulDiv(u64, half, 100, std.math.maxInt(u64), .nearest);
    try std.testing.expectEqual(50, percent);

    // `exactCast` gives `null` when a value would change.
    try std.testing.expectEqual(null, stdx.math.exactCast(u32, percent << 40));
}
```
