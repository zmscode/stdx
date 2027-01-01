# stdx.mem

Operations on slices and bytes that `std.mem` does not have.

## When to use it

- You keep references to objects that other code can remove.
- You need the first or last items of a list, or lines of a text.
- You copy or fill many short ranges, and you do not know the lengths at compile time.
- You show a number of bytes to a user, such as `64KiB`.

## What is in it

### Handles

- `SlotMap`: gives a handle for each value. A handle of a removed value finds nothing.

### Bytes

- `copy`: copies items to a range that does not overlap.
- `move`: copies items to a range that can overlap.
- `set`: writes one value to each item.
- `findLastNonZero`: finds the last byte that is not zero.

### Lists and text

- `head`: gives the first items of a list.
- `tail`: gives the last items of a list.
- `headLines`: gives the first lines of a text.
- `tailLines`: gives the last lines of a text.
- `lines`: iterates the lines of a text, with their numbers.
- `findWord`: finds a text that is a whole word.

### Sizes

- `ByteSize`: a number of bytes that prints with a unit.

## Example

A build tool keeps its running jobs, then reports the end of a failed log.

```zig
const Job = struct { name: []const u8 };
const Jobs = stdx.mem.SlotMap(Job);

// The caller gives the memory, so the map never allocates.
var slots: [8]Jobs.Slot = undefined;
var jobs: Jobs = .init(&slots);
const compile = try jobs.add(.{ .name = "compile" });

// The job ends. An old handle finds nothing after this.
_ = jobs.remove(compile);
std.debug.assert(jobs.get(compile) == null);

// Show only the last two lines of its output.
const output = "build main.zig\nlink\nerror: no main\n";
const end = stdx.mem.tailLines(output, 2);
std.debug.assert(std.mem.eql(u8, end, "link\nerror: no main\n"));

// A size prints with the largest unit that loses no byte.
const limit: stdx.mem.ByteSize = .kib(64);
std.debug.print("{f}\n", .{limit}); // 64KiB
```

## Defaults

- `copy`, `move` and `set`: from 128 KiB, on aarch64 with NEON, they ask the CPU
  not to keep the written bytes in the cache. A `move` that copies from the end
  does not. `set` does this only for a value whose bytes are all equal. You
  cannot change the limit.

## Design

`copy`, `move` and `set` have their own code, because a call to `memcpy` costs much
for a short range. A short range uses loads and stores that overlap, with no loop.
The code is not faster for each length. The comment at the top of `bytes.zig`
has the measured times on one machine.

`SlotMap` stores a generation number with each slot. A handle holds the slot index
and the generation, so a stale handle does not match. A slot with no more
generations stays out of use, and no handle repeats.

`ByteSize` has no rounded form. `std` has `{B}` and `{Bi}` for that.

## Limits

- `SlotMap` has a fixed capacity and is not thread-safe.
- Two maps of the same type share the handle type.
- `findWord` and the line functions work on bytes, not on Unicode characters.
- `ByteSize` holds at most the largest `u64`. To read one from text, use
  `stdx.fmt.parseByteSize`.
