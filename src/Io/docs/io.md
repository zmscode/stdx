# stdx.Io

Writers, paths, file watching, prompts, file types and terminals that `std.Io`
does not have.

## When to use it

- You collect output in memory, and another program controls how much there is.
- A person writes a path, such as `~/notes`, that must work on each system.
- You add, change, copy or remove files and folders.
- A program must act when a file changes.
- You print one line, or ask the person a question.
- You have a file, and want its type, its category or its media type.
- You want styles, links or the clipboard of a terminal.
- You want the size of the terminal window.

## What is in it

### Writers

- [`BoundedWriter`](../BoundedWriter.zig): a writer that grows up to `size_max`
  bytes.
- `init`: a writer that fails at the limit.
- `initOptions`: also selects what occurs at the limit.
- `OnFull`: fail, or cut the text.
- `print`: adds formatted text.
- `writeAll`: adds bytes.
- `writeByte`: adds one byte.
- `writeJson`: adds a value as JSON.
- `writeZon`: adds a value as ZON.
- `written`: the bytes in the writer.
- `Options`: the limit and `OnFull`, for `initOptions`.
- `truncation_marker`: the end of a cut text.
- `toOwnedSlice`: takes the bytes out, and the caller frees them.
- `printOrFlush`: sends the text on in place of a failure.
- `writeAllOrFlush`: the same, for bytes.
- `flushTo`: sends all the text on.
- [`allocPrint`](../io.zig): formatted text in new memory, with a limit.
- `Error`: the text does not fit.
- `PrintError`: why a format call failed.
- `clearRetainingCapacity`: removes the text and keeps the memory.

### Paths

- [`Path`](../Path.zig): works with files from a path as a person writes it, with
  spaces, `~`, variables and either separator.
- `appPath`: the folder of your program on each system.
- `findUp`: the top of a project, from a folder inside it.
- `readFileAlloc`: reads a whole file, up to a limit.
- `writeFile`: replaces a file in one step.
- `appendFile`: adds to the end of a file.
- `replaceInFile`: changes each place that has a text.
- `stat`: the size, kind, permissions and times.
- `list`: what is in a folder, as a `Listing`.
- `ListOptions`: how `list` reads a folder.
- `Entry`: one file or folder of a listing.
- `copy`: a file, or a folder with all that is in it.
- `move`: gives a new path.
- `deleteTree`: removes a folder with all that is in it.
- `ResolveError`: why a path was not resolved.
- `FindUpError`: why a search up the folders failed.
- `WriteFileError`: why a file was not written.
- `AppendError`: why text was not added.
- `MoveError`: why a move failed.
- `DeleteTreeError`: why a folder was not removed.

`Path` also has `resolve`, `expand`, `join`, `shorten`, `openFile`, `createFile`,
`createDirPath`, `exists`, `deleteDir` and `deleteFile`.

```zig
const paths: stdx.Io.Path = .init(io, init.environ_map);
const file = try paths.appPath(gpa, .config, "notes", "settings.zon");
defer gpa.free(file);
if (!try paths.exists(file)) try paths.writeFile(file, ".{}");
```

### Watching

- [`Watcher`](../Watcher.zig): tells you about each new, changed and removed file.
- `watch`: the method of `Path` that makes a watcher.
- `Change`: one new, changed or removed file.
- `skip_default`: the folder names that a watcher leaves out.
- `InitError`: why a watcher did not start.

```zig
var watcher = try paths.watch(gpa, &.{ "src", "config.zon" }, .{});
defer watcher.deinit();
// Wait at most one second.
if (try watcher.next(.fromSeconds(1))) |change| try reload(change.path);
```

The person who runs the program can change how it watches, with the `watch`
section of `config.zon`:

```zig
const Settings = struct { watch: stdx.Io.Watcher.Settings = .{} };
// After `stdx.config.File(Settings, text).load`:
var watcher = try paths.watch(gpa, &.{"src"}, parsed.value.watch.options());
```

The section has `interval_ms`, `recursive`, `skip` and `entries_max`. The program
selects the paths to watch.

### Printing and questions

- [`print`](../io.zig): formatted text to stdout, with no writer of your own.
- `printFile`: the same, to a file that you give.
- [`ask`](../prompt.zig): one line of text from the person.
- `confirm`: yes or no.
- `Default`: the answer for an empty line of a yes or no question.
- `choose`: one item of a list.
- `password`: a secret, which the terminal does not show.
- `PromptError`: why there is no answer.
- `PasswordError`: why there is no secret.
- [`select`](../select.zig): one item of a list, with the arrow keys.
- `selectMany`: any number of items.
- `Picker`: the state of such a question, for your own loop or a test.
- `SelectOptions`: how the list looks.
- `SelectError`: why there is no answer.

```zig
try stdx.Io.print(io, "found {d} files\n", .{count});
if (try stdx.Io.confirm(io, "Delete them?", .no)) try paths.deleteTree(gpa, "build");
```

### File types

- [`FileType`](../FileType.zig): the common types of file.
- `fromPath`: the type from a file name.
- `fromExtension`: the type from an extension.
- `fromBytes`: the type from the magic number at the start of a file.
- `category`: picture, sound, document and more.
- `mediaType`: the MIME type.
- `extensions`: the extensions of a type.
- `isText`: whether a person can edit the file as text.

```zig
const kind = stdx.Io.FileType.fromPath(name) orelse return error.UnknownType;
if (kind.category() != .image) return error.NotAnImage;
```

### Terminals

- [`Terminal`](../Terminal/terminal.zig): styles, links, the clipboard, the screen,
  raw mode and the window size. See [terminal.md](../Terminal/docs/terminal.md).

## Defaults

A caller can change each value of this list, unless the line says that it cannot.

### Writers

- `on_full`: `.fail`. Set it with `initOptions`.
- `truncation_marker`: the text `...` at the end of a cut. You cannot change it.

### Paths and folders

- `Path.dir`: the current folder. Set the `dir` field.
- `Path.system`: the system of the build. Set the `system` field.
- `ListOptions.recursive`: `false`.
- `ListOptions.skip`: no names.
- `ListOptions.entries_max`: 10,000 entries.
- `ListOptions.skip_unreadable`: `false`.
- `copy`: at most 1,000,000 entries in one folder tree. You cannot change it.

### Watching

- `interval`: 250 milliseconds between two looks. Set it in `Watcher.Options`.
- `recursive`: `true`.
- `skip`: `.git`, `.jj`, `.zig-cache`, `zig-out` and `node_modules`.
- `entries_max`: 10,000 entries for each watched folder.
- `Watcher.Settings`: the same four values in `config.zon`, with `interval_ms`
  in place of `interval`.
- `interval_ms_min`: a shorter `interval_ms` of `Watcher.Settings` becomes 10.
  You cannot change it.

### Printing and questions

- `print`: a buffer of 1024 bytes. You cannot change it.
- `confirm`: 3 attempts, and an answer of at most 64 bytes.
- `choose`: 3 attempts, and an answer of at most 64 bytes.

You cannot change the limits of `confirm` and `choose`.

- `select` and `selectMany`: 10 rows at a time. Set `SelectOptions.rows`.
- `SelectOptions.marks`: the marks of `Choices.Marks`. Set the `marks` field.
- `select`: at most `items_max`, 1024 items, show. You cannot change it.

## Configuration

The only `config.zon` section is the one of the watcher. The program gives it a
name, such as `watch`. [config.zon](config.zon) shows it.

| Key           | Type       | Default                                               | Effect                                   |
| ------------- | ---------- | ----------------------------------------------------- | ---------------------------------------- |
| `interval_ms` | `u32`      | 250                                                   | Time between two looks, at least 10      |
| `recursive`   | `bool`     | `true`                                                | Also watch the folders in a folder       |
| `skip`        | text list  | `.git`, `.jj`, `.zig-cache`, `zig-out`, `node_modules` | Names to leave out                       |
| `entries_max` | `usize`    | 10000                                                 | Most files and folders of one folder tree |

A program cannot change the defaults of this section. The module has no build
option.

## Behaviour

- Allocation: `Path` and `FileType` allocate nothing to start. A function that
  returns new memory takes an allocator, and the caller frees the result.
- Ownership: call `deinit` on a `BoundedWriter`, a `Watcher` and a `Listing`.
  `Change.path` stays valid until the next `next`. `Path` borrows the
  environment, which must live as long as it.
- Threads: `BoundedWriter` and `Watcher` have no lock. Use each from one task at
  a time. `print` calls from two tasks can mix their text.
- Blocking: the questions, `print` and `Watcher.next` block. `writeFile` blocks
  until the data is on the disk.
- Platforms: `Path.system` selects the rules for paths. Its default is the system
  of the build.
- Terminals: `select` and `selectMany` give `error.NotATerminal` when stdin or
  stderr is not a terminal. `password` reads one line when stdin is not a
  terminal.
- Panics: `replaceInFile` panics in each build mode when `old` is empty. In Debug
  and ReleaseSafe, `choose` panics for no items, and `selectMany` panics when
  `chosen` is shorter than `items`.
- Cost: `Watcher` reads each watched folder at each look. `print` writes and
  flushes at each call.

## Design

`BoundedWriter` never makes its buffer longer than `size_max`. Thus a write that
fits in the buffer needs no check of the limit. A write that does not fit adds
nothing, unless `on_full` is `.truncate`.

A cut does not split a UTF-8 character. `writeJson` and `writeZon` never cut,
because a part of a value cannot be read.

`print`, `writeAll` and `writeByte` of `BoundedWriter` return the cause of a
failure. Code that takes a `*std.Io.Writer` uses the `writer` field. `std` permits
only `error.WriteFailed` there, so the `err` field holds the cause.

`print` makes a buffer, writes and flushes in each call. Thus nothing stays in a
buffer when the program ends, and `stdx` keeps no global writer.

The questions go to stderr, so that stdout stays free for the output. `ask`,
`confirm` and `choose` read one byte at a time, and thus lose no answer to a
later question.

`writeFile` writes a new file, syncs it and then gives it the name of the old
one.

`deleteTree` refuses the root, the home folder, the current folder and their
parents. A typed path such as `~` or `..` is too easy to give by mistake.

`Watcher` reads the folders again and again. The system calls for file events
are different on each system, and network drives do not send them. One simple
way that works everywhere was the better start. The API permits a faster one
later.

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
- `Watcher` sees a change after at most one `interval`. A file that appears and
  goes between two looks gives no change. A large tree costs processor time.
- `writeFile` gives the file a new identity, so a hard link keeps the old
  contents. `appendFile` is not safe from two writers at the same time.
- `copy` is not one step. After a failure, a part of the copy can stay.
- `Watcher` does not report a folder that you watch, only what is in it. Thus a
  new empty folder gives no change.
- After a cut, a direct `writer.writableSlice` call can still add bytes when the
  cut left room. The other writes add nothing.
- `writeFile` on a link to a file that is not there gives `error.FileNotFound`.
- `move` to a different drive copies the target of a link, and removes the link.
- `password` on a terminal can lose bytes that the person types after Enter.
- CI runs the tests on Linux and macOS, not on Windows.
