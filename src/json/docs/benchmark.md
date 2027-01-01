# Benchmarks of stdx.json

`parse` against `std.json.parseFromSliceLeaky`. The texts are in
[`examples/json_speed.zig`](../../../examples/json_speed.zig). JSONC with no comments
has almost the same speed.

## Conditions

- Computer: Apple M6, 16 GiB of memory, macOS 27.0.1
- Zig: 0.17.1
- Build mode: ReleaseFast
- Date: 2027-01-02

Command:

```bash
zig build json-speed -Doptimize=ReleaseFast
```

Each time is the shortest of 7 runs.

## Texts

| Text                  | `std.json` | `parse`   | Faster |
| --------------------- | ---------- | --------- | ------ |
| Small config          | 22,194 us  | 5,108 us  | 4.3x   |
| Indented config       | 25,882 us  | 9,590 us  | 2.7x   |
| 5000 records          | 48,737 us  | 9,016 us  | 5.4x   |
| Indented records      | 57,087 us  | 18,575 us | 3.1x   |
| 5000 numbers          | 20,889 us  | 5,321 us  | 3.9x   |
| Exponent numbers      | 20,841 us  | 5,775 us  | 3.6x   |
| Long strings          | 25,654 us  | 2,666 us  | 9.6x   |
| Long escaped strings  | 15,145 us  | 6,878 us  | 2.2x   |
| Short escaped strings | 11,075 us  | 4,613 us  | 2.4x   |
| 5000 shapes           | 81,922 us  | 17,535 us | 4.7x   |
| Records of any type   | 79,874 us  | 28,941 us | 2.8x   |

## 200,000 documents of one line each

| Parser          | Time  |
| --------------- | ----- |
| `std.json`      | 41 ms |
| `parse`         | 9 ms  |
| `parseBorrowed` | 8 ms  |
