# stdx.bench

A harness for benchmarks of functions.

## When to use it

- You want the time and the allocations of one function, at some sizes.
- A tool must find the benchmarks of a project and run them.

## What is in it

### A benchmark

- `Bench`: what the function gets.
- `loop`: times the work.
- `keep`: stops the compiler from removing the work.
- `gpa`: an allocator that counts the allocations.
- `size`: the size of the input.
- `setIterationBytes`: the bytes of one iteration, for a throughput.

### A tool

- `run`: runs one function and gets its samples.
- `Options`: the number and the length of the samples.
- `Result`: the samples and the counts. `bytesPerSecond` gives the throughput.
- `cases`: finds each benchmark of a root file.
- `Case`: one benchmark of that list.
- `Function`: the type of a benchmark function.
- `writeCases`: writes the list of benchmarks as ZON.
- `writeResult`: writes one result as ZON.
- [`runner.zig`](../runner.zig): a program that lists the benchmarks, or runs one.

## Defaults

- `Options.size`: 0. It is the value of `Bench.size`.
- `Options.sample_count`: 50 samples. Set a number that is not 0.
- `Options.sample_time_min`: 10 ms. Set a longer time for a coarse clock.
- `Options.time_max`: 3 s. With 2 or more samples, no more start after it.
- `Bench.iteration_bytes`: 0, so there is no throughput. Set it with
  `setIterationBytes`.
- One sample has at most 2^32 iterations. You cannot change this limit.

Set the fields of `Options` in the call of `run`.

## Configuration

There is no `config.zon` key and no build option.

To let your editor complete the names, add the module to the benchmark files of
your project:

```zig
// build.zig
module.addImport("bench", b.dependency("stdx", .{}).module("bench"));
```

The runner takes `--size=N`, `--samples=N`, `--sample-ms=N` and `--time-ms=N`. A
file with `sizes` needs `--size`.

## Behaviour

- `run` allocates the samples with `gpa`. The caller frees the result with
  `deinit`.
- `Bench.gpa` counts the allocations of the loop, not those of the setup. Its
  counters are atomic, so threads of a benchmark can use it.
- Call `loop` from one thread only.
- `run` blocks until there are enough samples.
- A safe build stops the program when `sample_count` is 0.
- The harness reads the clock only between samples.

## Design

The function runs one time, and `loop` does all the work of the harness. Thus the
setup runs one time, and it needs no functions of its own.

`loop` is a counter until a sample ends. The harness reads the clock only between
samples, so its cost does not count for each iteration. The harness first
multiplies the iterations until two samples in a row take `sample_time_min`. One
slow first iteration thus cannot stop this early. It does not keep those
samples, which also warm the caches.

`bench.zig` and `runner.zig` import only `std` and each other. A tool can embed
the two files and build them with the files of a project. For this reason the
module has its own small counter, and does not use `stdx.heap.CountingAllocator`.

`bytes` is the memory that the work asked for, and `iteration_bytes` is the data
that it processed. `writeResult` writes both. The harness cannot know the second
one, so the benchmark gives it.

The runner has no statistics. A tool that reads the samples can use
`stdx.math.MeanInterval` and `stdx.math.Comparison` on the time of one iteration,
which is `samples_ns` divided by `iterations`.

A file that uses `stdx` must import `bench` as a module, and `stdx.bench` is that
module. A file cannot be in two modules of one build.

## Limits

- A benchmark that takes less than about 1 ns can show the cost of the loop only.
- `keep` cannot stop the compiler from a calculation with constants only.
- `bytes` counts the bytes that were asked for, not the memory that was in use.
- `bytesPerSecond` is a mean of all samples, so one slow sample lowers it.
- `gpa` does not count allocations that use a different allocator.
- A panic in one benchmark ends the runner.
