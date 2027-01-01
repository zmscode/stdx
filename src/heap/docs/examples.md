# Examples of stdx.heap

Each block is a complete program. `zig build test` compiles it.

## Give a request a memory budget

A server handles a request. The request has a limit of 1 MiB. Its temporary
memory goes back at the end.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    // The headers of the request. Give a content length as the first argument.
    const length_text = if (arguments.len > 1) arguments[1] else "512";

    // The budget counts each byte that the arena gets.
    var budget: stdx.heap.CountingAllocator = .initLimit(init.gpa, 1024 * 1024);
    var arena: stdx.heap.BumpArenaAllocator = .initOptions(budget.allocator(), .{
        .chunk_size_min = 4096,
    });
    defer arena.deinit();

    var headers: stdx.heap.Dict = .init(arena.allocator());
    defer headers.deinit();
    try headers.putAll(&.{ .{ "host", "::1" }, .{ "content-length", length_text } });

    const length = try headers.getAs(usize, "content-length") orelse 0;
    // A request above the budget gets an error, not more memory.
    const body = arena.allocator().alloc(u8, length) catch |err| switch (err) {
        error.OutOfMemory => {
            std.debug.print("request refused: {d} bytes is above the budget\n", .{length});
            return;
        },
    };
    std.debug.print("body: {d} bytes, peak: {d} bytes, refused: {d}\n", .{
        body.len, budget.peakSize(), budget.refusedCount(),
    });
}
```

## Prove that a program allocates only at startup

A worker gets its buffers first. Then it locks the allocator. Messages come from
a fixed pool, and temporary text comes from a scope arena.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var startup: stdx.heap.StartupAllocator = .init(init.gpa);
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

    var sent_size: usize = 0;
    for (0..100) |number| {
        const scope = scratch.scope();
        defer scope.end(); // frees the text of this turn

        const text = try std.fmt.allocPrint(scratch.allocator(), "job {d}", .{number});
        const message = try messages.create(text.len);
        defer messages.destroy(message);
        @memcpy(message, text);
        sent_size += message.len;
    }

    std.debug.print("sent {d} bytes, live messages: {d}, refused allocations: {d}\n", .{
        sent_size, messages.liveCount(), startup.refusedCount(),
    });
}
```

## Find the call sites that allocate the most

A program records each allocation, then writes a report.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var stats: stdx.heap.StatsAllocator = .init(init.gpa, std.heap.page_allocator, init.io, .{
        .stack_depth = 8,
    });
    defer stats.deinit();

    // The work to measure.
    const index = try stats.allocator().alloc(u8, 4096);
    stats.allocator().free(index);

    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stats.writeReport(&out.interface, .{ .sites_max = 5 });
    try out.interface.flush();
}
```
