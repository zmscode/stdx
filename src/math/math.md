# stdx.math

Calculations, statistics, matrices and geometry that `std` does not have.

## When to use it

Use it when `std.math` is not enough:

- You measure something and want percentiles, not only an average.
- A multiplication can overflow before you divide.
- You add many floats and the small ones must not get lost.
- You move, rotate or place things on a screen.

## What is in it

### Measurements

- `Summary`: count, smallest, largest, mean and spread.
- `SampleSummary` and `percentileOfSorted`: the median, percentiles and outliers
  of a list that you have.
- `MeanInterval`: the 95 % confidence interval of a mean.
- `Comparison`, `Verdict` and `Range`: two means against each other.
- `Histogram`: percentiles, such as the p99 of a latency.
- `MovingAverage` and `RateCounter`: the current level and the current rate.
- `SlidingExtreme`, `Reservoir`, `TopK`: the last values, a sample, the most frequent.
- `HyperLogLog` and `CountMin`: approximate counts in a small memory.
- `LinearFit`: the line through a set of points.

### Calculations

- `BigInt`: a whole number of any size, which you change in place.
- `exactCast`: a cast between number types that gives `null` when the value would change.
- `mulDiv`, `powMod`, `inverseMod`, `isPrime`: whole numbers without overflow.
- `select`, `prefixSums`, `Fenwick`, `reduce`: ranks, sums of ranges and indexes.
- `Fixed` and `CompensatedSum`: exact steps and more precise sums.
- `bisect`, `newton`, `integrate`, `fft`: numerical methods.
- `inverseLerp`, `remap`, `smoothstep`: change one range into another.
- `mortonEncode2` and its family: one index for a point in a grid.

### Checked types

- `Percent` and `Probability`: 25 % and 0.25 cannot be mixed by accident.
- `Id`: one ID type for each kind of thing.
- `Angle` and `Distance`: a value that knows its unit.
- `Limit`: a maximum that can be unlimited.
- `Bounded`: a whole number or a float that stays in a range.

### Graphics

- `Matrix`, `Quaternion`, `dot`, `cross`, `length`, `normalise`: vectors and turns.
- `Geometry`: points, sizes and rectangles, which also split into rows and columns.
- `split` and `Length`: divide one length into parts.

## Example

A server records how long each request takes, then reports on them.

```zig
// A histogram uses a fixed memory, however many values it gets.
var latency: stdx.math.Histogram(5) = .{};
var summary: stdx.math.Summary = .{};

// Times in milliseconds. One request is much slower than the others.
for ([_]u64{ 12, 11, 13, 12, 250 }) |time| {
    latency.add(time);
    summary.add(@floatFromInt(time));
}

// The mean hides the slow request in a number that no request had.
const mean = summary.mean; // 59.6

// The median shows the usual case, and p99 shows the worst one.
const usual = latency.percentile(50).?; // 12
const worst = latency.percentile(99).?; // 250, at most 1 part in 32 too high

// Progress in percent: 3 of 4 reports are ready.
const percent = try stdx.math.mulDiv(u64, 3, 100, 4, .down); // 75
```

## Defaults

- `GeometryOptions.y_direction` is `.down`, as on a screen.
- `GeometryOptions.edges` is `.half_open`.
- `GeometryOptions.negative_size` is `.assert`.
- `GeometryOptions.tolerance` is 0, in the unit of the coordinates.
- `BigInt.text_len_max` is 10,000 bytes. You cannot change it.
- `bisect` stops after at most 2,100 halvings. You cannot change this limit.
- `newton` stops after at most 100 steps. You cannot change this limit.
- `MeanInterval` and `Comparison` use 95 %. You cannot change it.

Set the options of `GeometryOptions` in the call of `Geometry`.

## Design

The checked types are plain structs and enums, so they cost nothing at run time.
Zig has no operator overloading, so arithmetic is a method call. `Angle` holds
radians and `Distance` holds metres, and the unit is a choice at input and output.

Only `BigInt` allocates, and no type has a lock. Each other type has a size that the
compiler knows, so it can live in a global or on the stack. With many threads,
give each thread its own value and merge them at the end.

Vectors are `@Vector`, not a new type. Zig has no operator overloading, so a new
type would replace `a + b` with a method call.

The options of `Geometry` are comptime, not a context that each call receives.
Two setups then give two types, and they cannot mix.

`isPrime` uses the Baillie-PSW test with Montgomery multiplication. For a large
prime it took 0.44 µs. Miller-Rabin with 12 fixed bases took 11 µs, and with 7
bases and Montgomery multiplication it took 1.2 µs. That is one measurement, on
an Apple computer with `-O fast`.

### Casts between signed and unsigned

- For the same number or no result, use `stdx.math.exactCast(i64, x)`.
- For the nearest number that fits, use `std.math.lossyCast(i64, x)`.
- For the same bits, use `@bitCast(x)`. The largest `u64` then becomes -1.

### Comparisons

`Comparison` uses Welch's t-test. It needs only a `Summary` of each set, so the
caller does not have to keep the values. It does not assume that the two sets have
the same spread, which is usual for a program before and after a change. The
uncertainty of the ratio comes from Fieller's theorem with the same limit. Thus
the range and the verdict cannot disagree.

Two other methods were rejected. The Mann-Whitney test needs all values, and it
gives no ratio of means. A bootstrap needs all values, random numbers and memory,
and two runs can give different answers.

## Limits

- `MeanInterval` and `Comparison` assume independent values. Times of a benchmark
  often are not, because the computer changes its speed during a run. Take the two
  sets in turns to reduce this.
- Times have a long tail. With few values, the true confidence is below 95 %.
- A `Comparison` does not adjust for many comparisons. In 100 comparisons of
  equal programs, about 5 show a difference.
- For `clamp`, `lerp`, `sqrt` and sorting, use `std`.
- `std.zon` and `std.json` do not check the range of a `Percent` or a `Probability`.
- `std.zon` cannot read an `Id` from a number.
- `Geometry` and `Quaternion` do not take an `Angle` or a `Distance`.
- Matrices have a fixed size. For large matrices, use a linear algebra library,
  such as Accelerate or OpenBLAS. They use cache blocks and threads.
- `Geometry` has no rotation, and no conversion between two setups.
- There is no span timer for tracing. It can fit `stdx.time` better.
