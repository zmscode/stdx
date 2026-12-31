# stdx.zon

Reading, writing and editing `.zon` files. `std.zon` does the parsing and the printing; this adds files, ownership, error messages, edits that keep comments, and lists that grow.

## Which one to use

| You want to                                 | Use                                                 |
| ------------------------------------------- | --------------------------------------------------- |
| Load a config into a struct                 | `read`, or `readIfExists` when the file is optional |
| Parse text you already have                 | `parse`                                             |
| Save a value you built                      | `write`                                             |
| Make a new file from text, such as defaults | `writeTemplate`                                     |
| Change one setting in a file a person wrote | `Document`                                          |
| Add records to a file over time             | `ListFile`                                          |

## Reading and writing

```zig
var parsed = try stdx.zon.read(Config, gpa, io, .cwd(), "app.zon", .{ .errors = stderr });
defer parsed.deinit(); // frees everything the value points into

try stdx.zon.write(gpa, io, .cwd(), "out/app.zon", parsed.value);
```

- A parse error gives `error.ParseZon`, and `errors` gets `app.zon:3:13: error: ..`.
- `write` makes the directories, syncs the new data, replaces the file in one step and keeps its permissions. It drops the comments of the old file.

## Editing

```zig
var document: stdx.zon.Document = try .open(gpa, io, .cwd(), "tools/lint/lint.zon");
defer document.deinit();

try document.set("rules.long_functions.lines_max", 80);
try document.set("rules.index_names.level", .warn);
try document.append("include", "bench");
try document.remove("exclude.2");
try document.save(io, .cwd(), "tools/lint/lint.zon");
```

A path is field names and list indexes joined by dots. The empty path is the whole file.

| Method              | What it does                                      |
| ------------------- | ------------------------------------------------- |
| `set`, `setRaw`     | Replaces a value, or adds a missing last field    |
| `append`            | Adds an item to a list                            |
| `remove`            | Removes a field or item                           |
| `get`, `raw`, `has` | Reads one value, its text, or whether it is there |

- Comments, order and layout outside the edited value stay. `remove` also takes the comment at the end of the removed line; comments on the lines above stay.
- Replacing a whole struct or list replaces the comments inside it.
- An edit that fails changes nothing.
- A name that holds a dot cannot be written in a path.
- New lines end in `\n`, also in a file that uses `\r\n`.
- `save` replaces a symbolic link with a regular file.

## Lists that grow

```zig
var list: stdx.zon.ListFile = try .open(io, .cwd(), "events.zon");
defer list.close(io);

try list.append(io, .{ .id = 7, .what = "started" });
```

The file is one list that parses after each append. It takes an exclusive lock, so a second process waits. A crash during an append can leave it unparseable. `appendWith` streams an item you write yourself.

The `.zon` log export is a `ListFile`.

## Speed

Reading is as fast as `std.zon`: it is the same parser. An append does not read the old items. Each edit copies and parses the whole file, so it costs in proportion to the file size.

Measured once on an Apple Silicon Mac, ReleaseFast, with a list of small structs:

| File                | `parse` | one `Document.set` |
| ------------------- | ------- | ------------------ |
| 1,000 items, 78 KB  | 1.8 ms  | 1.4 ms             |
| 100,000 items, 8 MB | 42 ms   | 22 ms              |

That is fine for config files. It is not for thousands of edits to a large file.

## Tests

`zon_test.zig` covers each call, comments, one line and many line layouts, `\\` strings and failed edits, and compares 1,000 random list edits with an array. A longer throwaway run made 48,000 random struct edits against a model and checked that comments survived.
