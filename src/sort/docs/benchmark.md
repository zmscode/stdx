# Benchmarks of stdx.sort

`select` of the median against a full sort with `std.mem.sortUnstable`. The input
is in [`examples/sort_speed.zig`](../../../examples/sort_speed.zig): 1,000,000
random `u64` values. Each time is the median of 21 calls.

## Conditions

- Computer: Apple M6, 16 GiB of memory, macOS 27.0.1
- Zig: 0.17.1
- Build mode: ReleaseFast
- Date: 2027-01-02

Command:

```bash
zig build sort-speed -Doptimize=ReleaseFast
```

Other programs ran at the same time, with a load average of 6 to 14. Three runs
gave almost the same times. The tables give the second run.

## Times

| Case                   | Time    |
| ---------------------- | ------- |
| `select`               | 6.7 ms  |
| `std.mem.sortUnstable` | 22.5 ms |
