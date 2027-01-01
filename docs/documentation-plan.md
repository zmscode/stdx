# Plan: document each module

Date: 2027-01-01. The counts are from commit `3d730f56`.

## Goal

Each module of `stdx` obeys the rules of [documentation.md](documentation.md).
The plan includes all 23 modules. Phases 1 to 4 complete 22 of them. Phase 5
completes `stdx.Io`, which includes `stdx.Io.Terminal`.

## The state now

Most public declarations have a comment. The large gaps are in parameters,
private functions and examples.

| Rule                                          | Done  | Missing |
| --------------------------------------------- | ----- | ------- |
| Public declaration has a `///` comment        | 1,765 | 57      |
| Parameter has a `///` comment                 | 1,350 | 1,105   |
| Private function has a `///` comment          | 332   | 188     |
| Public function or type has a `zig` example   | 648   | 183     |
| Module has a correct overview                 | 15    | 8       |
| Root file of a module has an example in `//!` | 15    | 8       |

More facts:

- `toolsx lint` has no rule for comments or overviews. CI runs no linter.
- The compiler does not check the 702 `zig` blocks in the source comments. I
  checked only that the `stdx` names in them exist, and they do.
- 10 more Zig blocks have no `zig` tag.
- `fmt`, `mem`, `simd`, `sort` and `testing` have no overview.
- `debug.md` holds notes of ideas, not an overview.
- `flags.md` has other headings. `flags.md` and `math.md` have tables, which the
  docs page cannot show.
- The first line of the root file is not that of the overview in `Io`,
  `Io.Terminal`, `log`, `os`, `shell` and `Uuid`.

## Work for each module

The last four columns count what is missing.

| Phase | Module                | Lines | Overview       | Parameters | Private functions | Public items | Examples |
| ----- | --------------------- | ----- | -------------- | ---------- | ----------------- | ------------ | -------- |
| 1     | `sort`                | 106   | none           | 18         | 1                 | 0            | 2        |
| 1     | `simd`                | 91    | none           | 8          | 0                 | 0            | 3        |
| 1     | `debug`               | 52    | notes only     | 14         | 1                 | 0            | 4        |
| 2     | `zon`                 | 1,536 | correct        | 0          | 0                 | 0            | 0        |
| 2     | `Uuid`                | 495   | correct        | 0          | 0                 | 1            | 0        |
| 2     | `time`                | 417   | correct        | 0          | 0                 | 0            | 2        |
| 2     | `log`                 | 717   | correct        | 0          | 0                 | 0            | 1        |
| 2     | `config`              | 491   | correct        | 0          | 0                 | 0            | 0        |
| 3     | `colour`              | 501   | correct        | 9          | 0                 | 0            | 4        |
| 3     | `env`                 | 437   | correct        | 21         | 0                 | 0            | 3        |
| 3     | `csv`                 | 562   | correct        | 23         | 0                 | 0            | 5        |
| 3     | `vcs`                 | 395   | correct        | 37         | 3                 | 2            | 3        |
| 3     | `fmt`                 | 411   | none           | 16         | 3                 | 5            | 1        |
| 3     | `bench`               | 560   | correct        | 38         | 11                | 9            | 5        |
| 3     | `math`                | 6,218 | has a table    | 32         | 3                 | 1            | 7        |
| 3     | `Io` without terminal | 1,132 | correct        | 28         | 4                 | 0            | 2        |
| 4     | `mem`                 | 794   | none           | 61         | 5                 | 16           | 14       |
| 4     | `testing`             | 667   | none           | 69         | 10                | 3            | 11       |
| 4     | `shell`               | 688   | correct        | 36         | 11                | 0            | 5        |
| 4     | `heap`                | 1,283 | correct        | 91         | 22                | 1            | 7        |
| 4     | `os`                  | 1,392 | correct        | 104        | 29                | 4            | 18       |
| 4     | `json`                | 1,208 | correct        | 99         | 23                | 1            | 12       |
| 4     | `flags`               | 1,391 | other headings | 186        | 32                | 3            | 15       |
| 5     | `Io.Terminal`         | 6,732 | correct        | 215        | 30                | 11           | 59       |

"Correct" means that the file has the parts that the guide asks for. It does not
mean that each statement in it is true.

## Progress

Phases 2 to 5 were done on 2027-01-01, with `stdx.trace`, which is newer than
this plan. The README links and the changelog of phase 6 are done.

These items remain:

- Phase 0: `toolsx lint` has no documentation rules yet. Thus the rules cannot
  change to `.reject`, and CI does not check the documentation.
- Nobody read the pages in `toolsx docs` (step 12).
- The optional `//!` comments of the test files and `build.zig`.

## Phases

### Phase 0: the check

This phase can run at the same time as phase 1. Add documentation rules to
`toolsx lint`. Then each agent sees the same gaps, and the check stops new ones.
The rules find:

- a public declaration with no `///` comment (a re-export is an import, so it
  needs none)
- a private function or a parameter with no `///` comment
- a private global variable or constant with no label
- a file with no `//!` comment
- a public function or type with no `zig` block
- a module with no overview, with a part missing or with a table

Use the level `.warn` until phase 6, then `.reject`.

### Phase 1: pilot

Done on 2027-01-01, in commits `81c5c9eb`, `a6ee4a04` and `cd6934d8`. Read
"Conventions from the pilot" before phase 2.

Do `sort`, `simd` and `debug`. They are small, and they need each type of work.
Move the notes in `src/debug/docs/debug.md` to `docs/ideas.md` first. You review the
pilot before phase 2. It sets the length of a comment, the form of an example and
the contents of a card.

### Phase 2: modules that are almost complete

Do `zon`, `Uuid`, `time`, `log` and `config`. Each comment must agree with the
code. Add the few items that are missing.

### Phase 3: small gaps

Do `colour`, `env`, `csv`, `vcs`, `fmt`, `bench`, `math` and `Io` without the
terminal.

- `fmt` gets a new overview.
- The table in `math.md` becomes a list.

### Phase 4: large gaps

Do `mem`, `testing`, `shell`, `heap`, `os`, `json` and `flags`.

- `mem` and `testing` get new overviews.
- `flags.md` keeps its text under the headings of the guide. Its three tables
  become lists.

### Phase 5: the terminal

Do `Io.Terminal`, with one commit for each part:

- `screen`
- `draw`
- `widgets`
- `input`
- `escape`
- `terminal.zig`, `Theme.zig` and `Session.zig`

### Phase 6: close

- In `README.md`, link the overview of `fmt`, `mem`, `testing` and `Uuid`.
- Change the rules of phase 0 to `.reject`.
- Decide if CI must run `toolsx lint`.
- Optional: add `//!` to the 53 test files and to `build.zig`.
- Run `toolsx docs` and open the page of each module.

## Steps for each module

1. Run `jj log` and `jj status`. If other work changes the module, choose another.
2. Run the check on the module.
3. Read each file of the module fully.
4. Add the comments and the labels. Define each term that a new reader needs.
5. For each function, tell what it returns, who owns the memory and if it blocks.
6. Tell its errors, their causes and each panic. Get these facts from the code.
7. Add the missing examples, each with the `zig` tag. Use a realistic task and
   explain it with comments.
8. Compile each example of the module in a scratch test. Do not commit that test.
9. Update the overview and the `//!` comment of the root file. "What is in it"
   names each main declaration, and "Defaults" gives each default value.
10. Make sure that the check finds no gap, `ste-lint.py` finds no hard finding
    and `toolsx check` passes.
11. Compare the code before and after. Only comments, and the commas that
    `zig fmt` adds, can differ.
12. Read the page of the module in `toolsx docs`.
13. Add the changelog line, commit the files of the module and move `main`.

Obey these rules when you write:

- Do not repeat the name in other words. Give the unit and the permitted values.
- Do not write "none".
- Do not change code in a documentation commit. If you find a bug, report it.
- Keep each "Adapted from" line, because `THIRD_PARTY.md` depends on it.

## Conventions from the pilot

- The generated pages do not list an `anytype` parameter, so its comment does not
  show there. Keep the comment, and also say in the function comment what the
  caller must know.
- In a card, each code span of a list line becomes a name. Use one code span in
  each line of a card.
- Use cards in "What is in it", as in `math.md`, also for one group.
- A helper that passes parameters on can say "as for `nth`" in its function
  comment. Each parameter still has its own comment.
- Test each claim about a panic, an overflow or a build mode before you write it.
  The pilot found that `simd.sum` can wrap an integer with no panic.

## Work in parallel

No two modules share a source file, so several agents can work at one time.
Each agent uses its own jj workspace. It rebases on `main` before it moves
`main`. `CHANGELOG.md` can conflict.

## Not in this plan

- A test for each public function. That is test work. A name search finds no
  test for 71 of 651 public functions, and that count is approximate.
- New names for inline error sets, which is a code change. The 32 names in these
  sets still get comments.
- Fields of private types. The guide does not ask for them.

## Decisions

The plan uses these choices. Tell me if you want others.

1. Private functions get full comments, their parameters included, as the guide
   asks. They hold 982 of the 1,105 missing parameter comments. You decided this
   on 2027-01-01.
2. The notes in `debug.md` move to `docs/ideas.md`.
3. `flags.md` keeps all its text, under the headings of the guide.
4. The check goes into `toolsx`, not into `stdx`.

## Problems in toolsx

I found these in the code of `toolsx docs`. I did not test them in a browser.

- It serves only `<name>/<name>.md`, so it cannot show
  `Io/Terminal/terminal.md`.
- For `stdx.Io` it asks for `Io/Io.md`, but the file is `io.md`. This can fail on
  a case-sensitive disk.
