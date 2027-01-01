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
