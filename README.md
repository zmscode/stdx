# stdx

Things that could be in Zig's `std`, but are not.

It depends on `std` alone and needs Zig 0.17.1. It is at version 0.1.0, and the
API can change.

## What is in it

| Module | What it does | Notes |
| --- | --- | --- |
| `stdx.debug` | Assertions with a message, checked in every build mode | [debug.md](src/debug/debug.md) |
| `stdx.flags` | Command line flags and commands from a type, with `--help` | [flags.md](src/flags/flags.md) |
| `stdx.fmt` | Small string helpers | [fmt.md](src/fmt/fmt.md) |
| `stdx.log` | A `std.log` backend with time, a run time level, escaping and a file copy | [log.md](src/log/log.md) |
| `stdx.math` | Statistics, calculations, small matrices and quaternions | [math.md](src/math/math.md) |
| `stdx.simd` | Sum, dot product and byte search with SIMD | [math.md](src/math/math.md) |
| `stdx.Uuid` | UUID versions 4 and 7, and the text of any version | [Uuid.zig](src/uuid/Uuid.zig) |
| `stdx.zon` | Read, write and edit `.zon` files, keeping comments | [zon.md](src/zon/zon.md) |

## Use it

Add the package as a dependency in `build.zig.zon`, by path or with
`zig fetch --save`. Then add the module in `build.zig`:

```zig
const stdx = b.dependency("stdx", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("stdx", stdx.module("stdx"));
```

| Option | Values | What it does |
| --- | --- | --- |
| `log_export` | `none` (default), `txt`, `zon` | The format of exported log files |

## Work on it

```bash
zig build test
```

```bash
zig build lint
```

The code follows the [style guide](docs/style.md). The lint rules are in
[lint.md](tools/lint.md).

## License

MIT. See [LICENSE](LICENSE).
