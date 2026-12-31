# stdx.heap

Allocators that `std.heap` does not have, and a dictionary of strings.

## When to use it

- You must prove that a program allocates only during its startup.
- You must know or limit the memory that a part of a program uses.
- You collect settings, headers or variables as text.

## What is in it

### `StartupAllocator`

- Use it for a server or a game loop that must not allocate after startup.
- Call `lock` after the setup. A later allocation gets `error.OutOfMemory`.
- Do not use it when the work of the program needs new memory.

### `CountingAllocator`

- Use it to measure the peak memory of a task, or to give a task a budget.
- Use `std.testing.allocator` to find leaks in a test.
- Use `std.heap.DebugAllocator` to find the source of a leak.

### `Dict`

- Strings by key, in the order of insertion. One `deinit` frees everything.
- `put` and `putAll` copy the strings. `get`, `getAs` and `has` read them.
- A slice from `get` stays valid after `put` and `remove`.
- Use it for settings and variables. Use `std.StringHashMapUnmanaged` for a
  cache or for other types of value.

## Example

```zig
// Each request can use 1 MiB.
var budget: stdx.heap.CountingAllocator = .initLimit(gpa, 1024 * 1024);
try handleRequest(budget.allocator());
std.log.info("peak: {d} bytes", .{budget.peakSize()});

// Settings as text. A number is read when you need it.
var dict: stdx.heap.Dict = .init(gpa);
defer dict.deinit();
try dict.put("port", "8080");
const port = try dict.getAs(u16, "port") orelse 80;
```

## Design

Both wrap a child allocator, so you can put one on top of the other.

`StartupAllocator` returns an error and counts the refusal. The allocator of
TigerBeetle, which gave the idea, uses an assertion. ReleaseFast removes an
assertion, and the refusal stays in all build modes.

An arena holds the strings of `Dict`, so an old slice stays valid. `std.BufMap`
frees the old value at once, and has no order.

## Limits

- Call `lock` and `unlock` while no other thread uses the allocator.
- A `free` while locked stops a safe build only.
- The memory of a `Dict` grows with each change of a value, and `remove` moves
  the entries after the removed one. It has no limit on its size.
- `CountingAllocator` counts the requested sizes, and not the memory of the child.
