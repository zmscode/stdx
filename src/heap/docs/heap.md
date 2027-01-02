# stdx.heap

Allocators that `std.heap` does not have, and a dictionary of strings.

## When to use it

- You must prove that a program allocates only during its startup.
- You must know or limit the memory that a part of a program uses.
- You want to know which lines allocate the most, and for how long.
- You make and remove byte blocks of a few sizes, within a fixed buffer.
- You allocate many short-lived items, and free them together.
- You collect settings, headers or variables as text.

## What is in it

### `StartupAllocator`

- Use it for a server or a game loop that must not allocate after startup.
- `State` tells what the allocator permits now.
- Call `lock` after the setup. A later allocation gets `error.OutOfMemory`.
- Do not use it when the work of the program needs new memory.

### `CountingAllocator`

- Use it to measure the peak memory and the allocations of a task, or to give
  a task a budget.
- Use `std.testing.allocator` to find leaks in a test.
- Use `std.heap.SafeAllocator` to find the source of a leak.

### `StatsAllocator`

- Use it to find the call sites with the most bytes, and the lifetimes of their
  blocks.
- `writeReport` shows the sites with their source lines.
- `Options.trace_counter` shows the live bytes over time in `stdx.trace`.
- `sortedSites` gives the figures of each site.
- `Site` holds the figures of one call site.
- `Options` sets the stack depth.
- `stack_depth_max` is the largest stack depth.
- `ReportOptions` limits the sites of a report.
- `ReportError` tells why a report failed.
- `frames_max` is the most addresses of one site.
- Set `stack_depth` above 1 when a site is inside a container.
- Use `std.heap.SafeAllocator` to find leaks, and
  `stdx.testing.GuardAllocator` to find use of freed memory.
- Do not leave it in a release. It takes a lock for each call.

### `SizeClassPool`

- Byte blocks of a few sizes from your buffer, such as messages or packets.
- Use it when blocks end in any order. An arena cannot free one block.
- Use `std.heap.MemoryPool` when all items have one type.
- Use `stdx.mem.SlotMap` when other code must hold a handle that stays safe.

### `BumpArenaAllocator`

- An arena for one thread, such as one parser or one worker.
- `Options` sets the sizes of its chunks.
- `ResetMode` tells `reset` to keep the chunks or to free them.
- Use it when small allocations are a large part of the work.
- Use `std.heap.ArenaAllocator` when threads share the arena, or when you are
  not sure.

### `ScopeArenaAllocator`

- An arena in your buffer, with `scope` and `ref`.
- `Scope` is an open part of the arena, which `end` frees.
- `Ref` is a value that is null after its scope ends.
- `scope_depth_max` is the most open scopes.
- `poison_byte` fills freed memory in a safe build.
- Use it for temporary memory in nested steps, with a fixed limit.
- Use `std.heap.FixedBufferAllocator` when you free everything at one time.
- Use one of the other arenas when you do not know the size.

### `Dict`

- Strings by key, in the order of insertion. One `deinit` frees everything.
- `put` and `putAll` copy the strings.
- `Pair` is one key and value for `putAll`.
- `get` and `has` read the strings.
- `getAs` reads a number, a boolean or an enum.
- `GetError` tells why `getAs` failed.
- A slice from `get` stays valid after `put` and `remove`.
- Use it for settings and variables. Use `std.StringHashMapUnmanaged` for a
  cache or for other types of value.

## Defaults

- `BumpArenaAllocator.Options.chunk_size_min`: 64 KiB. Set it in `initOptions`.
- `BumpArenaAllocator.Options.chunk_size_max`: 4 MiB. Set it in `initOptions`.
- `CountingAllocator.init`: no limit on the live bytes. Use `initLimit` to set one.
- `StartupAllocator.init`: the state `open`. `lock` changes it.
- `StatsAllocator.Options.stack_depth`: 1 address. Set up to
  `stack_depth_max`, which is 16.
- `StatsAllocator.Options.trace_counter`: `null`, so there is no graph. Set a
  counter of `stdx.trace`.
- `StatsAllocator.ReportOptions.sites_max`: 20 sites. Set the field.
- `ScopeArenaAllocator.scope_depth_max`: 15 open scopes. You cannot change it.
- `ScopeArenaAllocator.poison_byte`: `0xAA`. You cannot change it.

## Configuration

- The build option `-Dtrace`: a boolean, off by default. With it on,
  `stdx.trace` records events. `StatsAllocator` then sends its total live
  bytes to `Options.trace_counter`. With it off, the counter takes no space and
  no code.

To see memory over time, give `StatsAllocator.Options.trace_counter` a counter,
such as `.named("index bytes")`. Start the trace with `stdx.trace.start` and
write it with `stdx.trace.writeFile`.
[Perfetto](https://ui.perfetto.dev/) shows the counter as a graph. It adds
`value` to the name.

- Give each `StatsAllocator` its own name. Two with one name write to one graph,
  which then jumps between their totals.
- The counter is off by default, because each change is one event. An allocation
  and its free are two events, so 32 768 pairs on one thread fill its ring, and
  its older spans are lost. `stdx.trace.overwrittenCount` tells how many events
  were lost. A larger `events_per_thread` in `stdx.trace.Options` keeps more.

## Behaviour

### Memory and ownership

- The wrappers `StartupAllocator`, `CountingAllocator` and `StatsAllocator` get
  all memory of the program from their child allocator.
- `StatsAllocator` puts its tables in `table_gpa`. `deinit` frees the tables,
  and not the blocks that are still live.
- `sortedSites` returns a copy. The caller frees it.
- `SizeClassPool` and `ScopeArenaAllocator` use the buffer of the caller only.
  They never allocate.
- `BumpArenaAllocator` gets chunks from its child. A `free` does nothing.
- `Dict` copies each key and value. `deinit` frees everything.
- A `resize` of the arenas changes the last allocation in place. Their `remap`
  never moves memory.

### Threads

- `CountingAllocator` uses atomic values. It is as safe as its child.
- `StatsAllocator` takes a lock for each call, also around the call to the child.
- `StartupAllocator` is as safe as its child. Its `state` has no lock.
- The other types are for one thread at a time.

### Panics

A failed precondition uses `std.debug.assert`. It stops a safe build. In
ReleaseFast and ReleaseSmall, the result is undefined. These are the
preconditions:

- `lock` needs the state `open`, and `unlock` needs the state `locked`.
- A `free` of a `StartupAllocator` must not happen in the state `locked`.
- `StatsAllocator.Options.stack_depth` is from 1 to `stack_depth_max`.
- `BumpArenaAllocator.Options.chunk_size_min` is above 0 and not above
  `chunk_size_max`.
- The size of `SizeClassPool.create` is above 0.
- The block of `SizeClassPool.destroy` is from this pool, and a block is live.
- At most `scope_depth_max` scopes are open. Scopes end in the opposite order
  of their start.

A list of classes that is empty, has a 0 or does not increase stops the build.

### Errors and cost

- A refused request gives `error.OutOfMemory`.
- `StatsAllocator` keeps a table entry for each live block. A `stack_depth`
  above 1 reads the stack at each allocation.
- `writeReport` reads the debug info of the program, which takes time and
  memory.
- `Dict.remove` takes time that grows with the number of keys.

## Design

`StartupAllocator` and `CountingAllocator` wrap a child allocator, so you can put
one on top of the other.

`StatsAllocator` names a site by two addresses: the one that `std` passes on,
and the one of the call into the allocator. The compiler often inlines
`Allocator.alloc`, so the first alone is the caller of the function that
allocates. Two allocations in one function would then be one site. Both addresses
are free to read.

On an Apple M6 with macOS and ReleaseSafe, one `alloc` and `free` of 32 bytes
took 10 ns with `std.heap.smp_allocator`. It took 95 ns with a depth of 1, and
690 ns with a depth of 8.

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
- In ReleaseFast and ReleaseSmall, the growth of memory of an outer scope is
  undefined behaviour.
- A list of an outer scope must not grow in an inner scope. A safe build finds
  this, but not for the first allocation of an empty list.
- `BumpArenaAllocator`, `ScopeArenaAllocator`, `SizeClassPool` and `Dict` are
  for one thread at a time.
- The memory of a `Dict` grows with each change of a value, and `remove` moves
  the entries after the removed one. It has no limit on its size.
- `CountingAllocator` counts the requested sizes, and not the memory of the child.
- `StatsAllocator` also counts requested sizes, and holds its lock while the
  child works. Its sites have no names when the program has no debug info.
- On macOS, the report of an optimised build can miss the line that allocated,
  because `std` does not read inlined lines there. Read lines in a Debug build.
- A loop that the compiler unrolls can give one line more than one site.
