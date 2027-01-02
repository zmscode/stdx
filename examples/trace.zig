//! Makes an example trace: a few threads that sort numbers, with spans, a counter,
//! instant events and the live bytes of a `StatsAllocator`. Open `trace.json` in https://ui.perfetto.dev/.
//!
//! ```
//! zig build trace-example -Dtrace=true
//! zig build trace-example -Dtrace=true -- panic
//! ```
//!
//! With `panic`, the program crashes, and the events are in `trace-crash.json`.

const std = @import("std");
const stdx = @import("stdx");
const trace = stdx.trace;

// docs:context const trace = stdx.trace;

/// A panic writes the crash dump of the trace first.
pub const panic = std.debug.FullPanic(trace.onPanic);

/// A segmentation fault writes the crash dump too.
///
/// ```zig
/// // `std` reads this declaration from the root file of the program.
/// pub const debug = struct {
///     pub const handleSegfault = trace.onSegfault;
/// };
/// ```
pub const debug = struct {
    pub const handleSegfault = trace.onSegfault;
};

const thread_count = 3;
const batch_count = 20;
const batch_len_max = 40_000;

/// The batches that are done, for the counter.
var done: std.atomic.Value(usize) = .init(0);

pub fn main(init: std.process.Init) !void {
    if (!trace.enabled) {
        std.log.err("tracing is off: build with -Dtrace=true", .{});
        std.process.exit(1);
    }
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    trace.start(init.io, .{});

    var stats: stdx.heap.StatsAllocator = .init(init.gpa, std.heap.page_allocator, init.io, .{
        .trace_counter = .named("live bytes"),
    });
    defer stats.deinit();

    {
        const span = trace.begin(@src(), "sort all batches");
        defer span.end();

        var threads: [thread_count]std.Thread = undefined;
        for (&threads, 0..) |*thread, seed| thread.* = try std.Thread.spawn(.{}, work, .{ stats.allocator(), seed });
        for (threads) |thread| thread.join();

        if (arguments.len > 1 and std.mem.eql(u8, arguments[1], "panic")) {
            @panic("the example crashes, as you asked");
        }
    }

    try trace.writeFile(init.io, "trace.json");
    std.log.info("wrote trace.json: open it in https://ui.perfetto.dev/", .{});
}

fn work(gpa: std.mem.Allocator, seed: usize) !void {
    var random: std.Random.DefaultPrng = .init(seed);
    for (0..batch_count) |_| {
        const span = trace.begin(@src(), "batch");
        defer span.end();

        const len = random.random().intRangeAtMost(usize, batch_len_max / 4, batch_len_max);
        const numbers = try gpa.alloc(u32, len);
        defer gpa.free(numbers);
        fill(numbers, random.random());
        sort(numbers);
        trace.counter("batches done", done.fetchAdd(1, .monotonic) + 1);
    }
    trace.instant("thread done");
}

fn fill(numbers: []u32, random: std.Random) void {
    const span = trace.begin(@src(), "fill");
    defer span.end();
    for (numbers) |*number| number.* = random.int(u32);
}

fn sort(numbers: []u32) void {
    const span = trace.begin(@src(), "sort");
    defer span.end();
    std.mem.sort(u32, numbers, {}, std.sort.asc(u32));
}
