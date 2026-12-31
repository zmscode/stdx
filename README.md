# stdx

Things that could be in Zig's `std`, but are not.

It depends on `std` alone and needs Zig 0.17.1. It is at version 0.1.0, and the
API can change.

## What is in it

| Module         | What it does                                                                                             | Notes                                  |
| -------------- | -------------------------------------------------------------------------------------------------------- | -------------------------------------- |
| `stdx.config`  | The `config.zon` file of your own settings type, and the flags on top of it                              | [config.md](src/config/config.md)      |
| `stdx.debug`   | Assertions with a message, checked in every build mode                                                   | [debug.md](src/debug/debug.md)         |
| `stdx.Dict`    | Strings by key, with their own copies, in the order of insertion                                         | [dict.md](src/dict/dict.md)            |
| `stdx.flags`   | Command line flags and commands from a type, with `--help`                                               | [flags.md](src/flags/flags.md)         |
| `stdx.fmt`     | Strict parsing of integers, floats, booleans, durations and byte sizes                                   | [fmt.zig](src/fmt/fmt.zig)             |
| `stdx.heap`    | A startup-only allocator, and an allocator that counts and limits memory                                 | [heap.md](src/heap/heap.md)            |
| `stdx.Io`      | A writer with a limit, easy file paths, and terminal styles, input, links and raw mode                   | [io.md](src/Io/io.md)                  |
| `stdx.log`     | A `std.log` backend with time, a run time level, escaping, a file copy and a limit for lines that repeat | [log.md](src/log/log.md)               |
| `stdx.math`    | Statistics, calculations, small matrices and quaternions                                                 | [math.md](src/math/math.md)            |
| `stdx.mem`     | Handles in a slot map, byte copies and fills, lines, a whole word search and byte sizes                  | [mem.zig](src/mem/mem.zig)             |
| `stdx.os`      | Terminal restore on signals, window resize, program folders and open in the default app                  | [os.md](src/os/os.md)                  |
| `stdx.shell`   | Quote any bytes as one word for a shell                                                                  | [shell.zig](src/shell/shell.zig)       |
| `stdx.simd`    | Sum, dot product and byte search with SIMD                                                               | [simd.zig](src/simd/simd.zig)          |
| `stdx.sort`    | Find the n-th smallest item without a full sort                                                          | [sort.zig](src/sort/sort.zig)          |
| `stdx.testing` | Snapshot tests, and tests on random inputs                                                               | [testing.zig](src/testing/testing.zig) |
| `stdx.time`    | Civil dates and times, and RFC 3339 text                                                                 | [time.md](src/time/time.md)            |
| `stdx.Uuid`    | UUID versions 4 and 7, and the text of any version                                                       | [Uuid.zig](src/uuid/Uuid.zig)          |
| `stdx.zon`     | Read, write and edit `.zon` files, keeping comments                                                      | [zon.md](src/zon/zon.md)               |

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

The code follows the [style guide](docs/style.md).

## License

MIT. See [LICENSE](LICENSE). Some parts are adapted from other code: see
[THIRD_PARTY.md](THIRD_PARTY.md).
