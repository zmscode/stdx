# unrun-tests

`zig build unrun-tests` fails when a `test` block never runs.

## Why

Zig compiles a test only when the compiler analyzes the type or the file that holds
it. Zig gives no message for a test that it does not compile. Thus a test can look
good and never run. These tests do not run:

- a test in a file that nothing imports
- a test in a file that only unused code imports
- a test in a type that nothing uses, also a `pub` type
- a test in a generic type that no test makes

## Use

```bash
zig build unrun-tests
```

A project that depends on `stdx` adds the step with one call. Make the call after
the last `test_step.dependOn`:

```zig
const tools = @import("stdx").tools;
const stdx = b.dependency("stdx", .{});
const paths: []const []const u8 = &@import("build.zig.zon").paths;

_ = tools.addUnrunTests(b, stdx, .{ .test_step = test_step, .paths = paths });
```

## When a test never runs

- For a file, import it in a `test {}` block: `_ = @import("tests/foo_test.zig");`.
- For a type, name it in a `test {}` block: `_ = Foo;`.
- Or delete the test.

To keep a test that does not run, put a comment with a reason on its line, or on
the line above:

```zig
// unrun-tests:allow: needs a Linux kernel
test "uses io_uring" {}
```

## How it works

1. The step finds each test program that your `test` step runs. It also follows the
   steps that the `test` step depends on.
2. For each program, it builds the same module with `runner.zig`. This runner
   writes the names of the tests and runs none.
3. The tool reads each `.zig` file of `.paths` and finds each `test` block.
4. A name such as `math.tests.math_test.test.adds` gives the file and the test. The
   names of the types before the test must match the types in the source.
5. The compiler names some types itself, such as a type from a labeled block. Then
   the file and the test name must match.

## Limits

- The step knows only which tests the compiler puts in a program. A test that
  returns `error.SkipZigTest` counts as run.
- The step checks the target and the options of your `test` step. A test that only
  a different platform compiles shows as never run.
- The step runs its programs on this computer. Do not use it with a `test` step that
  builds for a different computer.
- The step builds each test program one more time.
- A test program that your `test` step does not run is not checked. Its tests show
  as never run.
- The tool reads names as Zig 0.17.1 makes them. A new Zig version can change them.
