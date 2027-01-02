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
- `ReadError` and `ParseError`: each error of a read and of a parse.

### Write

- `write`: saves a value, and replaces the file in one step.
- `writeBytes`: the same for text.
- `stringifyAlloc`: makes the text of a value.
- `writeTemplate`: makes a new file, such as a default config, and never replaces one.
- `WriteError` and `CreateError`: the errors of a write and of a new file.

### Change a file

- `Document`: edits a file and keeps its comments, order and layout.
- `ListFile`: a file that holds one list and grows by one item at a time.

A `Document` path is field names and list indexes with dots between them, such as
`rules.long_functions.level`. The empty path is the whole file. <!-- docs:allow overview_names: an example path in a `.zon` file -->

## Defaults

- `ignore_unknown_fields`: `false`. Set it in `ReadOptions`.
- `size_max`: 16 MiB, for `read`. Set it in `ReadOptions`.
- `errors`: `null`, so there are no error messages. Set a writer in `ReadOptions`.
- `name`: the path for `read`, and `input.zon` for `parse`. Set it in `ReadOptions`.
- `Document.open`: a size limit of 16 MiB. You cannot change it.

## Configuration

This module reads no `config.zon` key and has no build option. The caller gives
each setting in the code.

## Behaviour

- Ownership: call `deinit` on each `Parsed` value. It frees everything that the
  value points into. Free the text of `stringifyAlloc` with your allocator.
- Ownership: a `Document` has its own copy of the text. A slice from `bytes` or
  `raw` is valid until the next edit or `deinit`.
- Errors: `read` and `parse` write messages only for `error.ParseZon`, and only
  when `ReadOptions.errors` is set.
- Files: `write` and `writeBytes` replace the file in one step and make the
  parent directories. `writeTemplate` gives `error.PathAlreadyExists` for a file
  that exists.
- Durability: `write`, `writeBytes` and `writeTemplate` sync the data.
  `ListFile.append` does not sync.
- Threads: the module has no global state. Do not share one `Document` or
  `ListFile` between threads without your own lock.
- Blocking: `ListFile.open` waits while another handle holds the lock.
- Cost: an edit of a `Document` is in proportion to the file size. An append to a
  `ListFile` is not.

## Design

`write` syncs the new data before it replaces the old file. Without this, a power
failure can leave the new file empty. A replaced file keeps its permissions.

A `Document` keeps the text and its syntax tree, not the values. Thus an edit
changes only the bytes of one value. An edit that fails changes nothing.

`parse` and `read` first try a parser that reads the text directly into your type.
It reads each type that `std.zon` can read, but not one with a `volatile`
pointer. For each text that it does not accept, such as one with a hexadecimal
number, `std.zon` reads the text. Thus the values and the error messages are
those of `std.zon`.

An append does not read the old items. Each edit copies and parses the whole file, so its cost is in
proportion to the file size. This is one measurement on an Apple Silicon Mac, with
`-O fast` and a list of small structs. A file of 78 KB took 1.8 ms to parse and
1.4 ms for one `Document.set`. A file of 8 MB took 42 ms and 22 ms. That is good
for config files. It is not good for thousands of edits to a large file.

The tests compare 1,000 random list edits with an array. A longer run, which is not
in the repository, made 48,000 random struct edits against a model. It also checked
that comments stayed.

## Limits

- A type that has a `volatile` pointer is read by `std.zon` alone, with no gain in
  speed.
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
