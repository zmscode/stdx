# Notes for agents

## Version control

This repository uses [jj](https://github.com/jj-vcs/jj), with a git repository
beside it. Use `jj` commands for status, diffs and commits.

- Commit only the files of your task: `jj commit <paths> -m "<message>"`.
  Other work can be in the same working copy.
- Always commit after you change files. Do not wait for the user to tell you.
- After each commit, move the `main` bookmark to it, because `jj commit` does
  not move it: `jj bookmark set main -r @-`.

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

[stdx-report.md](docs/stdx-report.md) records what we took from them, and why.

## Code

Obey the [style guide](docs/style.md). Before you commit, run:

```bash
toolsx check
```

[toolsx](https://github.com/zmscode/toolsx) is a separate project, in the
directory beside this one. Its README tells you how to install it.
