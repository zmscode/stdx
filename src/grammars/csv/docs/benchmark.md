# Benchmarks of stdx.grammars.csv

The speed of `Reader` and `Writer`. The texts are in
[`examples/csv_speed.zig`](../../../../examples/csv_speed.zig). These numbers are from
before step 6 of [the plan](../../../../docs/syntax-plan.md), which changes the reader.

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

The command gives the shortest of 25 runs. Each time here is the shortest from 3
calls of the command.

## Texts

Each text has 100,000 rows.

| Text                | Bytes      | Read      | Read speed | Write    | Write speed |
| ------------------- | ---------- | --------- | ---------- | -------- | ----------- |
| Short fields        | 1,800,000  | 2,678 us  | 672 MB/s   | 1,618 us | 1,112 MB/s  |
| Long fields         | 14,800,000 | 22,033 us | 671 MB/s   | 4,829 us | 3,064 MB/s  |
| Quoted fields       | 4,500,000  | 6,325 us  | 711 MB/s   | 2,503 us | 1,797 MB/s  |
| Small source buffer | 1,800,000  | 3,031 us  | 593 MB/s   |          |             |
| Records             | 2,466,792  | 4,976 us  | 495 MB/s   |          |             |

- A short row has 8 fields of 1 or 2 bytes.
- A long row has 2 fields of about 73 bytes.
- The small source buffer holds 64 bytes, and reads the short fields.
- A record is a struct of a text, two numbers and a `bool`.
