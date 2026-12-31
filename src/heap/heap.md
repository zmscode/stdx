# stdx.heap

Allocators that `std.heap` does not have.

## When to use it

- You must prove that a program allocates only during its startup.
- You must know or limit the memory that a part of a program uses.

## What is in it

### `StartupAllocator`

- Use it for a server or a game loop that must not allocate after startup.
- Call `lock` after the setup. A later allocation gets `error.OutOfMemory`.
- Do not use it when the work of the program needs new memory.

### `CountingAllocator`

- Use it to measure the peak memory of a task, or to give a task a budget.
- Use `std.testing.allocator` to find leaks in a test.
- Use `std.heap.DebugAllocator` to find the source of a leak.

## Example

```zig
// Each request can use 1 MiB.
var budget: stdx.heap.CountingAllocator = .initLimit(gpa, 1024 * 1024);
try handleRequest(budget.allocator());
std.log.info("peak: {d} bytes", .{budget.peakSize()});
```

## Design

Both wrap a child allocator, so you can put one on top of the other.

`StartupAllocator` returns an error and counts the refusal. The allocator of
TigerBeetle, which gave the idea, uses an assertion. ReleaseFast removes an
assertion, and the refusal stays in all build modes.

## Limits

- Call `lock` and `unlock` while no other thread uses the allocator.
- A `free` while locked stops a safe build only.
- `CountingAllocator` counts the requested sizes, and not the memory of the child.
