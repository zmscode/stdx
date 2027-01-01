const std = @import("std");
const StatsAllocator = @import("../StatsAllocator.zig");
const trace = @import("../../trace/trace.zig");
const testing = std.testing;

const io = testing.io;
const Allocator = std.mem.Allocator;

/// A clock that goes up by one millisecond at each read.
const TestClock = struct {
    var time_ns: i64 = 0;
    var vtable: std.Io.VTable = undefined;

    fn testIo() std.Io {
        vtable = io.vtable.*;
        vtable.now = now;
        time_ns = 0;
        return .{ .userdata = io.userdata, .vtable = &vtable };
    }

    fn now(_: ?*anyopaque, _: std.Io.Clock) std.Io.Timestamp {
        defer time_ns += std.time.ns_per_ms;
        return .{ .nanoseconds = time_ns };
    }
};

/// Allocates as a call site with a chosen return address. It is not inlined, and
/// it has one call into the allocator, so the sites of a test are the same in
/// each build mode. A loop that the compiler unrolls would give more addresses.
noinline fn allocateAt(gpa: Allocator, len: usize, site_address: usize) ![]u8 {
    const memory = gpa.rawAlloc(len, .@"1", site_address) orelse return error.OutOfMemory;
    return memory[0..len];
}

fn small(gpa: Allocator) ![]u8 {
    return allocateAt(gpa, 10, 0x1000);
}

fn large(gpa: Allocator) ![]u8 {
    return allocateAt(gpa, 1000, 0x2000);
}

test "each site has its count, bytes, live bytes and peak, the most bytes first" {
    var stats: StatsAllocator = .init(testing.allocator, testing.allocator, io, .{});
    defer stats.deinit();
    const gpa = stats.allocator();

    var blocks: [3][]u8 = undefined;
    for (&blocks) |*block| block.* = try small(gpa);
    const big = try large(gpa);
    gpa.free(blocks[0]);
    gpa.free(blocks[1]);
    gpa.free(big);

    const sites = try stats.sortedSites(testing.allocator);
    defer testing.allocator.free(sites);
    try testing.expectEqual(2, sites.len);

    try testing.expectEqual(1, sites[0].count);
    try testing.expectEqual(1000, sites[0].total_bytes);
    try testing.expectEqual(0, sites[0].live_bytes);
    try testing.expectEqual(1000, sites[0].peak_bytes);

    try testing.expectEqual(3, sites[1].count);
    try testing.expectEqual(30, sites[1].total_bytes);
    try testing.expectEqual(10, sites[1].live_bytes);
    try testing.expectEqual(30, sites[1].peak_bytes);
    try testing.expectEqual(2, sites[1].freed_count);
    try testing.expectEqual(2, sites[1].stack().len);

    gpa.free(blocks[2]);
}

test "the lifetime is from the allocation to the free" {
    var stats: StatsAllocator = .init(testing.allocator, testing.allocator, TestClock.testIo(), .{});
    defer stats.deinit();
    const gpa = stats.allocator();

    var blocks: [2][]u8 = undefined;
    for (&blocks) |*block| block.* = try small(gpa);
    // The clock reads are at 0 and 1 ms for the starts, then 2 and 3 ms.
    for (blocks) |block| gpa.free(block);

    const sites = try stats.sortedSites(testing.allocator);
    defer testing.allocator.free(sites);
    try testing.expectEqual(4 * std.time.ns_per_ms, sites[0].lifetime_total_ns);
    try testing.expectEqual(2 * std.time.ns_per_ms, sites[0].lifetime_max_ns);
}

test "a change of size stays with its site, and is not an allocation" {
    var stats: StatsAllocator = .init(testing.allocator, testing.allocator, io, .{});
    defer stats.deinit();
    const gpa = stats.allocator();

    var list: std.ArrayList(u64) = .empty;
    defer list.deinit(gpa);
    for (0..10_000) |item| try list.append(gpa, item);

    const sites = try stats.sortedSites(testing.allocator);
    defer testing.allocator.free(sites);
    var live_bytes: u64 = 0;
    var total_bytes: u64 = 0;
    for (sites) |site| {
        live_bytes += site.live_bytes;
        total_bytes += site.total_bytes;
    }
    try testing.expectEqual(list.capacity * @sizeOf(u64), live_bytes);
    try testing.expect(total_bytes >= live_bytes);

    list.shrinkAndFree(gpa, 1);
    const after = try stats.sortedSites(testing.allocator);
    defer testing.allocator.free(after);
    live_bytes = 0;
    for (after) |site| live_bytes += site.live_bytes;
    try testing.expectEqual(list.capacity * @sizeOf(u64), live_bytes);
}

noinline fn shared(gpa: Allocator) ![]u8 {
    const block = try gpa.alloc(u8, 10);
    // Keeps the call above from a tail call, which has no frame of this function.
    std.mem.doNotOptimizeAway(block.ptr);
    return block;
}

noinline fn firstCaller(gpa: Allocator) ![]u8 {
    const block = try shared(gpa);
    std.mem.doNotOptimizeAway(block.ptr);
    return block;
}

noinline fn secondCaller(gpa: Allocator) ![]u8 {
    const block = try shared(gpa);
    std.mem.doNotOptimizeAway(block.len);
    return block;
}

test "more frames tell two callers of one function apart" {
    // A build without debug info, as in `toolsx mutate`, reads no stack traces.
    if (!std.options.allow_stack_tracing) return error.SkipZigTest;

    var stats: StatsAllocator = .init(testing.allocator, testing.allocator, io, .{ .stack_depth = 4 });
    defer stats.deinit();
    const gpa = stats.allocator();

    gpa.free(try firstCaller(gpa));
    gpa.free(try secondCaller(gpa));

    const sites = try stats.sortedSites(testing.allocator);
    defer testing.allocator.free(sites);
    try testing.expectEqual(2, sites.len);
    for (sites) |site| try testing.expect(site.stack().len > 1);
}

test "two allocations in one function are two sites, in each build mode" {
    var stats: StatsAllocator = .init(testing.allocator, testing.allocator, io, .{});
    defer stats.deinit();
    const gpa = stats.allocator();
    const first = try gpa.alloc(u8, 10);
    defer gpa.free(first);
    const second = try gpa.alloc(u8, 20);
    defer gpa.free(second);

    const sites = try stats.sortedSites(testing.allocator);
    defer testing.allocator.free(sites);
    try testing.expectEqual(2, sites.len);
}

noinline fn reportSmall(gpa: Allocator) ![]u8 {
    return gpa.alloc(u8, 10);
}

noinline fn reportLarge(gpa: Allocator) ![]u8 {
    return gpa.alloc(u8, 1000);
}

test "the report has the figures and the source line of each site" {
    // A build without debug info, as in `toolsx mutate`, reads no stack traces.
    if (!std.options.allow_stack_tracing) return error.SkipZigTest;

    var stats: StatsAllocator = .init(testing.allocator, testing.allocator, io, .{ .stack_depth = 4 });
    defer stats.deinit();
    const gpa = stats.allocator();
    // A `noinline` caller keeps a line of this file in the stack in each mode.
    const blocks = [_][]u8{ try reportSmall(gpa), try reportLarge(gpa) };
    defer for (blocks) |block| gpa.free(block);

    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try stats.writeReport(&out.writer, .{ .sites_max = 1 });
    const report = out.written();

    try testing.expect(std.mem.find(u8, report, "allocation sites: 2") != null);
    try testing.expect(std.mem.find(u8, report, "1000 bytes in 1 allocations") != null);
    try testing.expect(std.mem.find(u8, report, "10 bytes in 1 allocations") == null);
    try testing.expect(std.mem.find(u8, report, "stats_test.zig") != null);
}

test "with no memory for the tables, the program still gets its memory" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 0 });
    var stats: StatsAllocator = .init(testing.allocator, failing.allocator(), io, .{});
    defer stats.deinit();
    const gpa = stats.allocator();

    const block = try small(gpa);
    const bigger = try gpa.realloc(block, 20);
    gpa.free(bigger);

    try testing.expect(stats.untrackedCount() >= 1);
}

test "with tracing off, a trace counter takes no space" {
    if (trace.enabled) return error.SkipZigTest;

    try testing.expectEqual(0, @sizeOf(trace.Counter));
    try testing.expectEqual(0, @sizeOf(@FieldType(StatsAllocator, "trace_counter")));
    try testing.expectEqual(0, @sizeOf(@FieldType(StatsAllocator, "traced_bytes")));
}

fn allocateMany(gpa: Allocator) void {
    for (0..200) |_| {
        const block = small(gpa) catch return;
        gpa.free(block);
    }
}

test "threads can share it" {
    var stats: StatsAllocator = .init(testing.allocator, testing.allocator, io, .{});
    defer stats.deinit();

    var threads: [4]std.Thread = undefined;
    for (&threads) |*thread| thread.* = try std.Thread.spawn(.{}, allocateMany, .{stats.allocator()});
    for (threads) |thread| thread.join();

    const sites = try stats.sortedSites(testing.allocator);
    defer testing.allocator.free(sites);
    var count: u64 = 0;
    var live_bytes: u64 = 0;
    for (sites) |site| {
        count += site.count;
        live_bytes += site.live_bytes;
    }
    try testing.expectEqual(800, count);
    try testing.expectEqual(0, live_bytes);
}
