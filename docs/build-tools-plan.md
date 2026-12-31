# Build tools plan

_Written 1 January 2027 for Zig 0.17.1._

**The tools moved.** The build tools are now in `toolsx`, a project beside `stdx`.
Read each "step" in this file as a `toolsx` command. The parts about `tools/` and
`build.zig` helpers are from before the move.

This plan lists the build steps that we can add to `stdx`. Most of the ideas come
from [guardian](https://github.com/zmscode/guardian), our checker for Zig and Rust.

`stdx` already has these steps: `test`, `lint`, `mutate`, `test-mutate` and `docs`.

## Rules for each tool

1. One build step for each job. A `check` step only runs other steps.
2. A project that depends on `stdx` can add the step with one call in
   `tools/steps.zig`.
3. A tool reads the `.paths` of `build.zig.zon`. It gets a `.zon` config file only
   if a project needs to change its behaviour.
4. An exception is a comment in the source, with a reason.
5. Each tool is in `tools/<name>/`, with its notes and its tests.

## Order

| Order | Step                | Size            | State                        |
| ----- | ------------------- | --------------- | ---------------------------- |
| 1     | `unrun-tests`       | Small to medium | Done                         |
| 2     | `fmt-check`         | Very small      | Done                         |
| 3     | `check`             | Very small      | Done                         |
| 4     | `test-modes`        | Small           | Planned                      |
| 5     | Changes to `lint`   | Small           | Planned                      |
| 6     | Changes to `mutate` | Small to medium | Planned                      |
| 7     | `fuzz`              | Small to medium | Planned. Test `--fuzz` first |
| 8     | `callgraph`         | Large           | Later                        |

## unrun-tests

**Problem.** Zig compiles a test only when the compiler analyzes the type or file
that holds it. These tests do not run, and Zig gives no message:

- a test in a file that nothing imports
- a test in a file that only unused code imports
- a test in a type that nothing uses, also a `pub` type
- a test in a generic type that no test makes

We saw each of these cases with Zig 0.17.1.

**What it does.** It fails when a `test` block in the source is not in any test
program that `zig build test` runs.

**How it works.** For each test program, it builds a second copy with a test runner
that only writes the test names. Then it compares the names with each `test` block.

**Exception.** `// unrun-tests:allow: <reason>` on the line of the test, or on the line
above.

**Difference from guardian.** guardian follows each `@import` from the files in
`build.zig`. It finds files that nothing imports, but not unused types.

The details are in `src/unrun_tests/unrun_tests.md` in `toolsx`.

## fmt-check

**Problem.** The format check is a command that you must remember:
`zig fmt --check build.zig src tools`.

**What it does.** It fails when a file does not have the format of `zig fmt`. It
changes no file.

**How it works.** `b.addFmt(.{ .paths = paths, .check = true })`. No new tool is
necessary. `zig fmt` reads each file that you name as Zig, so the helper keeps only
the directories and the `.zig` and `.zon` files of `.paths`.

**Helper.** `tools.addFmtCheck(b, .{ .paths = paths })`.

## check

**Problem.** Before a commit you run several commands.

**What we know** (tested with Zig 0.17.1):

- `zig build` runs several named steps in one command:
  `zig build lint unrun-tests test`.
- Builds run at the same time. Steps that print while they run, such as `lint` and
  `mutate`, run one after the other, because each step takes the terminal.
- The arguments after `--` go to each step that takes them. Thus
  `zig build check -- --since HEAD` also gives `--since` to `lint`, which does not
  know it.

**Options.**

| Option                     | What you write                                                | For                              | Against                                                                                |
| -------------------------- | ------------------------------------------------------------- | -------------------------------- | -------------------------------------------------------------------------------------- |
| A. Nothing new             | `zig build fmt-check lint unrun-tests test`                   | No code                          | You type the list each time                                                            |
| B. A helper in `build.zig` | `tools.addCheck(b, &.{ fmt_check, lint, unrun, test_step });` | One line. The compiler checks it | To change the list, you edit `build.zig`                                               |
| C. `build_tools.zon`       | `.{ .check = .{ .fmt_check, .lint, .unrun_tests } }`          | The same style as `lint.zon`     | A second place for settings. It needs a name for each step and a way to give arguments |

**Decision: B.** The list is short, and `build.zig` already holds the settings of the
build. Add a `.zon` file only if a list must change without a change to
`build.zig`.

**What it runs in `stdx`.** `fmt-check`, `lint`, `unrun-tests` and `test`.

**ZLS.** ZLS 0.17.0 runs a step named `check`, with all that it depends on, when you
save a file. To stop that, set `enable_build_on_save` to `false`.

**Not in `check`: `mutate`.** To run it on changed lines only, `addMutate` first
needs an option for fixed arguments, such as `--since HEAD`.

## test-modes

**Problem.** The style guide asks for tests in Debug, ReleaseSafe and ReleaseFast,
and with each `log_export` value. `zig build test` runs one of these.

**What it does.** It runs the five test programs that the CI file lists: Debug,
ReleaseSafe, ReleaseFast, `log_export=txt` and `log_export=zon`.

**How it works.** One test program for each mode and value. `zig build` builds them at
the same time, so memory use is higher than for `test`.

**Helper.** For a dependent project, only the modes. The build options are its own.

## Changes to lint

1. **Only changed lines:** `zig build lint -- --since <ref>`. A project with old code,
   such as gui, can then use the rules without a large clean-up first. `mutate` has
   the code that finds changed lines.
2. **A rule for swallowed errors:** `catch {}` or `catch unreachable` without a comment
   that gives the reason. The style guide asks for the comment.
3. **A rule for error sets:** a `pub fn` that returns `!T` has no named error set.
   The style guide asks for one, except for functions that `std` calls.
4. **A rule for unused exceptions:** a `lint:allow` comment that allows nothing.
5. **Later, a baseline file:** it records the findings of today, and only new
   findings fail. guardian has this.

## Changes to mutate

1. **Accepted mutants:** a file that lists each mutant that no test can catch, with
   the reason. gui has such a list. Today, `// mutate:skip` hides all mutants on a
   line.
2. **A minimum score:** `--min-score <percent>` fails below the limit. guardian fails
   a change when tests catch less than half of the mutants in changed functions,
   once there are at least four.
3. **More kinds of mutant:** a `catch` or `orelse` handler becomes `unreachable`, a
   function body becomes a default value, and a compared number moves by one.
4. **Keep results:** do not run a mutant again when its code and tests did not
   change.
5. **The module graph:** a module of the tool cannot import a different module. gui
   has modules that do, so it cannot use `mutate` on all of its code yet.

## fuzz

**Problem.** `zig build test` gives a `std.testing.fuzz` test only its corpus and an
empty input. The guardian code says that `zig build test --fuzz` reports success even
when an input fails.

**What it does.** It runs the fuzz tests for many inputs, fails when an input fails,
and keeps that input for the corpus.

**Before the work starts.** Test that `--fuzz` works on macOS with Zig 0.17.1. We did
not test it. `stdx.testing.check` already makes 1000 random inputs in each normal
test run.

## callgraph

**Problem.** Recursion, or a large value on the stack, can crash a thread. A check
of one file does not find recursion through several files.

**How it works.** guardian reads the LLVM IR of a debug build and finds both.

**When.** Only when a project has a real need. It helps an app with threads, such as
gui, more than a library.

## Where the tools live

**Decision: `toolsx`, a project beside `stdx`.** It is one command line program
with `check`, `fmt-check`, `lint`, `unrun-tests`, `mutate` and `docs`. A project
needs no change to use it. The planned tools in this file now belong there.

**`stdx`.** `toolsx` depends on `stdx` by path, and `stdx` does not depend on
`toolsx`. Thus there is no loop. `stdx` no longer has `tools/` or the
`tools.add*` helpers.

**`unrun-tests`.** `toolsx` reads the compile commands from
`zig build test --verbose`. It gave the same results as the build step on a
project with nine tests that never run.

## Not planned

- **A ranked report of all findings** (`guardian report`). It is not a build check.
- **Claude Code hooks and `guardian init`.** They are not build tools.
- **A reducer for failing files.** Zig has `zig reduce`.
- **Rust support.** `stdx` is for Zig.
