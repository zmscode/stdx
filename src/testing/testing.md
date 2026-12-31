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

## Report: what to take from testingx

_Reviewed 1 January 2027: [baskingspot/testingx](https://github.com/baskingspot/testingx)
at commit `609f009`, MIT. These are proposals. `stdx` has none of this code yet._

### Summary

Take one thing: `check` and `Gen`, from `src/check.zig`.

| Part of testingx | Decision | Reason |
| --- | --- | --- |
| `check` and `Gen` | Copy, then change | `std` does not do this work. It needs only `std` |
| `fuzzBytes` | Not now | It helps with seed corpora. We have none |
| `b64`, `hex`, `fixtures`, `txtar` | No | We have no user. `@embedFile` is sufficient |
| `artifactDir`, `writeArtifact` | No | They need the testingx runner |
| Test runner | No | It is a build tool, not a helper |
| Benchmarks | No | This is different work from `testing` |

### 1. Copy `check` and `Gen`

`check` runs a test body on random inputs, 1000 by default. When an input fails,
`check` makes it shorter. Then it prints the short input and the seed.

This fills a gap:

- Without `--fuzz`, a `testing.fuzz` test runs only its corpus and an empty input.
  Our fuzz tests give no corpus.
- Our random tests with `DefaultPrng` do not make a failed input shorter.
- With `--fuzz`, the same `check` test is a fuzz test.

The use in `stdx` can look like this:

```zig
try stdx.testing.check({}, struct {
    fn run(_: void, gen: *stdx.testing.Gen) !void {
        var buffer: [64]u8 = undefined;
        const text = gen.slice(u8, &buffer);
        // Examine a property of `text`.
    }
}.run, .{});
```

### 2. Changes to make in the copy

**Remove the crash report.** The `on_crash` hook operates only with the testingx
runner. Remove the hook, `Record`, `printCrash` and `holdOutput`.

**Show a panic.** While `shrink` runs, it discards all output to stderr. The default
panic handler writes to stderr. Thus a panic in this step can show no message.
We found this from the code, and did not test it.
The simple fix is to keep stderr visible. The cost is much output from
`expectEqual` while `check` makes the input shorter.

**Obey the linter.** We ran `tools/lint.zon` on `check.zig`:

| Rule | Result | Change |
| --- | --- | --- |
| `switch_else` | 3 errors | List the tags, or add `lint:allow` with a reason |
| `debug_print` | 1 error | Add `lint:allow`: a test helper has no other output |
| `minmax_prefix` | 1 warning | Rename `max_shrink_tries` to `shrink_tries_max` |

No function is longer than 60 lines. The longest is `shrink`, with 59 lines.

**Obey the style guide.**

- Move the tests to `check_test.zig`.
- Add a `test check` example.
- Write the comments in Simplified Technical English.
- Give each public function a named error set, where `std` permits one.
  `check` returns the errors of the test body, so it can keep `anyerror`.

**Record the source.** Add a testingx section to `THIRD_PARTY.md`, with the commit
and the MIT notice. Add `check` to `CHANGELOG.md` and `README.md`.

### 3. Effects to know before you use it

- **Seeds.** `zig build test` gives a new seed for each run. Thus a test can fail
  on one run and pass on the next. Use the printed seed to repeat the failure.
- **Mutation tests.** 1000 inputs for each mutant can make `zig build mutate`
  much slower. Use a smaller `.runs` value if necessary. We did not measure this.
- **Panics.** `check` cannot make the input shorter after a panic. The process stops.

### 4. Use it in our tests

After the copy, examine these tests:

- The `DefaultPrng` loops in `math_test.zig`, `uuid_test.zig` and `zon_test.zig`.
  Use `check` where a short failed input helps.
- The parser tests. A `check` test can make many inputs in an ordinary test run.

Keep a fixed loop when the test must use the same inputs on each run.

One small idea helps even without `check`. `draw` in `check.zig` selects small
values and limit values more frequently. Our random tests can do the same.

### 5. When to look again

- **`fuzzBytes`:** when a parser gets seed files.
- **Fixtures:** when tests need many binary files.
- **Test runner:** when a project needs test filters or time limits. That project
  can depend on testingx. `mutate` has its own runner. The testingx runner does
  not support `--fuzz`.
- **Benchmarks:** when a change to `stdx` must show a speed result.

### What we verified

- `check.zig` and its tests compile with Zig 0.17.1 (`zig test --test-no-exec`).
- We did not run the testingx tests.
- We did not build the other parts of testingx.
