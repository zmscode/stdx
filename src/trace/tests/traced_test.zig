//! Tests the public API of `stdx.trace` with tracing on. `build.zig` gives this
//! file a `stdx` with the option, so it runs with each value of `-Dtrace`.

const std = @import("std");
const stdx = @import("stdx");
const testing = std.testing;
const trace = stdx.trace;

const io = testing.io;

const Event = struct {
    ph: []const u8,
    name: []const u8,
    ts: f64,
    tid: u64,
    args: ?struct { value: ?u64 = null, file: ?[]const u8 = null, line: ?u32 = null } = null,
};

const File = struct {
    traceEvents: []const Event,
    otherData: struct { dropped_events: u64, overwritten_events: u64 },
};

/// The values of a trace, with the arena that holds them.
const Parsed = struct {
    arena: std.heap.ArenaAllocator,
    value: File,

    fn deinit(parsed: Parsed) void {
        var arena = parsed.arena;
        arena.deinit();
    }
};

fn parse(json: []const u8) !Parsed {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    errdefer arena.deinit();
    const value = try stdx.json.parse(File, arena.allocator(), json, .{
        .ignore_unknown_fields = true,
    });
    return .{ .arena = arena, .value = value };
}

fn written() !Parsed {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try trace.write(&out.writer);
    return parse(out.written());
}

test "a span, a counter and an instant event are in the output" {
    try testing.expect(trace.enabled);
    try testing.expect(@sizeOf(trace.Span) > 0);
    trace.start(io, .{ .crash_path = null });
    defer trace.stop();

    const source = @src();
    {
        const span = trace.begin(source, "load \"index\"");
        defer span.end();
        trace.counter("files", 42);
        trace.instant("cache miss");
    }

    const file = try written();
    defer file.deinit();
    const events = file.value.traceEvents;
    try testing.expectEqual(4, events.len);
    for ([_][]const u8{ "B", "C", "i", "E" }, events) |phase, event| {
        try testing.expectEqualStrings(phase, event.ph);
    }
    try testing.expectEqualStrings("load \"index\"", events[0].name);
    try testing.expectEqualStrings(source.file, events[0].args.?.file.?);
    try testing.expectEqual(source.line, events[0].args.?.line.?);
    try testing.expectEqual(42, events[1].args.?.value.?);
}

/// The values of the counter `name`, in their order.
fn expectCounter(events: []const Event, name: []const u8, expected: []const u64) !void {
    var index: usize = 0;
    var previous_ts: f64 = 0;
    for (events) |event| {
        if (!std.mem.eql(u8, event.name, name)) continue;
        try testing.expectEqualStrings("C", event.ph);
        try testing.expect(index < expected.len);
        try testing.expectEqual(expected[index], event.args.?.value.?);
        try testing.expect(event.ts >= previous_ts);
        previous_ts = event.ts;
        index += 1;
    }
    try testing.expectEqual(expected.len, index);
}

test "a StatsAllocator records its live bytes at each change of the total" {
    trace.start(io, .{ .crash_path = null });
    defer trace.stop();

    // The last block of a fixed buffer can always change its size in place.
    var buffer: [1024]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    var stats: stdx.heap.StatsAllocator = .init(fixed.allocator(), testing.allocator, io, .{
        .trace_counter = .named("first heap"),
    });
    defer stats.deinit();
    const gpa = stats.allocator();

    var block = try gpa.alloc(u8, 100);
    try testing.expect(gpa.resize(block, 300));
    block.len = 300;
    // The same size, and a change that fails, leave the total as it is.
    try testing.expect(gpa.resize(block, 300));
    try testing.expect(!gpa.resize(block, 2000));
    block = gpa.remap(block, 40).?;
    const other = try gpa.alloc(u8, 5);
    gpa.free(other);
    gpa.free(block);

    const file = try written();
    defer file.deinit();
    const expected = [_]u64{ 100, 300, 40, 45, 40, 0 };
    try expectCounter(file.value.traceEvents, "first heap", &expected);
    try testing.expectEqual(expected.len, file.value.traceEvents.len);
}

test "two StatsAllocators with two names make two counters" {
    trace.start(io, .{ .crash_path = null });
    defer trace.stop();

    var first: stdx.heap.StatsAllocator = .init(testing.allocator, testing.allocator, io, .{
        .trace_counter = .named("first heap"),
    });
    defer first.deinit();
    var second: stdx.heap.StatsAllocator = .init(testing.allocator, testing.allocator, io, .{
        .trace_counter = .named("second heap"),
    });
    defer second.deinit();

    const small = try first.allocator().alloc(u8, 10);
    const large = try second.allocator().alloc(u8, 1000);
    first.allocator().free(small);
    second.allocator().free(large);

    const file = try written();
    defer file.deinit();
    try expectCounter(file.value.traceEvents, "first heap", &.{ 10, 0 });
    try expectCounter(file.value.traceEvents, "second heap", &.{ 1000, 0 });
}

/// Allocates and frees often enough to fill the ring of this thread two times.
fn churn(gpa: std.mem.Allocator) !void {
    // 65,536 is the default of `events_per_thread`.
    for (0..64 * 1024) |_| gpa.free(try gpa.alloc(u8, 8));
}

test "only a StatsAllocator with a trace counter fills the ring" {
    trace.start(io, .{ .crash_path = null });
    defer trace.stop();

    var quiet: stdx.heap.StatsAllocator = .init(testing.allocator, testing.allocator, io, .{});
    defer quiet.deinit();
    try churn(quiet.allocator());
    try testing.expectEqual(0, trace.overwrittenCount());

    var counted: stdx.heap.StatsAllocator = .init(testing.allocator, testing.allocator, io, .{
        .trace_counter = .named("heap"),
    });
    defer counted.deinit();
    try churn(counted.allocator());
    try testing.expect(trace.overwrittenCount() > 0);
}

test "a stopped trace records nothing" {
    trace.start(io, .{ .crash_path = null });
    trace.stop();
    trace.instant("late");

    const file = try written();
    defer file.deinit();
    try testing.expectEqual(0, file.value.traceEvents.len);
}

fn work() void {
    const span = trace.begin(@src(), "work");
    defer span.end();
}

test "the threads above threads_max lose their events, and the file counts them" {
    trace.start(io, .{ .crash_path = null });
    defer trace.stop();

    // 32 is the default of `threads_max`.
    var threads: [35]std.Thread = undefined;
    for (&threads) |*thread| thread.* = try std.Thread.spawn(.{}, work, .{});
    for (threads) |thread| thread.join();

    try testing.expectEqual(6, trace.droppedCount());
    const file = try written();
    defer file.deinit();
    try testing.expectEqual(64, file.value.traceEvents.len);
    try testing.expectEqual(6, file.value.otherData.dropped_events);
}

test "writeFile makes a file that parses" {
    trace.start(io, .{ .crash_path = null });
    defer trace.stop();
    work();

    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try std.fmt.bufPrint(&path_buffer, ".zig-cache/tmp/{s}/trace.json", .{directory.sub_path});
    try trace.writeFile(io, path);

    const json = try directory.dir.readFileAlloc(io, "trace.json", testing.allocator, .unlimited);
    defer testing.allocator.free(json);
    const file = try parse(json);
    defer file.deinit();
    try testing.expectEqual(2, file.value.traceEvents.len);
}
