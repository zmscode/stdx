//! Tests the rings and the writer with small rings, and the calls of the module
//! with tracing off.

const std = @import("std");
const recording = @import("../recorder.zig");
const trace = @import("../trace.zig");
const json = @import("../../json/json.zig");
const testing = std.testing;

const Io = std.Io;
const Site = recording.Site;

const outer: Site = .{ .name = "outer" };
const inner: Site = .{ .name = "inner" };
const mark: Site = .{ .name = "mark" };
const files: Site = .{ .name = "files" };

/// A clock that goes up by one microsecond at each read.
const TestClock = struct {
    var time_ns: std.atomic.Value(i64) = .init(0);
    var vtable: Io.VTable = undefined;

    fn io() Io {
        vtable = testing.io.vtable.*;
        vtable.now = now;
        time_ns.store(0, .monotonic);
        return .{ .userdata = testing.io.userdata, .vtable = &vtable };
    }

    fn now(_: ?*anyopaque, _: Io.Clock) Io.Timestamp {
        return .{ .nanoseconds = time_ns.fetchAdd(std.time.ns_per_us, .monotonic) };
    }
};

const Event = struct { ph: []const u8, name: []const u8, ts: f64, tid: u64 };

const Events = struct { traceEvents: []const Event };

/// The values of a trace, with the arena that holds them.
const Parsed = struct {
    arena: std.heap.ArenaAllocator,
    value: Events,

    fn deinit(parsed: Parsed) void {
        var arena = parsed.arena;
        arena.deinit();
    }
};

/// Writes the recorder and checks that each thread has nested spans.
fn written(comptime Recorder: type) !Parsed {
    var out: Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try Recorder.write(&out.writer);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    errdefer arena.deinit();
    const value = try json.parse(Events, arena.allocator(), out.written(), .{
        .ignore_unknown_fields = true,
    });
    try expectNested(value.traceEvents);
    return .{ .arena = arena, .value = value };
}

fn expectNested(events: []const Event) !void {
    var open: std.ArrayList(Event) = .empty;
    defer open.deinit(testing.allocator);
    for (events) |event| {
        if (std.mem.eql(u8, event.ph, "B")) try open.append(testing.allocator, event);
        if (!std.mem.eql(u8, event.ph, "E")) continue;
        const start = open.pop() orelse return error.EndWithoutStart;
        try testing.expectEqualStrings(start.name, event.name);
        try testing.expectEqual(start.tid, event.tid);
        try testing.expect(event.ts >= start.ts);
    }
    try testing.expectEqual(0, open.items.len);
}

/// Checks the phase and the name of each event, as "B outer".
fn expectEvents(expected: []const []const u8, events: []const Event) !void {
    try testing.expectEqual(expected.len, events.len);
    var buffer: [64]u8 = undefined;
    for (expected, events) |line, event| {
        const actual = try std.fmt.bufPrint(&buffer, "{s} {s}", .{ event.ph, event.name });
        try testing.expectEqualStrings(line, actual);
    }
}

test "the output keeps the order, the nesting and the times" {
    const Recorder = recording.Recorder(1, 16);
    Recorder.start(TestClock.io());
    Recorder.record(&outer, .begin, 0);
    Recorder.record(&inner, .begin, 0);
    Recorder.record(&files, .counter, 7);
    Recorder.record(&inner, .end, 0);
    Recorder.record(&mark, .instant, 0);
    Recorder.record(&outer, .end, 0);

    const file = try written(Recorder);
    defer file.deinit();
    const events = file.value.traceEvents;
    try expectEvents(&.{ "B outer", "B inner", "C files", "E inner", "i mark", "E outer" }, events);
    // The clock read of `start` is time 0.
    for (events, 1..) |event, microsecond| {
        try testing.expectEqual(@as(f64, @floatFromInt(microsecond)), event.ts);
    }
}

test "a wrapped ring gives no end without a start" {
    const Recorder = recording.Recorder(1, 6);
    Recorder.start(TestClock.io());
    Recorder.record(&outer, .begin, 0);
    for (0..4) |_| {
        Recorder.record(&inner, .begin, 0);
        Recorder.record(&inner, .end, 0);
    }
    Recorder.record(&outer, .end, 0);

    try testing.expectEqual(4, Recorder.overwrittenCount());
    const file = try written(Recorder);
    defer file.deinit();
    // The ring starts with an end of `inner`, and ends with the end of `outer`.
    const inner_twice = [_][]const u8{ "B inner", "E inner", "B inner", "E inner" };
    try expectEvents(&inner_twice, file.value.traceEvents);
}

test "an open span gets an end at the time of the last event" {
    const Recorder = recording.Recorder(1, 8);
    Recorder.start(TestClock.io());
    Recorder.record(&outer, .begin, 0);
    Recorder.record(&inner, .begin, 0);
    Recorder.record(&mark, .instant, 0);

    const file = try written(Recorder);
    defer file.deinit();
    const events = file.value.traceEvents;
    try expectEvents(&.{ "B outer", "B inner", "i mark", "E inner", "E outer" }, events);
    try testing.expectEqual(events[2].ts, events[3].ts);
    try testing.expectEqual(events[2].ts, events[4].ts);
}

test "an end of an outer span also ends the spans inside it" {
    const Recorder = recording.Recorder(1, 8);
    Recorder.start(TestClock.io());
    Recorder.record(&outer, .begin, 0);
    Recorder.record(&inner, .begin, 0);
    Recorder.record(&outer, .end, 0);

    const file = try written(Recorder);
    defer file.deinit();
    try expectEvents(&.{ "B outer", "B inner", "E inner", "E outer" }, file.value.traceEvents);
}

test "spans deeper than depth_max are left out, with their ends" {
    const Recorder = recording.Recorder(1, 1024);
    Recorder.start(TestClock.io());
    const depth = recording.depth_max + 3;
    for (0..depth) |_| Recorder.record(&inner, .begin, 0);
    for (0..depth) |_| Recorder.record(&inner, .end, 0);

    const file = try written(Recorder);
    defer file.deinit();
    try testing.expectEqual(2 * recording.depth_max, file.value.traceEvents.len);
}

fn recordSpans(comptime Recorder: type) void {
    for (0..100) |_| {
        Recorder.record(&outer, .begin, 0);
        Recorder.record(&outer, .end, 0);
    }
}

test "each thread has its own ring" {
    const Recorder = recording.Recorder(2, 256);
    Recorder.start(testing.io);
    const threads = [_]std.Thread{
        try std.Thread.spawn(.{}, recordSpans, .{Recorder}),
        try std.Thread.spawn(.{}, recordSpans, .{Recorder}),
    };
    for (threads) |thread| thread.join();

    try testing.expectEqual(0, Recorder.droppedCount());
    const file = try written(Recorder);
    defer file.deinit();
    const events = file.value.traceEvents;
    try testing.expectEqual(400, events.len);
    try testing.expect(events[0].tid != events[200].tid);
}

test "the events of threads with no ring are counted" {
    const Recorder = recording.Recorder(2, 256);
    Recorder.start(testing.io);
    var threads: [5]std.Thread = undefined;
    for (&threads) |*thread| thread.* = try std.Thread.spawn(.{}, recordSpans, .{Recorder});
    for (threads) |thread| thread.join();

    try testing.expectEqual(3 * 200, Recorder.droppedCount());
    const file = try written(Recorder);
    defer file.deinit();
    try testing.expectEqual(2 * 200, file.value.traceEvents.len);
}

test "start removes the old events, and a halted recorder stays stopped" {
    const Recorder = recording.Recorder(1, 4);
    Recorder.start(TestClock.io());
    Recorder.record(&mark, .instant, 0);
    Recorder.start(TestClock.io());
    Recorder.record(&files, .counter, 1);
    Recorder.halt();
    Recorder.record(&mark, .instant, 0);
    // A `write` must not start the recording again.
    (try written(Recorder)).deinit();
    Recorder.record(&mark, .instant, 0);

    const file = try written(Recorder);
    defer file.deinit();
    try expectEvents(&.{"C files"}, file.value.traceEvents);
}

test "write records again after it" {
    const Recorder = recording.Recorder(1, 3);
    Recorder.start(TestClock.io());
    (try written(Recorder)).deinit();
    Recorder.record(&mark, .instant, 0);

    const file = try written(Recorder);
    defer file.deinit();
    try expectEvents(&.{"i mark"}, file.value.traceEvents);
}

test "with tracing off, a span has size 0 and the calls do nothing" {
    if (trace.enabled) return error.SkipZigTest;
    try testing.expectEqual(0, @sizeOf(trace.Span));

    trace.start(testing.io, .{});
    const span = trace.begin(@src(), "off");
    trace.counter("files", 1);
    trace.instant("off");
    span.end();
    trace.stop();

    var buffer: [16]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try trace.write(&writer);
    try testing.expectEqual(0, writer.end);
    try trace.writeFile(testing.io, "no-such-directory/trace.json");
}
