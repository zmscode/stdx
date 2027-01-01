# Examples of stdx.heap

Each block is a complete test. `zig build test` compiles and runs it.

## Give a request a memory budget

A server handles a request. The request has a limit of 1 MiB. Its temporary
memory goes back at the end.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "give a request a memory budget" {
    // The budget counts each byte that the arena gets.
    var budget: stdx.heap.CountingAllocator = .initLimit(std.testing.allocator, 1024 * 1024);
    var arena: stdx.heap.BumpArenaAllocator = .initOptions(budget.allocator(), .{
        .chunk_size_min = 4096,
    });
    defer arena.deinit();

    var headers: stdx.heap.Dict = .init(arena.allocator());
    defer headers.deinit();
    try headers.putAll(&.{ .{ "host", "::1" }, .{ "content-length", "512" } });

    const length = try headers.getAs(usize, "content-length") orelse 0;
    const body = try arena.allocator().alloc(u8, length);
    try std.testing.expectEqual(512, body.len);

    // A request above the budget gets an error, not more memory.
    try std.testing.expectError(error.OutOfMemory, arena.allocator().alloc(u8, 2 * 1024 * 1024));
    try std.testing.expectEqual(1, budget.refusedCount());
    try std.testing.expect(budget.peakSize() <= 1024 * 1024);
}
```

## Prove that a program allocates only at startup

A worker gets its buffers first. Then it locks the allocator. Messages come from
a fixed pool, and temporary text comes from a scope arena.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "allocate only at startup" {
    var startup: stdx.heap.StartupAllocator = .init(std.testing.allocator);
    const gpa = startup.allocator();

    // The startup: all memory of the worker.
    const message_memory = try gpa.alloc(u8, 4096);
    defer gpa.free(message_memory);
    const scratch_memory = try gpa.alloc(u8, 1024);
    defer gpa.free(scratch_memory);

    var messages: stdx.heap.SizeClassPool(&.{ 64, 256 }) = .init(message_memory);
    var scratch: stdx.heap.ScopeArenaAllocator = .init(scratch_memory);

    startup.lock();
    // `unlock` runs before the two `free` calls, which are then permitted.
    defer startup.unlock();

    for (0..100) |number| {
        const scope = scratch.scope();
        defer scope.end(); // frees the text of this turn

        const text = try std.fmt.allocPrint(scratch.allocator(), "job {d}", .{number});
        const message = try messages.create(text.len);
        defer messages.destroy(message);
        @memcpy(message, text);
    }

    try std.testing.expectEqual(0, messages.liveCount());
    try std.testing.expectEqual(0, startup.refusedCount());
}
```

## Find the call sites that allocate the most

A test records each allocation, then reads the figures and writes a report.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "find the call sites that allocate the most" {
    const gpa = std.testing.allocator;
    var stats: stdx.heap.StatsAllocator = .init(gpa, std.heap.page_allocator, std.testing.io, .{
        .stack_depth = 8,
    });
    defer stats.deinit();

    const index = try stats.allocator().alloc(u8, 4096);
    stats.allocator().free(index);

    const sites = try stats.sortedSites(gpa);
    defer gpa.free(sites);
    try std.testing.expectEqual(4096, sites[0].total_bytes);
    try std.testing.expectEqual(0, sites[0].live_bytes);

    var report: std.Io.Writer.Allocating = .init(gpa);
    defer report.deinit();
    try stats.writeReport(&report.writer, .{ .sites_max = 5 });
    try std.testing.expect(std.mem.startsWith(u8, report.written(), "allocation sites: 1"));
    try std.testing.expectEqual(0, stats.untrackedCount());
}
```
