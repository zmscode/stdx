# stdx.math

Statistics, calculations and small matrices that `std` does not have. The SIMD
functions are in `stdx.simd`.

## Rules for a new item

The [style guide](../../docs/style.md) gives them. In short:

- `std` does not do the same work.
- More than one project can use it.
- It depends only on `std`.
- A test can check it alone.

We searched `std` in Zig 0.17.1 by file name and function name only. Read the
`std` source again before you build an item.

## Statistics

No type allocates or has a lock. Give each thread its own value, then use
`merge` where the type has it.

| Type                         | What it answers                                                 |
| ---------------------------- | --------------------------------------------------------------- |
| `Summary`                    | Count, minimum, maximum, mean, spread                           |
| `Histogram(bits)`            | Percentiles. Never too low, at most 1 part in `2^bits` too high |
| `MovingAverage`              | The current rate or latency                                     |
| `RateCounter(slots)`         | Events each second, in a time window                            |
| `SlidingExtreme(T, n, kind)` | The smallest or largest of the last `n` values                  |
| `Reservoir(T, n)`            | A fair sample from a stream                                     |
| `TopK(Key, n)`               | The items that occur most often, approximately                  |
| `HyperLogLog(precision)`     | The number of different items, approximately                    |
| `CountMin(width, depth)`     | The count of one item, never too low                            |
| `LinearFit`                  | The slope and intercept of a line through points                |

### Time a function

```zig
var latency: stdx.math.Histogram(5) = .{};

const start = std.Io.Clock.awake.now(io);
work();
const elapsed = start.durationTo(std.Io.Clock.awake.now(io));
latency.add(@intCast(elapsed.nanoseconds));

const p99 = latency.percentile(99); // null when empty
```

## Calculations

| Name                                        | What it does                                                  |
| ------------------------------------------- | ------------------------------------------------------------- |
| `mulDiv`                                    | `a * b / c` for unsigned numbers, with no overflow on the way |
| `select`                                    | The k-th smallest value (quickselect)                         |
| `prefixSums`, `Fenwick`                     | Sums of ranges, for fixed or changing values                  |
| `reduce`                                    | Maps a hash to `0..len` without a division                    |
| `CompensatedSum`                            | A float sum that loses less precision                         |
| `inverseLerp`, `remap`, `smoothstep`        | Ranges and curves                                             |
| `Fixed(Int, bits)`                          | Fixed-point numbers                                           |
| `powMod`, `inverseMod`, `isPrime`           | Modular arithmetic                                            |
| `mortonEncode2`, `mortonEncode3` and decode | Positions as one sorted number                                |
| `bisect`, `newton`                          | Where a function is zero                                      |
| `integrate`, `integrateSamples`             | The area below a function or samples                          |
| `fft`, `inverseFft`                         | Frequencies. The length is a power of two                     |

`std.Random` already has `shuffle` and `weightedIndex`. Use them.

## Matrices and vectors

A vector is a `@Vector`. `dot`, `cross`, `length` and `normalize` work on it.

```zig
const Mat4 = stdx.math.Matrix(f32, 4, 4);

const transform = projection.mul(view).mul(model); // the sizes are checked at compile time
const point = transform.apply(.{ 1, 2, 3, 1 });
```

`Quaternion(T)` is a rotation in 3D.

## Geometry

`Geometry(T, options)` gives `Point`, `Size` and `Rect` types. The options are
part of the type, so two setups cannot mix by accident.

```zig
const ui = stdx.math.Geometry(f32, .{});
const world = stdx.math.Geometry(f32, .{ .y_direction = .up });

const button = ui.rect(10, 10, 80, 24);
const hit = button.contains(.{ .x = 12, .y = 20 });
```

| Option | Values (the first is the default) | What it changes |
| --- | --- | --- |
| `y_direction` | `.down`, `.up` | Which edge is `top` |
| `edges` | `.half_open`, `.closed` | If a far border is inside, and if rectangles that touch intersect |
| `negative_size` | `.assert`, `.normalize` | What `Rect.init` does with a negative width or height |
| `tolerance` | `0`, a small float | The difference that `eql` accepts |

## SIMD (`stdx.simd`)

Apple M6, `ReleaseFast`, 65,536 items, median of 2,000 runs.

| Operation                         | Simple version              | `stdx.simd` |
| --------------------------------- | --------------------------- | ----------- |
| `sum`, `f32`                      | 36.4 µs (loop)              | 2.4 µs      |
| `dot`, `f32`                      | 36.6 µs (loop)              | 3.6 µs      |
| `findAny`, 1 of 4 bytes, no match | 15.4 µs (`std.mem.findAny`) | 1.4 µs      |

`sum` and `dot` add in a different order from a loop. The last digits of a float
result can differ.

## Not built

- Large matrices with a size known at run time.
- A span timer for tracing. It can fit `stdx.time` better.
- SIMD minimum, maximum and number parsing. Measure them first.
