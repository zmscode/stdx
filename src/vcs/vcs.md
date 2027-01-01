# stdx.vcs

Reads the commits of a git or jj repository, and copies the files of one commit.

## When to use it

- A tool compares the current files with an older commit.
- A list must show recent commits, so that a user can select one.
- A user types a revision, and you need its commit.

## What is in it

### Repository

- `Repository.open`: finds the repository that has a folder.
- `Repository.log`: lists the newest commits.
- `Repository.resolve`: finds the one commit that a user names.
- `Repository.copyFiles`: writes the files of one commit into a folder.

### Types

- `Commit`: the id, short id, jj change id, time and title of a commit.
- `Kind`: git or jj.
- `Error`: why a function could not do its work.

## Defaults

- Output that the module keeps from `git` and `jj`: at most 16 MiB from each
  stream. More gives `error.StreamTooLong`. You cannot change it.
- Time: no limit. You cannot change it.

## Behaviour

- `open`, `log` and `resolve` take an arena. It keeps all text of the result.
- `copyFiles` takes an arena too. It streams the archive, so a large repository
  does not need a large memory.
- The module needs `git` in `PATH`. A jj repository needs `jj` too.
- It runs on macOS and Linux only, because it uses `stdx.os.run`.
- In a jj repository, `log` and `resolve` make jj take a snapshot of the working
  copy. `open` does not.
- `copyFiles` makes a temporary folder beside the destination, and deletes it.
  A failed copy can leave a part of the files.
- Each call starts one program or more, so do not call it in a loop without need.

## Design

The module runs `git` and `jj`. It does not read their files, whose formats can
change. Each function takes an arena, because a list of commits is many small
texts with one lifetime.

A jj repository keeps its commits in git data, so `copyFiles` uses git for both.
`git archive` leaves out files with the `export-ignore` attribute, which often
are tests or benchmarks. No option turns this off. Thus `copyFiles` makes a
temporary repository that borrows the objects, and turns the attribute off
there. A checkout with a temporary index was rejected, because it needs the
environment of the caller.

## Limits

- The errors do not have the text that `git` or `jj` wrote.
- A command has no time limit.
- `copyFiles` does not copy submodules or files that are not in the commit.
- `copyFiles` applies the line end attributes of the commit, such as `eol=crlf`.
- `copyFiles` takes an id. A branch name that looks like an id, such as `cafe`,
  gives `error.ToolFailed`.
- A partial clone can fail, when git does not have the objects.
- The `GIT_` variables of the environment can change what git reads.
