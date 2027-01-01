# stdx.Io

Writers, paths, file types and terminals that `std.Io` does not have.

## When to use it

- You collect output in memory, and another program controls how much there is.
- A person writes a path, such as `~/notes`, that must work on each system.
- You have a file, and want its type, its category or its media type.
- You want styles, links or the clipboard of a terminal.
- You want the size of the terminal window.

## What is in it

### Writers

- [`BoundedWriter`](BoundedWriter.zig): a writer that grows up to `size_max`
  bytes. `print`, `writeAll`, `writeByte`, `writeJson` and `writeZon` add to it.
- `printOrFlush`, `writeAllOrFlush` and `flushTo`: send the text on in place of
  a failure.
- [`allocPrint`](io.zig): formatted text in new memory, with a limit.

### Paths

- [`Path`](Path.zig): reads, writes and joins files from a path as a person
  writes it: with spaces, `~`, variables and either separator.
  `appPath` finds the folder of your program on each system, and `findUp` finds
  the top of a project from a folder inside it. `stat` gives the size, kind,
  permissions and times of a file.

```zig
const paths: stdx.Io.Path = .init(io, init.environ_map);
const file = try paths.appPath(gpa, .config, "notes", "settings.zon");
defer gpa.free(file);
if (!try paths.exists(file)) try paths.writeFile(file, ".{}");
```

### File types

- [`FileType`](FileType.zig): the common types of file. `fromPath` and
  `fromExtension` read the name, and `fromBytes` reads the magic number.
  Each type has a `category`, a `mediaType`, `extensions` and `isText`.

```zig
const kind = stdx.Io.FileType.fromPath(name) orelse return error.UnknownType;
if (kind.category() != .image) return error.NotAnImage;
```

### Terminals

- [`Terminal`](Terminal/terminal.zig): styles, hyperlinks, the clipboard, the
  screen, raw mode and the window size. `writeWithoutEscapes` removes escape
  codes from text. See [terminal.md](Terminal/terminal.md).

## Example

```zig
// A request handler collects a reply, which can have at most 1 MiB.
var reply: stdx.Io.BoundedWriter = .init(gpa, .mib(1));
defer reply.deinit();

for (names) |name| {
    // A full writer gives `error.LimitExceeded`, and keeps only whole lines.
    try reply.print("{s}\n", .{name});
}
send(reply.written());

// A preview for a log, which ends in "..." when the message is long.
var preview: stdx.Io.BoundedWriter = .initOptions(gpa, .{ .size_max = .b(80), .on_full = .truncate });
defer preview.deinit();
try preview.writeAll(message);

// Rows that go out in pages of at most 4 KiB. No row is in two pages.
var page: stdx.Io.BoundedWriter = .init(gpa, .kib(4));
defer page.deinit();
for (rows) |row| try page.printOrFlush(&stdout.interface, "{d},{s}\n", .{ row.id, row.name });
try page.flushTo(&stdout.interface);
```

## Design

`BoundedWriter` never makes its buffer longer than `size_max`. Thus a write that
fits in the buffer needs no check of the limit. A write that does not fit adds
nothing, unless `on_full` is `.truncate`.

A cut does not split a UTF-8 character. `writeJson` and `writeZon` never cut,
because a part of a value cannot be read.

`print`, `writeAll` and `writeByte` of `BoundedWriter` return the cause of a
failure. Code that takes a `*std.Io.Writer` uses the `writer` field. `std` permits
only `error.WriteFailed` there, so the `err` field holds the cause.

`FileType` has the common types only, because a full list has no end. Add a
type when a project needs it. It is an enum, so a `switch` on it shows each
place that a new type changes. Each type has one category. A fact that cuts
across categories, such as `isText`, is a function.

## Limits

- `FileType` does not read past the start of a file, so it does not check that
  the file is correct.
- A `.docx`, `.xlsx` or `.pptx` file is a ZIP file, and `fromBytes` gives
  `.zip`.
- Through the `writer` field, one call of `print` can be more than one write. Thus
  it can leave a part of its text. The `print` of `BoundedWriter` does not.
- A reader that streams into a full writer can return `error.WriteFailed` before
  it finds its own end. This also occurs when `on_full` is `.truncate`.
- There is no bounded reader. `std.Io.Reader.limited` does that work.
