# Examples of stdx.math

Each block is a complete program. `zig build test` compiles it.

## Report the speed of a change

A team changes a program. They have the times of requests before and after, and
want to know if the change made it faster.

```zig
const std = @import("std");
const stdx = @import("stdx");

const count_max = 64;

/// Reads times such as "101,99,100" into `buffer`.
fn parseTimes(text: []const u8, buffer: *[count_max]u64) ![]u64 {
    var parts = std.mem.splitScalar(u8, text, ',');
    var count: usize = 0;
    while (parts.next()) |part| : (count += 1) {
        if (count == count_max) return error.TooManyTimes;
        buffer[count] = try std.fmt.parseInt(u64, part, 10);
    }
    return buffer[0..count];
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    // Times in milliseconds. One old request is much slower than the others.
    const old_text = if (arguments.len > 1) arguments[1] else "101,99,100,102,98,400";
    const new_text = if (arguments.len > 2) arguments[2] else "81,79,80,82,78,80";
    var old_buffer: [count_max]u64 = undefined;
    var new_buffer: [count_max]u64 = undefined;

    var latency: stdx.math.Histogram(5) = .{};
    var before: stdx.math.Summary = .{};
    var after: stdx.math.Summary = .{};
    for (try parseTimes(old_text, &old_buffer)) |ms| {
        latency.add(ms);
        before.add(@floatFromInt(ms));
    }
    for (try parseTimes(new_text, &new_buffer)) |ms| after.add(@floatFromInt(ms));

    // The mean hides a slow request. The median does not move, and p99 shows it.
    std.debug.print("old: mean {d:.1} ms, p50 {d} ms, p99 {d} ms\n", .{
        before.mean,
        latency.percentile(50).?,
        latency.percentile(99).?,
    });

    // Much noise gives the verdict `within_noise`.
    const result: stdx.math.Comparison = .of(before, after);
    std.debug.print("verdict: {t}", .{result.verdict});
    if (result.ratio) |ratio| std.debug.print(", new / old = {d:.2}", .{ratio});
    std.debug.print("\n", .{});
}
```

## Check the settings of a server

A server reads its settings from text. Each number has a rule, so a wrong value
stops at the start and not later.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Port = stdx.math.Bounded(u16, 1, 65535);

/// The same types can be fields of a `config.zon` file.
const Settings = struct { retries: stdx.math.Limit(u32), port: Port };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());

    const source: [:0]const u8 = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAllocOptions(
            init.io,
            arguments[1],
            arena,
            .limited(4096),
            .of(u8),
            0,
        )
    else
        ".{ .retries = .{ .finite = 3 }, .port = .{ .value = 8080 } }";

    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const settings = try std.zon.parse.fromSlice(Settings, .{
        .gpa = init.gpa,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
    });
    // `std.zon` does not check the range, so check it here.
    const port: Port = try .init(settings.port.value);

    // Each value from a person goes through `parse`.
    const clients: stdx.math.Limit(u32) = try .parse(
        if (arguments.len > 2) arguments[2] else "unlimited",
    );
    // A sample rate of 25 % of the requests.
    const rate: stdx.math.Percent = try .init(25);

    std.debug.print("port {d}\n", .{port.value});
    std.debug.print("a 4th retry is allowed: {}\n", .{settings.retries.allows(4)});
    std.debug.print("1000000 clients are allowed: {}\n", .{clients.allows(1_000_000)});
    std.debug.print("sample {d} of 200 requests\n", .{rate.of(200)});
}
```

## Lay out a window and find a click

A program divides a window into a header and a body, then finds which part the
user clicked.

```zig
const std = @import("std");
const stdx = @import("stdx");

const ui = stdx.math.Geometry(i32, .{});

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const click: ui.Point = .{
        .x = if (arguments.len > 1) try std.fmt.parseInt(i32, arguments[1], 10) else 10,
        .y = if (arguments.len > 2) try std.fmt.parseInt(i32, arguments[2], 10) else 40,
    };
    const window = ui.rect(0, 0, 800, 600);

    // A header of 40 units, then the rest.
    const header, const body = window.splitRows(.{ .{ .fixed = 40 }, .fill });
    // A side bar of 25 % of the body.
    const side, const content = body.splitColumns(.{ .{ .percent = 25 }, .fill });

    // Rectangles are half open, so the edge between them has one owner.
    const part = if (header.contains(click))
        "the header"
    else if (side.contains(click))
        "the side bar"
    else if (content.contains(click))
        "the content"
    else
        "outside the window";
    std.debug.print("click at {d},{d}: {s}\n", .{ click.x, click.y, part });
}
```

## Show the share of a very large total

A program adds many large counts. The total does not fit in a `u64`, and it must
still show a percentage.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const half = std.math.maxInt(u64) / 2;
    const part = if (arguments.len > 1) try std.fmt.parseInt(u64, arguments[1], 10) else half;
    const whole = std.math.maxInt(u64);

    var total: stdx.math.BigInt = try .init(init.gpa, whole);
    defer total.deinit();
    try total.add(whole);
    const text = try total.toString(init.gpa);
    defer init.gpa.free(text);
    // `toInt` gives `null` when the value does not fit.
    std.debug.print("total {s}, fits in u64: {}\n", .{ text, total.toInt(u64) != null });

    // For one part and one total in a `u64`, `mulDiv` needs no allocator.
    const percent = try stdx.math.mulDiv(u64, part, 100, whole, .nearest);
    // `exactCast` gives `null` when a value would change.
    const small = stdx.math.exactCast(u8, percent) orelse return error.PartTooLarge;
    std.debug.print("share {d} %\n", .{small});
}
```
