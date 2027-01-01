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
- `SlidingExtreme` and `Extreme`: the smallest or largest of the last values.
- `Reservoir`: a random sample of a stream.
- `TopK`: the most frequent items of a stream.
- `HyperLogLog` and `CountMin`: approximate counts in a small memory.
- `LinearFit`: the line through a set of points.

### Calculations

- `BigInt`: a whole number of any size, which you change in place.
- `exactCast`: a cast between number types that gives `null` when the value would change.
- `mulDiv`, `powMod`, `inverseMod`, `isPrime`: whole numbers without overflow.
- `Rounding` and `DivisionError`: how `mulDiv` rounds, and why it fails.
- `select`, `prefixSums`, `Fenwick`, `reduce`: ranks, sums of ranges and indexes.
- `Fixed` and `CompensatedSum`: exact steps and more precise sums.
- `bisect`, `newton`, `integrate`, `integrateSamples`, `fft`, `inverseFft`:
  numerical methods.
- `inverseLerp`, `remap`, `smoothstep`: change one range into another.
- `mortonEncode2` and its family: one index for a point in a grid.

### Checked types

- `Percent` and `Probability`: 25 % and 0.25 cannot be mixed by accident.
- `Id`: one ID type for each kind of thing.
- `Angle` and `Distance`: a value that knows its unit.
- `ParseUnitError`: why the text of an angle or a distance is not valid.
- `Limit`: a maximum that can be unlimited.
- `Bounded`: a whole number or a float that stays in a range.

### Graphics

- `Matrix`, `Quaternion`, `dot`, `cross`, `length`, `normalise`: vectors and turns.
- `Geometry` and `GeometryOptions`: points, sizes and rectangles, which also
  split into rows and columns.
- `split` and `Length`: divide one length into parts.

## Defaults

| Name | Value | How to change it |
| --- | --- | --- |
| `GeometryOptions.y_direction` | `.down`, as on a screen | The second argument of `Geometry` |
| `GeometryOptions.edges` | `.half_open` | The second argument of `Geometry` |
| `GeometryOptions.negative_size` | `.assert` | The second argument of `Geometry` |
| `GeometryOptions.tolerance` | 0, in the unit of the coordinates | The second argument of `Geometry` |
| `BigInt.text_len_max` | 10,000 bytes of text for `parse` | You cannot change it |
| Halvings of `bisect` | At most 2,100 | You cannot change it |
| Steps of `newton` | At most 100 | You cannot change it |
| Confidence of `MeanInterval` and `Comparison` | 95 % | You cannot change it |
| Outlier limit of `SampleSummary` | 1.5 times the distance between the quartiles | You cannot change it |

## Configuration

The module reads no `config.zon` file and has no build option.

You can use some of its types as fields of your own `config.zon`:

- `Limit`: write `.unlimited` or `.{ .finite = 5 }`.
- `Bounded`, `Percent` and `Probability`: write `.{ .value = 25 }`. `std.zon` does
  not check the range. For a `Bounded`, give the value to `init` before you use
  it.
- `Id`: `std.zon` cannot read it. Keep a plain integer and use `from`.

## Behaviour

### Allocation and ownership

Only `BigInt` allocates. Call `deinit` on each one. The allocator must live as
long as the number. The caller frees the text of `BigInt.toString`.

`Fenwick` keeps its sums in a buffer of the caller. `prefixSums` writes into a
slice of the caller. `TopK.sorted` and `Reservoir.items` give slices into the
value itself.

`select`, `SampleSummary.of`, `fft` and `inverseFft` change the order or the
content of your slice.

### Threads

No type has a lock, and the module has no global variables. Use one value from
one thread at a time, or add your own lock.

### Platforms

The module is plain Zig and calls no operating system. It takes no time from a
clock: you give the time to `RateCounter`.

### Panics and preconditions

A wrong argument that is a bug in your program stops it with a message. For
example:

- `Summary.add` with a value that is not finite.
- `prefixSums` with a slice of the wrong length.
- `Fenwick` with an index or a range past the end.
- `powMod` with a modulus of 0, and `inverseMod` with a modulus below 2.
- `inverseLerp` with equal ends.
- `integrate` with a number of parts that is odd or 0.
- `Geometry` with a negative size, when `negative_size` is `.assert`.

`split`, `percentileOfSorted` and `Length.from` use `std.debug.assert`. Only a
safe build checks their arguments.

Wrong input that can occur in a correct program gives an error or `null`, such as
`error.DivisionByZero` from `mulDiv`.

### Cost

- `select` is linear in the usual case.
- `Fenwick` takes logarithmic time for a change and for a sum.
- `TopK.add` is linear in its capacity.
- A `Histogram` has a fixed size. With 5 precision bits it has 1,920 buckets of
  8 bytes. `percentile` walks the buckets.
- `HyperLogLog` uses 1 byte for each of its 2^precision registers.
- A large `BigInt` needs more memory and time. `pow` with a large exponent needs
  much of both.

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
