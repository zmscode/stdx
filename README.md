# stdx

Things that could be in Zig's `std`, but are not.

It depends on `std` alone and needs Zig 0.17.1. It is at version 0.1.0, and the
API can change.

## Platforms

The CI workflow runs the tests on Linux and macOS.

Windows is not tested, and the test suite does not compile for it. The terminal,
file and folder code has Windows branches, but not all parts work there:

| Part                                  | Where it works                                                     |
| ------------------------------------- | ------------------------------------------------------------------ |
| `stdx.os.run`, `stdx.os.runStreaming` | macOS and Linux. Other targets get a compile error.                |
| `stdx.vcs`                            | macOS and Linux, because it runs its programs with `stdx.os.run`   |
| `stdx.os.Pty`                         | macOS and Linux. Other systems get `error.Unsupported`.            |
| `stdx.Io.Terminal.TerminalPane`       | macOS and Linux, because it needs `stdx.os.Pty`                    |
| `stdx.testing.GuardAllocator`         | macOS and Linux. Other targets get a compile error.                |

Other systems, such as FreeBSD and WASI, are not tested and are not supported.

## What is in it

| Module         | What it does                                                                                             | Notes                                  |
| -------------- | -------------------------------------------------------------------------------------------------------- | -------------------------------------- |
| `stdx.bench`   | A harness for benchmarks of functions, and the build module `bench`                                      | [bench.md](src/bench/docs/bench.md)         |
| `stdx.colour`  | Colours from hex text, mixing, contrast and the nearest terminal colour                                  | [colour.md](src/colour/docs/colour.md)      |
| `stdx.config`  | The `config.zon` file of your own settings type, and the flags on top of it                              | [config.md](src/config/docs/config.md)      |
| `stdx.debug`   | Assertions with a message, checked in every build mode                                                   | [debug.md](src/debug/docs/debug.md)         |
| `stdx.flags`   | Flags and commands from a type, with `--help` and fish completions                                       | [flags.md](src/flags/docs/flags.md)         |
| `stdx.fmt`     | Strict parsing of integers, floats, booleans, durations and byte sizes                                   | [fmt.md](src/fmt/docs/fmt.md)               |
| `stdx.grammars` | Readers and writers of text formats: CSV and delimited text, `.env`, INI, XML and SVG                  | [grammars.md](src/grammars/docs/grammars.md) |
| `stdx.heap`    | Arenas, a size class pool, allocators that count, record or lock, and a dictionary of strings            | [heap.md](src/heap/docs/heap.md)            |
| `stdx.Io`      | Files, paths, project search, file watching, prompts, a bounded writer, file types, terminal UIs                    | [io.md](src/Io/docs/io.md)                  |
| `stdx.json`    | JSON, JSONC and JSON5 into your own type                                                                 | [json.md](src/json/docs/json.md)            |
| `stdx.log`     | A `std.log` backend with time, a run time level, escaping, a file copy and a limit for lines that repeat | [log.md](src/log/docs/log.md)               |
| `stdx.math`    | Statistics, sample summaries, calculations, small matrices and quaternions                               | [math.md](src/math/docs/math.md)            |
| `stdx.mem`     | Handles in a slot map, byte copies, the ends of lists, lines, a whole word search and byte sizes         | [mem.md](src/mem/docs/mem.md)               |
| `stdx.os`      | Run and measure programs, terminal restore, window resize, program folders and open in the default app   | [os.md](src/os/docs/os.md)                  |
| `stdx.shell`   | Quote, split and expand shell words, for sh, bash, zsh and fish                                          | [shell.md](src/shell/docs/shell.md)         |
| `stdx.simd`    | Sum, dot product and byte search with SIMD                                                               | [simd.md](src/simd/docs/simd.md)            |
| `stdx.sort`    | Find the n-th smallest item without a full sort                                                          | [sort.md](src/sort/docs/sort.md)            |
| `stdx.syntax`  | The shared parts of readers and writers: a cursor, runs of bytes, escapes and the place of an error      | [syntax.md](src/syntax/docs/syntax.md)      |
| `stdx.testing` | Snapshot tests, random and fuzz inputs, and an allocator that finds use of freed memory                  | [testing.md](src/testing/docs/testing.md)   |
| `stdx.time`    | Civil dates and times, and RFC 3339 text                                                                 | [time.md](src/time/docs/time.md)            |
| `stdx.trace`   | Spans and counters of each thread for Perfetto, and a dump of the last events on a crash                 | [trace.md](src/trace/docs/trace.md)         |
| `stdx.Uuid`    | UUID versions 4 and 7, and the text of any version                                                       | [uuid.md](src/uuid/docs/uuid.md)            |
| `stdx.vcs`     | The commits of a git or jj repository, and a copy of the files of one commit                             | [vcs.md](src/vcs/docs/vcs.md)               |
| `stdx.zon`     | Read, write and edit `.zon` files, keeping comments                                                      | [zon.md](src/zon/docs/zon.md)               |

## Use it

Add the package as a dependency in `build.zig.zon`, by path or with
`zig fetch --save`. Then add the module in `build.zig`:

```zig
const stdx = b.dependency("stdx", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("stdx", stdx.module("stdx"));
```

| Option            | Values                         | What it does                               |
| ----------------- | ------------------------------ | ------------------------------------------ |
| `log_export`      | `none` (default), `txt`, `zon` | The format of exported log files           |
| `snapshot_update` | off (default), on              | `stdx.testing.expectFile` writes its files |
| `trace`           | off (default), on              | `stdx.trace` records events                |

## Work on it

The checks are in [toolsx](https://github.com/zmscode/toolsx), a command line
tool in its own project. Before a commit, run:

```bash
toolsx check
```

It runs the format check, `lint`, the tests and `unrun-tests`. To run only the
tests:

```bash
zig build test
```

To make the API pages, serve them at <http://127.0.0.1:47180> and open them in
your browser:

```bash
toolsx docs
```

The server stops on Ctrl-C, or on the close button of a page. To change the port
or keep the browser closed:

```bash
toolsx docs --port=8000 --no-open-browser
```

The code follows the [style guide](docs/style.md), and the documentation follows
the [documentation guide](docs/documentation.md).

## Licence

MIT. See [LICENSE](LICENSE). Some parts are adapted from other code: see
[THIRD_PARTY.md](THIRD_PARTY.md).
