# Examples of stdx.debug

Each block is a complete program. `zig build test` compiles it.

## Check a queue with fixed slots

A queue checks its size when the program is built. It checks each index and count
when the program runs.

```zig
const std = @import("std");
const stdx = @import("stdx");

const capacity = 8;

const Queue = struct {
    slots: [capacity]u32 = undefined,
    used_count: usize = 0,

    fn push(queue: *Queue, value: u32) void {
        // The caller must not push to a full queue.
        stdx.debug.guard(queue.used_count < capacity, @src());
        queue.slots[queue.used_count] = value;
        queue.used_count += 1;
        // Only a bug in this code can break this fact.
        stdx.debug.internalAssert(queue.used_count <= capacity, "{d} slots used", .{queue.used_count});
    }
};

pub fn main(init: std.process.Init) !void {
    // The size is known at compile time, so a bad size stops the build.
    stdx.debug.assertComptime(capacity > 0, "a queue needs slots", .{});

    var arguments = try init.minimal.args.iterateAllocator(init.arena.allocator());
    _ = arguments.skip();

    var queue: Queue = .{};
    // Each argument is a number. Bad input is an error, not a failed assertion.
    while (arguments.next()) |text| {
        if (queue.used_count == capacity) return error.QueueFull;
        queue.push(try std.fmt.parseInt(u32, text, 10));
    }
    if (queue.used_count == 0) queue.push(7);

    stdx.debug.assert(queue.used_count > 0, "expected items, got {d}", .{queue.used_count});
    std.debug.print("{d} items, first: {d}\n", .{ queue.used_count, queue.slots[0] });
}
```
