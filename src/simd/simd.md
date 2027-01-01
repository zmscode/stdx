# stdx.simd

SIMD for work on whole slices that `std` does one item at a time.

## When to use it

- You add a long list of numbers in a hot loop.
- You compute a dot product of two float slices.
- You look for one of a few bytes in a long text.

## What is in it

### Arithmetic

- `sum`: the sum of the values of a slice. Use it for a long list of numbers.
- `dot`: the sum of the products of two float slices. Use it for weights, energy
  or the likeness of two vectors.

### Search

- `findAny`: the index of the first byte that is in a set. Use it to find the
  next separator in a long text.

## Defaults

- The number of values in one vector: the one that the target suggests for the
  type, or 1. You cannot change it.

## Behaviour

- Allocation: none.
- Threads: no function has shared state. Each call runs on one task.
- Platforms: each target works. A target with no vector for a type uses one value
  at a time.
- Panics: `sum` panics in each build mode when an integer total does not fit in
  `T`. `dot` panics in each build mode when the lengths differ.
- Results: a float result is not always that of a simple loop.

## Design

SIMD (single instruction, multiple data) does one operation on several values at
the same time. In a loop that adds floats, the compiler keeps the order of the
additions, so it adds one value at a time.

`sum` and `dot` keep four totals, so that the CPU can do four additions at the same
time. Thus the order of the additions is not that of a simple loop.

One measurement on an Apple M6 with `-O fast` and 65,536 items, the median of 2,000
runs:

- `f32` sum: about 33 µs for a loop, and 2.5 µs for `sum`.
- `u32` sum: about 15 µs for a loop, and 2 µs for `sum`.
- `f32` dot product: about 35 µs for a loop, and 4 µs for `dot`.
- One of 4 bytes, no match: about 29 µs for `std.mem.findAny`, and 2 µs for
  `findAny`.

For integers, `sum` adds in a type that is wider than `T`, then
checks the result. Thus no step can overflow, and a sum that fits never panics.
A check of each addition in `T` was rejected: in a different order, it can fail
for a sum that fits.

`std.mem.findScalar` and `std.mem.countScalar` already use SIMD, so the module has
no copy of them.

## Limits

- `dot` takes floats only.
- An integer `sum` must fit in `T`, or it panics. For a larger total, use a loop
  with a wider type.
- The last digits of a float result can differ between targets.
- `findAny` needs a set that is known at compile time.
- There is no minimum, maximum, square root or number parsing. Measure such a loop
  before you add one.
