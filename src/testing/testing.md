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

## Example

A test checks a run-length encoder on random inputs.

```zig
fn roundTrip(_: void, gen: *stdx.testing.Gen) !void {
    // A list of up to 32 bytes. A shorter list is easier to read after a failure.
    var buffer: [32]u8 = undefined;
    const text = gen.slice(u8, &buffer);

    var packed_buffer: [64]u8 = undefined;
    var out: [32]u8 = undefined;
    // `encode` and `decode` are the code under test.
    const result = decode(encode(text, &packed_buffer), &out);

    try std.testing.expectEqualSlices(u8, text, result);
}

test "round trip" {
    try stdx.testing.check({}, roundTrip, .{});
}
```

## Defaults

- Number of random runs: 1000 runs. Set `CheckOptions.runs`.
- Seed of the first run: `std.testing.random_seed`. Set it with `--seed`.
- Edits that make an input shorter: 5000 tries. The value is `shrink_tries_max` in
  `check.zig`, and a caller cannot change it.
- Limit of a snapshot file: 16 MiB. A file of this size is too large. A caller
  cannot change it.
- Snapshot update: off. Give `-Dsnapshot_update` to the build.
- Allocations of one `GuardAllocator`: 10,000. Set
  `Options.allocation_count_max`.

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
