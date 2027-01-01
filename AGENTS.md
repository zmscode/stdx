# Notes for agents

## Version control

This repository uses [jj](https://github.com/jj-vcs/jj), with a git repository
beside it. Use `jj` commands for status, diffs and commits.

- Commit only the files of your task: `jj commit <paths> -m "<message>"`.
  Other work can be in the same working copy.
- Always commit after you change files. Do not wait for the user to tell you.
- After each commit, move the `main` bookmark to it, because `jj commit` does
  not move it: `jj bookmark set main -r @-`.

## Workspaces

When you work in a separate `jj workspace`, bring the main checkout up to date
after you move `main`. Otherwise the owner builds the old code. Run this in the
main checkout, not in your workspace:

```bash
jj rebase -r @ -d main
```

The rebase keeps the changes that are not committed. If it makes a conflict, run
`jj undo` and tell the owner.

## Pushing

Push only when the user asks. Push with the script, not with `jj git push`. The
script is not in the repository, so it exists only on the computer of the owner:

```bash
scripts/push.fish
```

It pushes `main`, then moves the `stdx` pin of `toolsx` to that commit. It
checks `toolsx` first, and commits only its `build.zig.zon`. It does not push
`toolsx`.

## Spelling

Write Australian English everywhere: names in the code, comments, documentation,
the changelog and commit messages. For example:

- `colour`, `behaviour`, `neighbour`, not `color`, `behavior`, `neighbor`
- `centre`, `metre`, `grey`, not `center`, `meter` (the unit), `gray`
- `normalise`, `initialise`, `cancelled`, not `normalize`, `initialize`, `canceled`
- `licence` (noun), `maths` (in prose), `towards`, not `license`, `math`, `toward`

Public names follow this rule too, such as `ColourMode` and `Rect.fromCentre`.

Keep the spelling of a name that we do not own. For example: `std.math` and
`stdx.math`, `setColor`, `SetColorError`, `error.Canceled`, `serialize`,
`.optimize`, `NO_COLOR`, `CLICOLOR_FORCE`, the `LICENSE` file and the text of a
licence from another project.

## Changelog

[CHANGELOG.md](CHANGELOG.md) records each change that a user of `stdx` or a
contributor can see.

- Add the entry in the same task as the change, under "Not committed yet".
- When you commit, move the entries of that commit to the section for its date,
  and commit `CHANGELOG.md` with it.
- Other work can change the code at the same time. Before you say that the
  changelog is complete, compare it with `jj log` and `jj diff --stat`.

## Inspiration

- [baskingspot/stdx](https://github.com/baskingspot/stdx)
- `zig-patterns`, a local directory at `~/Projects/zig-patterns`. The pages are
  in `content/`.

[THIRD_PARTY.md](THIRD_PARTY.md) records the code that we took.

## Ideas

[docs/ideas.md](docs/ideas.md) is the list of ideas.
When you complete an item of `ideas.md`:

- Tick it (`- [x]`) and move it to the `## completed` section, at the bottom of
  the file.
- Write where it came from: its section, and its parent item if it has one.
- Write the date, the time and the commit that did the work.
- Commit `ideas.md` after the work, because the commit of the work must exist first.
- Leave an item that is only partly done in its place.

## Code

Obey the [style guide](docs/style.md) for code and the
[documentation guide](docs/documentation.md) for documentation. Before you commit, run:

```bash
toolsx check
```

[toolsx](https://github.com/zmscode/toolsx) is a separate project, in the
directory beside this one. Its README tells you how to install it.
