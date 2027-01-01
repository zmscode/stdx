# Benchmarks of stdx.zon

`parse` against `std.zon.parse.fromSlice`. The texts are in
[`examples/zon_speed.zig`](../../../examples/zon_speed.zig).

## Conditions

- Computer: Apple M6, 16 GiB of memory, macOS 27.0.1
- Zig: 0.17.1
- Build mode: ReleaseFast
- Date: 2027-01-02

Command:

```bash
zig build zon-speed -Doptimize=ReleaseFast
```

## Texts

| Text         | `std.zon`    | `parse`    | Faster |
| ------------ | ------------ | ---------- | ------ |
| Small config | 787 ns       | 98 ns      | 8.0x   |
| 5000 records | 1,634,266 ns | 239,695 ns | 6.8x   |
| 5000 shapes  | 3,258,515 ns | 586,382 ns | 5.6x   |
