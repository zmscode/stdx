const std = @import("std");
const bench = @import("bench");

const testing = std.testing;
const io = testing.io;
const Bench = bench.Bench;

/// Short samples, so that the tests are fast.
const quick: bench.Options = .{ .sample_count = 3, .sample_time_min = .fromMicroseconds(50) };

var setup_count: usize = 0;

fn benchAllocations(b: *Bench) !void {
    setup_count += 1;
    const setup = try b.gpa.alloc(u8, 100); // not in the loop, so not counted
    defer b.gpa.free(setup);
    while (b.loop()) {
        const bytes = try b.gpa.alloc(u8, b.size);
        b.keep(bytes.ptr);
        b.gpa.free(bytes);
    }
}

fn benchNoLoop(b: *Bench) !void {
    b.keep(b.size);
}

fn benchLeavesLoop(b: *Bench) !void {
    if (b.loop()) return;
}

fn benchFails(b: *Bench) !void {
    while (b.loop()) return error.Broken;
}

test "the samples, the setup and the allocations of the loop" {
    setup_count = 0;
    var options = quick;
    options.size = 8;
    // The testing allocator records stack traces, so one iteration can be as
    // long as a sample.
    var buffer: [4096]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    var result = try bench.run(fixed.allocator(), io, benchAllocations, options);
    defer result.deinit(fixed.allocator());

    try testing.expectEqual(1, setup_count);
    try testing.expectEqual(3, result.samples_ns.len);
    try testing.expect(result.iterations > 1);
    try testing.expectEqual(3 * result.iterations, result.allocations);
    try testing.expectEqual(8 * result.allocations, result.bytes);
    for (result.samples_ns) |sample| try testing.expect(sample > 0);
}

var is_cold = true;

/// Only the first iteration is slow, as when it fills a cache.
fn benchColdStart(b: *Bench) !void {
    while (b.loop()) {
        if (is_cold) try b.io.sleep(.fromMilliseconds(5), .awake);
        is_cold = false;
        b.keep(b.size);
    }
}

test "a slow first iteration does not set the iterations" {
    var result = try bench.run(testing.allocator, io, benchColdStart, quick);
    defer result.deinit(testing.allocator);

    try testing.expect(result.iterations > 1);
}

test "the time limit keeps 2 samples" {
    var result = try bench.run(testing.allocator, io, benchAllocations, .{
        .sample_time_min = .fromMicroseconds(50),
        .time_max = .zero,
    });
    defer result.deinit(testing.allocator);

    try testing.expectEqual(2, result.samples_ns.len);
}

test "a function that does not finish the loop is an error" {
    try testing.expectError(error.NoLoop, bench.run(testing.allocator, io, benchNoLoop, quick));
    const left = bench.run(testing.allocator, io, benchLeavesLoop, quick);
    try testing.expectError(error.LoopNotFinished, left);
    try testing.expectError(error.Broken, bench.run(testing.allocator, io, benchFails, quick));
}

const Root = struct {
    pub const file = struct {
        pub const sizes = [_]usize{ 1, 2 };

        pub fn benchOne(b: *Bench) void {
            while (b.loop()) b.keep(b.size);
        }

        pub fn helper() void {}
        pub const bench_data = 1;
    };
    pub const number = 4;

    pub fn benchTop(b: *Bench) !void {
        while (b.loop()) b.keep(b.size);
    }
};

test "cases finds each bench function and its sizes" {
    const found = comptime bench.cases(Root);

    try testing.expectEqual(2, found.len);
    try testing.expectEqualStrings("benchTop", found[0].name);
    try testing.expectEqual(0, found[0].sizes.len);
    try testing.expectEqualStrings("file.benchOne", found[1].name);
    try testing.expectEqualSlices(usize, &.{ 1, 2 }, found[1].sizes);

    var result = try bench.run(testing.allocator, io, found[1].function, quick);
    defer result.deinit(testing.allocator);
    try testing.expectEqual(3, result.samples_ns.len);
}

test "the ZON text reads back" {
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try bench.writeCases(&writer, comptime bench.cases(Root));
    try writer.writeByte(0);

    const Listed = struct { name: []const u8, sizes: []const usize };
    const text = buffer[0 .. writer.end - 1 :0];
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const listed = try std.zon.parse.fromSlice([]const Listed, .{
        .gpa = testing.allocator,
        .arena = arena.allocator(),
        .source = text,
        .diagnostics = &diagnostics,
    });
    try testing.expectEqualStrings("file.benchOne", listed[1].name);

    writer = .fixed(&buffer);
    var samples = [_]u64{ 5, 6 };
    const result: bench.Result = .{ .iterations = 4, .samples_ns = &samples, .allocations = 0, .bytes = 0 };
    try bench.writeResult(&writer, "benchTop", 7, result);
    try testing.expect(std.mem.find(u8, writer.buffered(), ".samples_ns") != null);
}
