# Benchmarks of stdx.grammars.csv

The speed of `Reader` and `Writer`. The texts are in
[`examples/csv_speed.zig`](../../../../examples/csv_speed.zig).

## Conditions

- Computer: Apple M6, 16 GiB of memory, macOS 27.0.1
- Zig: 0.17.1
- Build mode: ReleaseFast
- Date: 2027-01-02
- Other programs ran at the same time. A time can differ by 15 % between runs.

Command:

```bash
zig build csv-speed -Doptimize=ReleaseFast
```

The command gives the shortest of 25 runs. Each time here is the shortest from 2
calls of the command or more.

## Read

The old reader took one byte at a time. It was measured on the same day.

| Text                | Bytes      | Old reader | Reader   | Read speed | Faster |
| ------------------- | ---------- | ---------- | -------- | ---------- | ------ |
| Short fields        | 1,800,000  | 2,640 us   | 1,091 us | 1,649 MB/s | 2.4x   |
| Long fields         | 14,800,000 | 21,828 us  | 1,069 us | 13.8 GB/s  | 20x    |
| Quoted fields       | 4,500,000  | 6,310 us   | 5,768 us | 780 MB/s   | 1.1x   |
| One quoted field    | 2,800,000  | 4,172 us   | 1,685 us | 1,661 MB/s | 2.5x   |
| Small source buffer | 1,800,000  | 2,990 us   | 1,335 us | 1,348 MB/s | 2.2x   |
| Records             | 2,466,792  | 4,692 us   | 2,073 us | 1,189 MB/s | 2.3x   |

## Write

| Text             | Write    | Write speed |
| ---------------- | -------- | ----------- |
| Short fields     | 1,835 us | 980 MB/s    |
| Long fields      | 5,011 us | 2,953 MB/s  |
| Quoted fields    | 2,535 us | 1,775 MB/s  |
| One quoted field | 2,163 us | 1,294 MB/s  |

## The texts

- Each text has 100,000 rows.
- A short row has 8 fields of 1 or 2 bytes.
- A long row has 2 fields of about 73 bytes.
- Each field of a quoted row has quotes. One quoted field is a short row with one
  such field at its end.
- The small source buffer holds 64 bytes, and reads the short fields.
- A record is a struct of a text, two numbers and a `bool`.
