# Notes for agents

## Version control

This repository uses [jj](https://github.com/jj-vcs/jj), with a git repository
beside it. Use `jj` commands for status, diffs and commits.

- Commit only the files of your task: `jj commit <paths> -m "<message>"`.
  Other work can be in the same working copy.
- Commit only when the user tells you to.
- `jj commit` does not move the `main` bookmark. To move it, use
  `jj bookmark set main -r @-`.

## Inspiration

- [baskingspot/stdx](https://github.com/baskingspot/stdx)
- `zig-patterns`, a local directory at `~/Projects/zig-patterns`. The pages are
  in `content/`.

[stdx-report.md](stdx-report.md) records what we took from them, and why.

## Code

Obey the [style guide](docs/style.md). Before you commit, run:

```bash
zig fmt --check build.zig src tools && zig build lint test
```
