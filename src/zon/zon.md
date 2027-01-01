# stdx.zon

Reads, writes and edits `.zon` files. `std.zon` parses and prints ZON. This module
adds files, memory ownership, error messages, edits that keep comments, and lists
that grow.

## When to use it

- You want to load a config file into a struct.
- You want to save a value to a file, and a reader must never see half of it.
- You want to change one setting in a file that a person wrote.
- You want to add records to a file over time.

## What is in it

### Read

- `read`: loads a file into a value.
- `readIfExists`: the same for a file that is optional.
- `parse`: parses text that you already have.
- `ReadOptions`: unknown fields, the size limit and the error messages.
- `Parsed`: a value and its memory, which you must free.

### Write

- `write`: saves a value, and replaces the file in one step.
- `writeBytes`: the same for text.
- `stringifyAlloc`: makes the text of a value.
- `writeTemplate`: makes a new file, such as a default config, and never replaces one.

### Change a file

- `Document`: edits a file and keeps its comments, order and layout.
- `ListFile`: a file that holds one list and grows by one item at a time.

A `Document` path is field names and list indexes with dots between them, such as
`rules.long_functions.level`. The empty path is the whole file.

## Example

```zig
// A tool changes one setting. The person keeps their comments.
try stdx.zon.writeBytes(io, .cwd(), "tool.zon",
    \\.{
    \\    // The longest function, in lines.
    \\    .lines_max = 60,
    \\    .include = .{"src"},
    \\}
    \\
);
var document: stdx.zon.Document = try .open(gpa, io, .cwd(), "tool.zon");
defer document.deinit();
try document.set("lines_max", 80);
try document.append("include", "bench");
try document.save(io, .cwd(), "tool.zon");

// The program then reads the settings into a struct.
const Config = struct { lines_max: u32 = 60, include: []const []const u8 = &.{} };
const parsed = try stdx.zon.read(Config, gpa, io, .cwd(), "tool.zon", .{});
defer parsed.deinit(); // frees everything that the value points into
std.debug.assert(parsed.value.lines_max == 80 and parsed.value.include.len == 2);
```

## Defaults

- `ignore_unknown_fields`: `false`. Set it in `ReadOptions`.
- `size_max`: 16 MiB, for `read`. Set it in `ReadOptions`.
- `errors`: `null`, so there are no error messages. Set a writer in `ReadOptions`.
- `name`: the path for `read`, and `input.zon` for `parse`. Set it in `ReadOptions`.
- `Document.open`: a size limit of 16 MiB. You cannot change it.

## Design

`write` syncs the new data before it replaces the old file. Without this, a power
failure can leave the new file empty. A replaced file keeps its permissions.

A `Document` keeps the text and its syntax tree, not the values. Thus an edit
changes only the bytes of one value. An edit that fails changes nothing.

`parse` and `read` first try a parser that reads the text directly into your type.
It reads booleans, integers, floats, enums, strings, slices, arrays, optionals,
structs, tuples and unions. For each other type, and for each text that it does
not accept, `std.zon` reads the text. Thus
the values and the error messages are those of `std.zon`.

An append does not read the old items. Each edit copies and parses the whole file, so its cost is in
proportion to the file size. This is one measurement on an Apple Silicon Mac, with
`-O fast` and a list of small structs. A file of 78 KB took 1.8 ms to parse and
1.4 ms for one `Document.set`. A file of 8 MB took 42 ms and 22 ms. That is good
for config files. It is not good for thousands of edits to a large file.

The tests compare 1,000 random list edits with an array. A longer run, which is not
in the repository, made 48,000 random struct edits against a model. It also checked
that comments stayed.

## Speed

Run the measurement with:

```bash
zig build zon-speed -Doptimize=ReleaseFast
```

The list compares `parse` with `std.zon.parse.fromSlice`, on an Apple Silicon Mac.
The texts are in [`examples/zon_speed.zig`](../../examples/zon_speed.zig).

- Small config: 8.2 times faster.
- 5000 records: 7.1 times faster.
- 5000 shapes, with enums, unions, optionals, tuples and arrays: 6.1 times faster.

## Limits

- A type that has a single pointer, a vector, a slice with a sentinel or a
  `comptime` field is read by `std.zon` alone, with no gain in speed.
- A wrong text is read two times, so its error takes longer.
- The parsers do not limit the depth of a type that contains itself. Limit the
  size of a text from a source that you do not trust.
- `write` drops the comments of the old file. Use a `Document` to keep them.
- A new struct or list replaces the comments inside the old one.
- A name that has a dot cannot be in a path.
- New lines end in `\n`, also in a file that uses `\r\n`.
- A save replaces a symbolic link with a regular file.
- A crash during an append can leave a `ListFile` unparseable.
- A `ListFile` takes an exclusive lock, so a second `open` waits, also in the same
  process.
