# stdx.trace

Records when parts of a program start and end, on each thread, and writes a file
that [Perfetto](https://ui.perfetto.dev/) opens. When the program crashes, it can
write the last events first.

## When to use it

- You want to see what each thread does over time, and where they wait.
- A program is sometimes slow, and a profile of the whole run does not show when.
- A program crashes, and you want to know what happened just before.

For the total cost of each function, use a sampling profiler such as Instruments,
`perf` or `samply`. It needs no change to the code.

## What is in it

### Record

- `begin`: starts a span, which is a part of the program.
- `Span.end`: ends that span.
- `instant`: one point in time.
- `counter`: a value that changes, which the viewer shows as a graph.
- `Counter`: a counter that a struct keeps, such as the live bytes of a
  [`StatsAllocator`](../../heap/docs/heap.md).

### Control and write

- `start`: removes all events and records from here.
- `StartOptions`: the path of the crash dump.
- `stop`: records no more.
- `write`: gives the events to a writer, as JSON.
- `writeFile`: writes the same JSON to a file.
- `droppedCount`: the events of threads that got no ring.
- `overwrittenCount`: the events that newer ones replaced.
- `enabled`: true when tracing is on in this build.
- `Options`: the number of rings and their size.

### Crash dump

- `onPanic`: the panic handler that writes the events first.
- `onSegfault`: the same for a segmentation fault.

## Defaults

- `trace`: off. Build with `-Dtrace=true`.
- `threads_max`: 32 threads. Set `stdx_trace_options` in the root file.
- `events_per_thread`: 65,536 events. Set `stdx_trace_options` in the root file.
- `crash_path`: `trace-crash.json`. Give another path, or `null`, to `start`.
- `crash_path_max`: 1,024 bytes. You cannot change it.
- `depth_max`: 256 spans inside each other in the file. You cannot change it.

## Configuration

There is no `config.zon` key.

The build option `-Dtrace` is a `bool`. Default `false`. It turns on the events. A
project that depends on `stdx` passes it on, which also turns on the spans of its
other libraries:

```zig
const stdx = b.dependency("stdx", .{ .target = target, .optimize = optimize, .trace = trace });
```

The root file can set the size of the rings, and install the crash handlers.
Without the handlers there is no dump.

```zig
pub const stdx_trace_options: stdx.trace.Options = .{ .events_per_thread = 4096 };
pub const panic = std.debug.FullPanic(stdx.trace.onPanic);
pub const debug = struct {
    pub const handleSegfault = stdx.trace.onSegfault;
};
```

The repository has an example that writes a trace:

```bash
zig build trace-example -Dtrace=true
```

## Behaviour

- The recorder allocates no memory. The rings are static. With the defaults they
  take 64 MiB of address space, and one busy thread uses 2 MiB.
- Each thread writes to its own ring, so a record takes no lock.
- `start` must run before the program has other threads that record.
- A full ring replaces its oldest events.
- `write` stops the recording while it runs. It does not flush the writer.
- `writeFile` replaces a file that exists, and blocks until it is written.
- With tracing off, `Span` has size 0 and the calls compile to nothing.
- In a build with safety checks, a `crash_path` of more than 1,024 bytes stops the
  program.
- The tests ran child processes that crashed by a panic, an assertion and a
  segmentation fault, on the main thread and on a second one. They ran on macOS
  (arm64) only.

## Design

An event is 32 bytes: a time, a pointer to the static data of its call site, a
value and a kind. The recorder copies no string.

Each thread has its own ring in static memory, so a record takes no lock and no
atomic update of shared data. The events stay after the thread ends, so a new
thread does not get that ring. A full ring overwrites its oldest events, which is what
a crash dump needs.

The time is from `std.Io.Clock.awake`. On an Apple M6 with macOS, one event took
about 17 ns, and 12 ns of that was the clock. A span is two events. The counter
register of the CPU costs less, but needs code for each CPU.

The sizes of the rings come from the root file of the program. `start` cannot
take them, because the memory is static.

The graphs of counters are by name, for the whole program. Events of one name
from two threads are one graph.

A ring can lose its oldest events. The writer still makes a whole file. It leaves
out an end with no start, and it ends each span that is still open.

The crash handlers use `std.Options.debug_io` and fixed buffers, so they do not
allocate. They stop all recording first. A second thread that crashes waits for
the dump. A panic during the dump does not start a second one.

## Limits

- It records threads, and not async tasks. A span that starts on one thread and
  ends on a different one gives a wrong picture.
- `start` must run before the program has other threads that record.
- A thread with no ring drops its events, also when older threads ended.
- A span shorter than about 40 ns has no useful length. Use `stdx.bench` for it.
- The file has at most 256 spans inside each other. It leaves out deeper ones.
- A kill signal runs no handler, so it gives no dump. On arm64, `@trap` also gives
  no dump. On x86_64, it is an illegal instruction, so there is a dump.
- `std` has its segfault handler only in builds with safety checks. For
  `ReleaseFast` and `ReleaseSmall`, set
  `std_options.enable_segfault_handler`.
- A panic during the dump prints its own message, and not the first one.
- A second fault of the same signal during the dump ends the process at once.
- The build with `-Dtrace=true` is for investigation. A write while threads record
  can lose events.
