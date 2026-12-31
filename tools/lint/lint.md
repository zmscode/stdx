# lint

Checks Zig source against the rules in `lint.zon`. A project with no such file
gets the default rules, `default_zon` in [lint.zig](lint.zig). The linter reads
syntax only and knows no types.

```bash
zig build lint
```

To check some paths in place of the `include` list:

```bash
zig build lint -- src/zon
```

It exits with 1 when a `.reject` rule is broken or a file does not parse.

## In a different project

Add `stdx` as a dependency. Then call the helper from your `build.zig`:

```zig
const tools = @import("stdx").tools;
const stdx = b.dependency("stdx", .{});
const paths: []const []const u8 = &@import("build.zig.zon").paths;

_ = tools.addLint(b, stdx, .{ .paths = paths });
```

The step checks the `.zig` files of your `.paths`. To get a file of rules that you
can change, run:

```bash
zig build lint -- --init
```

This makes `lint.zon`, which the step then reads. It does not replace a file. Its
rules are not comments, because a rule that is left out is `.allow`.

## Rules

| Rule | Finds | Setting |
| --- | --- | --- |
| `long_functions` | A function over the limit. Functions that return a `type` are not counted | `lines_max` (60) |
| `abbreviations` | A declared name on the banned list | `banned` |
| `debug_print` | `std.debug.print` outside a test | |
| `if_chains` | An `if` chain with too many branches | `branches_max` (3) |
| `switch_else` | `else` in a `switch` whose other prongs are all `.tag` | |
| `minmax_prefix` | A name that starts with `min_` or `max_` | |
| `unbounded_loops` | `while (true)` and `.unlimited` | |
| `index_names` | A range capture named as a count or size | |

## Levels

| Level | Effect |
| --- | --- |
| `.allow` | Not checked. A rule that is left out is `.allow` |
| `.warn` | Printed |
| `.reject` | Printed, and the build fails |
| `.log` | Written to `log_path` (`zig-out/lint.log`), as a ZON list if it ends in `.zon` |

## An exception

Put this on the line, or the line above. The reason is required.

```zig
// lint:allow switch_else: every other error goes to the caller
```
