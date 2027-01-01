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

## Defaults

- `nth` and `select`: `2 * ceil(log2(len))` rounds of quickselect, then a sort
  of the part that remains. You cannot change it.

## Behaviour

- Allocation: none. The functions move the items in your slice.
- Threads: no function has shared state. Do not use the slice from another task
  during a call.
- Panics: `nth` and `select` panic in each build mode when `n` is not an index of
  `items`. Thus an empty slice panics.
- Cost: the usual cost is linear. The largest cost is O(len log len).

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
