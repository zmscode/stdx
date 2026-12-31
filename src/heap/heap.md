# stdx.heap

Allocators that `std.heap` does not have, and a dictionary of strings.

## When to use it

- You must prove that a program allocates only during its startup.
- You must know or limit the memory that a part of a program uses.
- You make and remove byte blocks of a few sizes, within a fixed buffer.
- You allocate many short-lived items, and free them together.
- You collect settings, headers or variables as text.

## What is in it

### `StartupAllocator`

- Use it for a server or a game loop that must not allocate after startup.
- Call `lock` after the setup. A later allocation gets `error.OutOfMemory`.
- Do not use it when the work of the program needs new memory.

### `CountingAllocator`

- Use it to measure the peak memory and the allocations of a task, or to give
  a task a budget.
- Use `std.testing.allocator` to find leaks in a test.
- Use `std.heap.DebugAllocator` to find the source of a leak.

### `SizeClassPool`

- Byte blocks of a few sizes from your buffer, such as messages or packets.
- Use it when blocks end in any order. An arena cannot free one block.
- Use `std.heap.MemoryPool` when all items have one type.
- Use `stdx.mem.SlotMap` when other code must hold a handle that stays safe.

### `BumpArenaAllocator`

- An arena for one thread, such as one parser or one worker.
- Use it when small allocations are a large part of the work.
- Use `std.heap.ArenaAllocator` when threads share the arena, or when you are
  not sure.

### `ScopeArenaAllocator`

- An arena in your buffer, with `scope` and `ref`.
- Use it for temporary memory in nested steps, with a fixed limit.
- Use `std.heap.FixedBufferAllocator` when you free everything at one time.
- Use one of the other arenas when you do not know the size.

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

`StartupAllocator` and `CountingAllocator` wrap a child allocator, so you can put
one on top of the other.

`BumpArenaAllocator` does not use atomic operations. On an Apple M6 with Zig
0.17.1 and ReleaseFast, one small allocation took about 0.8 ns. It took about
3 ns with `std.heap.ArenaAllocator`. The work was 4000 allocations of 8 to 64
bytes, then a reset.

`SizeClassPool` keeps a list of free blocks for each class. A free block holds
its own list node.

`ScopeArenaAllocator` gives each scope a number. A `Ref` keeps the number of its
scope, so it finds an ended scope also in ReleaseFast.

`StartupAllocator` returns an error and counts the refusal. The allocator of
TigerBeetle, which gave the idea, uses an assertion. ReleaseFast removes an
assertion, and the refusal stays in all build modes.

An arena holds the strings of `Dict`, so an old slice stays valid. `std.BufMap`
frees the old value at once, and has no order.

## Limits

- Call `lock` and `unlock` while no other thread uses the allocator.
- A `free` while locked stops a safe build only.
- `SizeClassPool` does not find a block that you destroy two times.
- A plain slice from a `ScopeArenaAllocator` has no check. Only a `Ref` has one.
- A list of an outer scope must not grow in an inner scope. A safe build finds
  this, but not for the first allocation of an empty list.
- `BumpArenaAllocator`, `ScopeArenaAllocator`, `SizeClassPool` and `Dict` are
  for one thread at a time.
- The memory of a `Dict` grows with each change of a value, and `remove` moves
  the entries after the removed one. It has no limit on its size.
- `CountingAllocator` counts the requested sizes, and not the memory of the child.
