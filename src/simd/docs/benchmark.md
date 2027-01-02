# Benchmarks of stdx.simd

`sum`, `dot` and `findAny` against a simple loop or `std`. The inputs are in
[`examples/simd_speed.zig`](../../../examples/simd_speed.zig). Each input has
65,536 items. Each time is the median of 2,001 calls.

## Conditions

- Computer: Apple M6, 16 GiB of memory, macOS 27.0.1
- Zig: 0.17.1
- Build mode: ReleaseFast
- Date: 2027-01-02

Command:

```bash
zig build simd-speed -Doptimize=ReleaseFast
```

Other programs ran at the same time, with a load average of 6 to 14. Three runs
gave almost the same times. The tables give the second run.

## Times

| Case                             | Before  | `stdx.simd` | Before is                          |
| -------------------------------- | ------- | ----------- | ---------------------------------- |
| `f32` sum                        | 36.2 µs | 2.6 µs      | a loop                             |
| `u32` sum                        | 15.3 µs | 2.2 µs      | a loop that checks each addition   |
| `f32` dot product                | 37.0 µs | 4.0 µs      | a loop                             |
| One of 4 bytes, with no match    | 16.0 µs | 1.6 µs      | `std.mem.findAny`                  |
