# stdx.sort

Selection of the n-th smallest item, which `std.sort` does not have.

## When to use it

- You want a median or a percentile of a list that is in memory.
- You want the `k` smallest or largest items, and their order does not matter.
- A full sort does more work than you need.

## What is in it

### Selection

- `nth`: puts one index in its sorted state. Use it for the smallest items.
- `select`: does the same and returns the item. Use it for a median or a percentile.

## Example

A server keeps the time of each request, then looks at the slow ones.

```zig
var times_ms = [_]u32{ 31, 12, 250, 14, 13, 19, 16 };
const lessThan = std.sort.asc(u32);

// The median shows the usual case. It is the item in the middle of the order.
const median_ms = stdx.sort.select(u32, &times_ms, times_ms.len / 2, {}, lessThan);
std.debug.assert(median_ms == 16);

// After `nth`, the last three items are the three slowest ones, in any order.
stdx.sort.nth(u32, &times_ms, times_ms.len - 3, {}, lessThan);
std.debug.assert(times_ms[4] + times_ms[5] + times_ms[6] == 19 + 31 + 250);
```

## Defaults

- `nth` and `select`: `2 * ceil(log2(len))` rounds of quickselect, then a sort
  of the part that remains. You cannot change it.

## Design

`nth` uses quickselect. It splits the items around one of them, the pivot. Then it
keeps only the part that has index `n`.

The pivot is the median of the first, the middle and the last item. Items that are
equal to the pivot form their own part, so many equal items do not make it slow.

An input can give bad pivots again and again. After about `2 * log2(len)` rounds,
the function sorts the part that remains with `std.mem.sortUnstable`. Thus the
cost has a limit.

One measurement on an Apple M6 with `-O fast`, on 1,000,000 random `u64` values,
the median of 21 runs: `select` took about 9 ms and `std.mem.sortUnstable` about
27 ms.

## Limits

- It changes the order of the items. Copy them first when you need the old order.
- It is not stable: equal items can change places.
- All items must be in memory. For a stream of whole numbers,
  `stdx.math.Histogram` gives approximate percentiles.
- For a list of numbers, `stdx.math.select` needs no `lessThan`. It returns
  `null` for an index that is past the end.
