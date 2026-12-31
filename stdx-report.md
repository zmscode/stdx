# What to take from baskingspot/stdx and zig-patterns

_Reviewed 1 January 2027 with Zig 0.17.1. Items 1 to 6, `sort.nth`, `shell.quote`, `findWord`
and `findLastNonZero` are now in `stdx`._

Sources:

- [baskingspot/stdx](https://github.com/baskingspot/stdx), commit `73c3634`, MIT.
- `~/Projects/zig-patterns`, the local pattern pages. Paths like `16-recipes/06-time.md` are under its `content/`.

The test code of baskingspot/stdx compiles on this Mac (`zig test --test-no-exec`).
I did not run its tests. The bugs below come from reading the code.

## Summary

Take very little. Most of baskingspot/stdx repeats `std`, is for Linux only, or has no user here.
Take ideas and small files, not modules. "Two real users" is more important than the tables below.

| Order | What                                              | Source                  | How                           |
| ----- | ------------------------------------------------- | ----------------------- | ----------------------------- |
| 1     | Sync before replace in `zon.writeBytes`           | zig-patterns            | Fix our code                  |
| 2     | `fmt.parseDecimal`, and remove the `fmt` wrappers | baskingspot, simplified | Write our own                 |
| 3     | `testing.expectFile` (snapshot test)              | zig-patterns            | Write our own                 |
| 4     | `time`: RFC 3339 text and a civil `Date`          | baskingspot             | Copy one file, then change it |
| 5     | A log rate limiter                                | baskingspot             | Copy one file, then change it |
| 6     | `mem.lines`                                       | our `mem.md`            | Write our own                 |

## Do now

### 1. Sync in `zon.writeBytes`

[zon.zig](src/zon/zon.zig) writes a temporary file and renames it. It does not sync the file first.
After a power failure, the new file can be empty or incomplete.
`16-recipes/21-atomic-file-write.md` tells you to sync first.

```zig
try atomic.file.writeStreamingAll(io, bytes);
try atomic.file.sync(io);
try atomic.replace(io);
```

Add the sync error to `WriteError`.

### 2. Strict integer parsing

`std.fmt.parseInt` accepts `+5` and `1_000`.
[flags.zig:427](src/flags/flags.zig) and [Document.zig:196](src/zon/Document.zig) use it.

```zig
pub const ParseDecimalError = error{ InvalidCharacter, Overflow };

pub fn parseDecimal(comptime T: type, text: []const u8) ParseDecimalError!T;
```

Changes to their `fmt.atoi`:

- Name it `parseDecimal`. `atoi` is a C name.
- Write a plain digit loop. Do not copy the SWAR code (bytes processed in groups) or the unchecked mode.
- Keep each function under 60 lines. Their `atoiWith` has 92.
- Use the `std` error names, because the meaning is the same.
- Add a fuzz test that compares it with `std.fmt.parseInt`.

This changes behaviour: `--port=1_000` becomes an error. Put that in the changelog.

In the same change, remove `eql` and `findScalar` from [fmt.zig](src/fmt/fmt.zig).
They only rename `std`, which [style.md](docs/style.md) does not permit.
In [fmt.md](src/fmt/fmt.md), the `parseInt` sketch returns `?bool`. Replace it with the signature above.

### 3. Snapshot tests

This comes from `06-testing/05-snapshots.md`, not from baskingspot.

```zig
pub fn expectFile(io: Io, dir: Io.Dir, path: []const u8, actual: []const u8) SnapshotError!void;
```

It compares `actual` with the file. A build option, `-Dsnapshot_update`, writes the file again.
`std.testing` has `expectEqualStrings`, but no update mode.
It makes the tests for `flags --help`, `zon` and `log` shorter.

### 4. Time

Copy `src/time/rfc3339.zig` (134 lines) into `src/time/`. It also handles dates before 1970.
Then write `Date.init` and `Time.init` from [time.md](src/time/time.md). They have no equivalent.

Changes:

- Rename `write` to `writeRfc3339`.
- Put `Date` in `Date.zig`, and make it public.
- Credit Howard Hinnant for the `civil_from_days` algorithm in a comment.
- Do not copy their clocks or `Timestamp` types. `std.Io` has these, and theirs do not take `Io`.

[log.zig:179](src/log/log.zig) can then use it.

Later, add their `Duration.parse`, and return `std.Io.Duration`.

### 5. Log rate limiter

`src/time/RateLimit.zig` (85 lines) permits one line in each interval. It counts the lines that it holds back.

Changes:

- Name it for its job, for example `log.Throttle`.
- Keep the interval as `Io.Duration`.
- Reject an interval below 1 ms. Now it turns the limit off without a message.
- Do not `@intCast` a negative time. Their `admit` panics on it.

This is not a token bucket. For request limits, see `07-algorithms/11-rate-limiting.md`.

### 6. `mem.lines`

This is already first in [mem.md](src/mem/mem.md). Files in `gui`, `rakali` and `phozphor` split on `\n` by hand.
Some of them can need only `splitScalar`. Check them first.

## Take when a project needs it

| Item                                     | From                                  | Changes and risks                                              |
| ---------------------------------------- | ------------------------------------- | -------------------------------------------------------------- |
| `Backoff` (retry delay with jitter)      | `16-recipes/15-retry-with-backoff.md` | Pass in the random source                                      |
| `withTimeout(io, limit, function, args)` | same page                             | Decide who frees a result that arrives after the timeout       |
| `SlotMap(T)` with generation handles     | `01-types/06-handles.md`              | Write it from the page. Their `slot.zig` has no generations    |
| `Lru`                                    | `07-algorithms/10-caching.md`         | Their `lru.zig` needs about 2400 more lines from two files     |
| `sort.nth` and `sort.select`             | baskingspot                           | Self-contained. Add `test nth`. A bad index panics             |
| `shell.quote` for POSIX                  | baskingspot                           | **Bug:** `=ls` stays unquoted, and zsh expands it to `/bin/ls` |
| `csv` reader and writer                  | baskingspot or `16-recipes/18-csv.md` | Theirs has no BOM or formula guard, and takes a whole slice    |
| `Prefix4`, `HostPort`, address tests     | baskingspot `net`                     | See the two bugs below                                         |
| `utf8.validUpTo` and streaming state     | baskingspot                           | Their table comes from a blog post with no licence             |
| `findWord`, `findLastNonZero`            | baskingspot `mem`                     | Theirs asserts that the input is not empty                     |
| `json.writeString`                       | baskingspot                           | For a JSON log format                                          |
| `once.SyncLazy`                          | baskingspot                           | An initializer that calls itself deadlocks                     |
| `btree`, `bloom`, `cuckoo`, `count_min`  | baskingspot                           | `btree` costs the most to maintain                             |

Bugs to fix if you take `net`:

- `isLinkLocalMulticast` checks two bytes. It accepts `224.0.1.1`, which is outside `224.0.0.0/24`.
- `Prefix4.init` accepts more than 32 bits. Only `parse` checks the limit.

For their log, do not copy code. It works on Linux only. Later, write key and value fields and a JSON export for ours.

## Skip

| Modules                                                                                        | Reason                                             |
| ---------------------------------------------------------------------------------------------- | -------------------------------------------------- |
| `Uuid`                                                                                         | Ours is better. Theirs reads the clock inside `v7` |
| `log`, `slot_ring`, `pages`                                                                    | Linux only                                         |
| `bit_set`, `set`, `swiss`, `multi_array`, `buffer`, `priority_queue`, `bounded_array_hash_map` | `std` has the same containers                      |
| `heap`, `static_map`, `prefix_map`, `sentinel`, `intern`, `enums`                              | `std` plus a few lines does the work               |
| `sync`, `stdio`, `term`, `posix`, `random`                                                     | `std.Io` does this                                 |
| `wire`, `BoundedWriter`                                                                        | `Io.Reader` and `Io.Writer` do most of it          |
| `base64`                                                                                       | `std` has it. Theirs is only faster                |
| `jsonc`, `dotenv`, `logfmt`, `bech32`                                                          | Large or narrow, and we have ZON                   |
| `base32`, `ct`, `timers`, `ultraloglog`, `hash`                                                | Special uses. Look again if one appears            |

## Changes to make to all copied code

- Put each module in its own directory, with a `.md` file and a `_test.zig` file.
- Give each public function a named error set and a test with its name.
- Keep functions under 60 lines. Put a limit on each loop that input controls.
- Put units and bounds last: `capacity_max`.
- Write comments in Simplified Technical English.
- Add `THIRD_PARTY.md` with "Copyright (c) 2026 Matt Robenolt" and the MIT text.
  Some of their files have more licences. Read their `THIRD_PARTY.md` first.

## Where our code and zig-patterns disagree

| Subject               | Ours                                   | zig-patterns                                         | Suggestion                                |
| --------------------- | -------------------------------------- | ---------------------------------------------------- | ----------------------------------------- |
| Asserts               | `stdx.debug` checks in all build modes | `03-errors/04-assertions.md` uses `std.debug.assert` | Keep ours. Write the reason on the page   |
| Bound names           | `size_max`                             | `max_len` in `04-api/01-naming.md`                   | Keep ours. Change the page                |
| Exit in a library     | `flags.parse` exits                    | `16-recipes/02-command-line.md`: only `main` exits   | Keep it. `parseSlice` does not exit       |
| Flag syntax           | `--port=80`                            | `--port 80`                                          | Keep ours                                 |
| Examples              | Some are in comments                   | `05-projects/08-documentation.md` wants tests        | Change our code to `test name` blocks     |
| Hidden clock in `log` | Reads the real clock                   | style.md: pass `Io`                                  | `std.log` forces it. Record the exception |

Also check `16-recipes/09-tcp-server.md:133`.
It says that a socket read has no timeout. `Io.operateTimeout` accepts `net_read`. I did not test it.
