# stdx.testing

Test helpers that `std.testing` does not have.

## Snapshots

`expectFile` compares text with a file that you keep in version control.

```zig
try stdx.testing.expectFile(std.testing.io, .cwd(), "src/snapshots/help.txt", text);
```

To write the files again:

```bash
zig build test -Dsnapshot_update
```

Then read the change in version control before you commit it.

A project that depends on `stdx` passes the option on:

```zig
const snapshot_update = b.option(bool, "snapshot_update", "Write snapshot files") orelse false;
const stdx = b.dependency("stdx", .{ .target = target, .snapshot_update = snapshot_update });
```

- A relative path starts at the working directory of the test run. Set it with
  `run_tests.setCwd(b.path("."))`.
- A file that does not exist is an error without the option.
- The comparison is byte for byte.

For text that changes only with the code, `@embedFile` and
`b.addUpdateSourceFiles` also work, and the test then writes nothing.

## Random inputs

`check` runs a test body on random inputs, 1000 by default. When an input fails,
`check` makes it shorter. Then it prints the seed and the short input.

```zig
try stdx.testing.check({}, struct {
    fn run(_: void, gen: *stdx.testing.Gen) !void {
        var buffer: [64]u8 = undefined;
        const text = gen.slice(u8, &buffer);
        // Examine a property of `text`.
    }
}.run, .{ .runs = 1000 });
```

- Without `--fuzz`, a `testing.fuzz` test runs only its corpus and an empty input.
  `check` also makes random inputs in an ordinary test run.
- With `--fuzz`, a `check` test is a fuzz test.
- While `check` makes an input shorter, the output of each replay stays on stderr.
  Read the lines after `check: short input:`. We keep stderr visible so that a
  panic shows its message.
- A panic stops the process. `check` cannot make that input shorter.

## Report: what to take from testingx

_Reviewed 1 January 2027: [baskingspot/testingx](https://github.com/baskingspot/testingx)
at commit `609f009`, MIT. `check` and `Gen` are now in `stdx`._

### Summary

| Part of testingx                  | Decision          | Reason                                           |
| --------------------------------- | ----------------- | ------------------------------------------------ |
| `check` and `Gen`                 | Done              | `std` does not do this work. It needs only `std` |
| `fuzzBytes`                       | Not now           | It helps with seed corpora. We have none         |
| `b64`, `hex`, `fixtures`, `txtar` | No                | We have no user. `@embedFile` is sufficient      |
| `artifactDir`, `writeArtifact`    | No                | They need the testingx runner                    |
| Test runner                       | No                | It is a build tool, not a helper                 |
| Benchmarks                        | No                | This is different work from `testing`            |

### Changes in our copy

- We removed the `on_crash` hook, which operates only with the testingx runner.
- `shrink` does not hide stderr, so a panic shows its message.
- The code obeys our lint rules and our style guide.

### Effects to know

- **Seeds.** `zig build test` gives a new seed for each run. Thus a test can fail
  on one run and pass on the next. Use the printed seed to repeat the failure.
- **Mutation tests.** `mutate` does not set the seed, so each run uses the same
  inputs. One `check` test of `mem.lines` with 1000 inputs added less than 0.1 s.
  A slow test body can cost more. Use a smaller `.runs` value then.
- **Panics.** `check` cannot make the input shorter after a panic. The process stops.

### Next steps in our tests

Examine these tests:

- The `DefaultPrng` loops in `math_test.zig`, `uuid_test.zig` and `zon_test.zig`.
  Use `check` where a short failed input helps.
- The parser tests. A `check` test can make many inputs in an ordinary test run.

Keep a fixed loop when the test must use the same inputs on each run.

One small idea helps even without `check`. `draw` in `check.zig` selects small
values and limit values more frequently. Our random tests can do the same.

### When to look again

- **`fuzzBytes`:** when a parser gets seed files.
- **Fixtures:** when tests need many binary files.
- **Test runner:** when a project needs test filters or time limits. That project
  can depend on testingx. `mutate` has its own runner. The testingx runner does
  not support `--fuzz`.
- **Benchmarks:** when a change to `stdx` must show a speed result.

### What we verified

- Our copy and its tests pass with Zig 0.17.1 in Debug, ReleaseSafe and ReleaseFast.
- We did not run the testingx runner or its other tests.
- We did not build the other parts of testingx.
