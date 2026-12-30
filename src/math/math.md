# stdx.math ideas

This file records ideas. `math.zig` is empty, and no item here is built.

## Rules for a new item

The [style guide](../../docs/style.md) gives them. In short:

- `std` does not do the same work.
- More than one project can use it.
- It depends only on `std`.
- A test can check it alone.

We searched `std` in Zig 0.17.1 by file name and function name only. Read the
`std` source again before you build an item.

## Statistics, for tracing and performance

| Idea                        | What it answers                                           | Memory      |
| --------------------------- | --------------------------------------------------------- | ----------- |
| `Summary`                   | Count, minimum, maximum, mean, spread                     | Fixed       |
| `Histogram`                 | Percentiles such as p50 and p99, with a known error limit | Fixed       |
| `MovingAverage`             | The current rate or latency                               | Fixed       |
| Rate counter                | Events each second, in a time window                      | Fixed       |
| Sliding minimum and maximum | The worst value in the last N values                      | N values    |
| Reservoir sample            | A fair sample from a stream of unknown length             | Sample size |
| Top K                       | The items that occur most often, approximately            | Fixed       |
| HyperLogLog                 | The number of different items, approximately              | Fixed       |
| Count-min sketch            | The count of one item, approximately                      | Fixed       |
| Linear fit                  | The slope, such as the time for each item in a benchmark  | Fixed       |

A span timer for tracing can fit `stdx.time` better than this module.

## Calculation algorithms

| Idea                      | What it does                                         | Use                                   |
| ------------------------- | ---------------------------------------------------- | ------------------------------------- |
| `mulDiv`                  | `a * b / c`, and the product cannot overflow         | Scaling, unit conversion              |
| Quickselect               | Finds the k-th smallest value without a full sort    | Median, exact percentiles             |
| Prefix sums               | Gives the sum of a range immediately, after one pass | Histograms, time windows              |
| Fenwick tree              | Prefix sums that stay fast when values change        | Live rankings and counts              |
| Fast range reduction      | Maps a hash to `0..n` without a division             | Hash tables, shards                   |
| Compensated sum           | Adds floats and loses less precision                 | Long totals                           |
| `inverseLerp`, `remap`    | Changes a value from one range to another            | Graphics, sensors, charts             |
| `smoothstep`              | A smooth change from 0 to 1                          | Animation                             |
| Fixed-point number        | Exact fractions in a whole number                    | Money, the same result on each target |
| Modular power and inverse | Arithmetic with a remainder                          | Hashes, number theory                 |
| Prime test                | Says if a `u64` is a prime number                    | Hash table sizes                      |
| Morton code               | Puts 2D or 3D positions into one sorted number       | Spatial search                        |
| Bisection and Newton      | Finds where a function is zero                       | Solving equations                     |
| Numeric integral          | The area below a curve or below samples              | Energy from power samples             |
| FFT                       | Finds the frequencies in a signal                    | Audio, periodic latency               |

`std.Random` already has `shuffle` and `weightedIndex`. Use them.

## SIMD

We tried these three in a prototype and then removed it. The times are from an
Apple M6, `ReleaseFast`, 65,536 items, median of 2,000 runs.

| Operation                   | Simple version              | SIMD version |
| --------------------------- | --------------------------- | ------------ |
| `f32` sum                   | 36.4 µs (loop)              | 2.4 µs       |
| `f32` dot product           | 36.6 µs (loop)              | 3.6 µs       |
| Find 1 of 4 bytes, no match | 15.4 µs (`std.mem.findAny`) | 1.4 µs       |

A SIMD sum adds in a different order from a loop. The last digits of a float
result can differ.

Other candidates are not measured: minimum and maximum of a slice, the index of
the maximum, and number parsing.

`std.mem.findScalar` and `std.mem.countScalar` already use SIMD.

These functions can also go into a separate `stdx.simd` module.

## Matrices and vectors

We found no matrix type in `std`.

|                  | Small, fixed size           | Large, size known at run time            |
| ---------------- | --------------------------- | ---------------------------------------- |
| Example          | `Matrix(f32, 4, 4)`         | 1000 × 1000                              |
| Use              | Graphics, games, transforms | Data, science, machine learning          |
| Memory           | A plain value, no allocator | An allocator or a buffer from the caller |
| Speed comes from | `@Vector`                   | Cache blocks, SIMD and threads           |
| Effort           | Small                       | Large                                    |

```zig
const Mat4 = stdx.math.Matrix(f32, 4, 4);

const transform = projection.mul(view).mul(model); // the sizes are checked at compile time
const point = transform.apply(.{ 1, 2, 3, 1 });
```

Start with the small kind. For large matrices, a library such as Accelerate or
OpenBLAS is probably faster, but `stdx` can depend only on `std`.

Related ideas are fixed-size vectors (dot, cross, normalize) and quaternions for
rotations.

## Suggested order

1. `Summary` and `Histogram`, because tracing needs them.
2. `mulDiv` and quickselect, because they are small.
3. SIMD sum and dot product.
4. Small matrices, when a project needs them.

## Not planned

`std` already has `clamp`, `lerp`, `divCeil`, `mulWide`, `sqrt`, powers of two,
sorting and hashing.
