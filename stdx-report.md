# What a Zig `stdx` should include

_Researched 30 December 2026 against Zig 0.17.1 (the version installed on this machine)._

## Recommendation

Build a **small, std-shaped** library: the things you keep rewriting that `std` does not have. No runtime, no frameworks, no file formats that deserve their own project.

A module gets in only if it passes all four:

1. `std` in the pinned Zig version does not already do it.
2. At least two of your own projects need it.
3. It depends on `std` alone.
4. You are willing to port it at every Zig release until 1.0.

## What already exists

| Project                                                                                        | What it is                                                                                                     | Take from it                                                                                            |
| ---------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| [TigerBeetle `src/stdx`](https://github.com/tigerbeetle/tigerbeetle/tree/main/src/stdx)        | Internal library of a production database. Its stated scope: "things which could have been in std, but aren't" | Typed CLI flags, snapshot testing, fuzz helpers, fixed-capacity containers, simulated time, seeded PRNG |
| [baskingspot/stdx](https://github.com/baskingspot/stdx)                                        | Broad, `std`-only, targets 0.17                                                                                | Closest model. Modules that extend a `std` namespace reuse its name (`mem`, `fmt`, `net`)               |
| [c4milo/stdx](https://github.com/c4milo/stdx)                                                  | Codecs written from RFCs: compression, JSON, TOML, XML, regex. No heap, no I/O. Targets 0.16                   | The "no allocation, no I/O in the core" rule                                                            |
| [kobolds-io/stdx](https://github.com/kobolds-io/stdx)                                          | Channels, queues, event emitter, load balancer                                                                 | Mostly a warning: this drifts towards an application framework                                          |
| [karlseguin/zul](https://github.com/karlseguin/zul)                                            | Ergonomic wrappers, UUID, DateTime, HTTP client, scheduler, thread pool                                        | Small self-contained files you can copy out one at a time                                               |
| [kstd](https://codeberg.org/krolaw/kstd), [zig_alt_std](https://github.com/jwhear/zig_alt_std) | Personal "std should have this" collections                                                                    | CSV, allocation-free permutation, edit distance                                                         |

There is no standard `stdx` to adopt. The public ones have little uptake (baskingspot 4 GitHub stars, c4milo 5, kobolds 17), and TigerBeetle's is internal to its database.

## Do not rebuild: `std` 0.17.1 has it

| You might reach for                    | Already in `std`                                                                     |
| -------------------------------------- | ------------------------------------------------------------------------------------ |
| Bounded array                          | `ArrayList.initBuffer` with `appendBounded` and friends                              |
| Ring buffer / double-ended queue       | `std.Deque` (with `*Bounded` pushes). Only a lock-free or typed SPSC ring is missing |
| String cut / prefix strip              | `std.mem.cut`, `cutPrefix`, `cutSuffix`                                              |
| Channels, wait groups, semaphores      | `std.Io.Queue`, `Io.Group`, `Io.Semaphore`, `Io.Mutex`                               |
| Thread pool / event loop               | `std.Io` (`Threaded`, `Evented`)                                                     |
| Object pool                            | `std.heap.MemoryPool`                                                                |
| Ordered tree, heaps, static string map | `Treap`, `PriorityQueue`, `PriorityDequeue`, `StaticStringMap`                       |
| Terminal color detection               | `std.Io.Terminal`                                                                    |

Some libraries above still carry their own versions; TigerBeetle, for example, has its own `cut` and bounded array.

## What to include

"Missing" below means I found no public declaration for it in the installed `std` (a name search, not a full audit).

### Tier 1: first release

| Module        | Contents                                                                                 | Why                                                                    | Prior art                                         |
| ------------- | ---------------------------------------------------------------------------------------- | ---------------------------------------------------------------------- | ------------------------------------------------- |
| `flags`       | Parse argv into a struct or tagged union; generated errors and help                      | `std` only gives an argument iterator. Nearly every program needs this | TigerBeetle `flags.zig`                           |
| `testing`     | Snapshot tests, seeded fuzz helpers, a controllable clock                                | Highest payoff per line; makes every later module easier to test       | TigerBeetle `snaptest.zig`, `fuzz.zig`, `TimeSim` |
| `containers`  | Fixed-capacity bit set, LRU, slot map with generation handles, intrusive queue and stack | Common, allocation-free, and missing                                   | TigerBeetle, baskingspot, ghostty `datastruct`    |
| `time`        | RFC 3339 parse and format, civil date from timestamp                                     | `std` has `Io.Timestamp` and `Duration` but no date-time type          | zul, baskingspot                                  |
| `Uuid`        | v4 and v7, parse and format                                                              | Small, stable spec, constantly needed                                  | zul, baskingspot                                  |
| `fmt` / `mem` | Strict integer parsing, byte sizes (`64KiB`), no-padding and zeroed checks               | The glue that gets copy-pasted                                         | TigerBeetle `stdx.zig`                            |

### Tier 2: add when a project asks

- **`retry`**: backoff with jitter, deadlines, rate limiter.
- **`intern`** and **`prefix_map`**: string interning and radix-tree lookup.
- **`sort`**: radix sort, k-th element selection.
- **`stats`**: histogram, benchmark harness, Zipfian generator.
- **`net`**: CIDR prefixes and `host:port` splitting on top of `std.Io.net`.
- **`log`**: structured (logfmt or JSON) output behind the `std.log` hook.
- **`csv`**: the one file format small enough to belong.

### Leave to dedicated libraries

| Need                                            | Use                                                                                   |
| ----------------------------------------------- | ------------------------------------------------------------------------------------- |
| Time zones, DST, leap seconds                   | [zeit](https://github.com/rockorager/zeit)                                            |
| Full CLI framework                              | [zig-clap](https://github.com/Hejsil/zig-clap)                                        |
| Async runtime, event loop                       | [zio](https://github.com/lalinsky/zio), [libxev](https://github.com/mitchellh/libxev) |
| Regex                                           | [mvzr](https://github.com/mnemnion/mvzr) for simple patterns                          |
| TOML, XML, brotli, zstd compression             | c4milo/stdx or a focused package (`std` only _decompresses_ zstd)                     |
| HTTP client conveniences, database drivers, GUI | Separate projects                                                                     |

All five linked repositories were pushed to between October and December 2026. I did not check that any of them builds on 0.17.1.

## Design rules

- **Mirror `std` naming and layout**, so `stdx.mem` reads as an extension of `std.mem`.
- **Never re-export or wrap `std`** just to rename things. Wrappers break at each release and add nothing.
- **Pass `Allocator` and `Io` in explicitly.** Prefer caller-owned buffers. No globals, no hidden threads or clocks.
- **One file per module, few cross-imports**, so a single file can be copied into another project.
- **Delete aggressively.** When `std` gains a feature, remove yours in the same release that moves to that Zig version.
- **Pin one Zig release.** Support 0.17.x now; treat 0.18 (in development) as a porting branch.
- **Tests sit beside the code**, with fuzz tests for every parser and a reference model for every container.

## Suggested layout

```text
stdx/
  build.zig
  build.zig.zon        # minimum_zig_version = "0.17.1", no dependencies
  src/
    stdx.zig           # public namespace only
    flags.zig
    testing/           # snapshot.zig, fuzz.zig, clock.zig
    containers/        # bit_set.zig, lru.zig, slot_map.zig, intrusive.zig
    time.zig
    Uuid.zig
    fmt.zig
    mem.zig
```

## Build order

1. `testing` (snapshot and fuzz helpers).
2. `flags`, tested with those snapshots.
3. `containers`, one at a time.
4. `Uuid`, `time`, `fmt`, `mem`.
5. Stop. Use it in two real projects before starting Tier 2.

## Caveats

- This is based on READMEs, file trees, root files and a search of the local `std`. I did not build or review the quality of any third-party library.
- If you copy code, TigerBeetle is Apache-2.0 and baskingspot and zul are MIT; keep their notices.
- Tier choices are my judgment. Rule 2 (two real users) should override the tables.
