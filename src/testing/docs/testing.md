# stdx.testing

Test helpers that `std.testing` does not have.

## When to use it

- You want a test on many random inputs, with a short input for a failure.
- You compare a long text with a file, and you want to write that file again easily.
- You look for a use of freed memory or a read past the end.
- You give real bytes to a fuzz test that reads with `Smith.slice`.

## What is in it

### Random inputs

- `check`: runs a test body on random inputs, and makes a failed input shorter.
- `Gen`: makes the values of one run.
- `CheckOptions`: sets the number of runs.

### Snapshots

- `expectFile`: compares a text with the text of a file.
- `SnapshotError`: the errors of `expectFile`.
- `snapshot_size_max`: the limit of a snapshot file.

### Memory and fuzz inputs

- `GuardAllocator`: stops the program at a use of freed memory.
- `corpus`: adds the length that `Smith` reads from each corpus entry.

## Defaults

- Number of random runs: 1000 runs. Set `CheckOptions.runs`.
- Seed of the first run: `std.testing.random_seed`. Set it with `--seed`.
- Steps of a `Gen.more` loop: 31 on average. A caller cannot change it.
- Edits that make an input shorter: 5000 tries. The value is `shrink_tries_max` in
  `check.zig`, and a caller cannot change it.
- Limit of a snapshot file: 16 MiB. A file of this size is too large. A caller
  cannot change it.
- Snapshot update: off. Set the build option `-Dsnapshot_update`.
- Allocations of one `GuardAllocator`: 10,000. Set
  `Options.allocation_count_max`.

## Configuration

- The build option `-Dsnapshot_update`: a boolean, off by default. With it on,
  `expectFile` writes the file, makes its directories and passes.

## Behaviour

### Memory and ownership

- `check` and `expectFile` use `std.testing.allocator`.
- `GuardAllocator` gets its list of allocations from
  `std.heap.page_allocator`, and its blocks from `mmap`.
- The slice of `Gen.slice` points into the buffer of the caller.
- `corpus` makes its entries at compile time. Do not free them.

### Threads

Threads can share a `GuardAllocator`. A `Gen` is for one run of one test body.

### Platforms

`GuardAllocator` needs macOS or Linux. It does not compile for Windows.

### Panics

- `GuardAllocator` stops the program at a use of freed memory. This is its
  purpose.
- It panics when it cannot block freed memory.
- `GuardAllocator.init` needs an `allocation_count_max` above 0.
- `Gen.index` needs a length above 0.
- `Gen.intRangeAtMost` needs `at_least` not above `at_most`.

A safe build stops when one of the last three is false.

### Cost

- `check` runs the body for each random input, then once for the fuzz test.
- Each allocation of `GuardAllocator` is a system call, and uses at least two
  pages of addresses.
- `expectFile` blocks while it reads or writes the file.

## Design

`Gen` records each decision as one integer. A replay of the list repeats the run.
Thus `check` can delete parts of the list and lower the numbers, and it needs no
shrink code for each type. Choice 0 is the most simple value.

`GuardAllocator` gives each allocation its own pages, and one page after them with
no access. `free` ends the access and keeps the addresses. Thus the hardware
stops the program at the bad line.

## Limits

- Call these helpers from a test only.
- A panic in a test body stops the process, so `check` cannot shorten its input.
- Random inputs often miss a bug that needs one exact number in a large range.
- `GuardAllocator` works on macOS and Linux only. It uses at least two pages of
  addresses for each allocation.
- `GuardAllocator` does not find a use of memory after an arena reset.
