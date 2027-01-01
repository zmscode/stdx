# stdx.vcs

Reads the commits of a git or jj repository, and copies the files of one commit.

## When to use it

- A tool compares the current files with an older commit.
- A list must show recent commits, so that a user can select one.
- A user types a revision, and you need its commit.

## What is in it

- `Repository`: `open` finds the repository, `log` lists commits, `resolve` finds
  the commit of a text, and `copyFiles` writes its files.
- `Commit`: the id, short id, jj change id, time and first line of a commit.
- `Kind`: git or jj.
- `Error`: why a function could not do its work.

## Example

```zig
var arena: std.heap.ArenaAllocator = .init(gpa);
defer arena.deinit();
const a = arena.allocator();

// A folder `.jj` makes it a jj repository, also beside `.git`.
const repository = try stdx.vcs.Repository.open(a, io, ".");

// Show the newest commits in your own list.
const commits = try repository.log(a, io, 20);

// Put the files of the parent commit in a folder, for example to build them.
const revision = switch (repository.kind) {
    .git => "HEAD~1",
    .jj => "@-",
};
const old = try repository.resolve(a, io, revision);
try repository.copyFiles(a, io, old.id, ".zig-cache/old");
```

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
- A partial clone can fail, when git does not have the objects.
- The `GIT_` variables of the environment can change what git reads.
