# stdx.sort

`std.sort` puts all items in order. These find one item of that order and do
less work.

```zig
stdx.sort.nth(u32, latencies, latencies.len * 99 / 100, {}, std.sort.asc(u32));
```

| Function | What it does                                                                        |
| -------- | ----------------------------------------------------------------------------------- |
| `nth`    | Puts the n-th smallest item at index `n`, smaller ones before it, larger ones after |
| `select` | As `nth`, and returns that item                                                     |

- Both move the items. Copy the slice first if you need the old order.
- An `n` that is not an index is a bug of the caller, and it panics.
- The arguments are those of `std.mem.sort`.

## Ideas

- A radix sort for integers, as in baskingspot. Measure it first against
  `std.mem.sortUnstable`.
