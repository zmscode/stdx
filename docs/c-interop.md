# A `stdx.c` module

_Written 2027-01-01, with Zig 0.17.1. This is a proposal for review. No code in
`src/` changed._

## The request

The request was a `stdx.c` module that makes C interop easier:

- a strong type that accepts `[]const u8` or `[:0]const u8`
- functions that convert to and from zero-terminated strings

The cause: one `parse` signature now works in `stdx.flags`, `stdx.csv` and
`stdx.env`, and it takes `[]const u8`. A settings or record struct cannot have a
`[:0]const u8` field in CSV or env. A program that gives such a value to C must
copy it first.

## Verdict

Build `stdx.c` with one string type and two pointer functions.

| Part                 | Recommendation | Reason                                      |
| -------------------- | -------------- | ------------------------------------------- |
| `StringZ(len_max)`   | Build          | `std` has no such field type                |
| `erase`, `restore`   | Build          | Two projects write this code                |
| Conversion functions | Do not build   | `std` and the language already convert      |

## Conversions: nothing to add

| From                | To                  | Code                                   |
| ------------------- | ------------------- | -------------------------------------- |
| `[:0]const u8`      | `[]const u8`        | Nothing. Zig converts it               |
| `[*:0]const u8`     | `[:0]const u8`      | `std.mem.span(pointer)`                |
| `[]const u8`        | `[:0]const u8`      | `arena.dupeSentinel(u8, text, 0)`      |
| `[]const u8`, path  | Zero-terminated     | `std.posix.toPosixPath(path)`          |

Thus a function that takes `[]const u8` already accepts both kinds of string. The
[style guide](style.md) does not permit wrappers over `std`.

## `StringZ`

A value that holds its own text, with a zero at the end. `csv`, `env` and
`flags` fill it through its `parse` function.

```zig
const Settings = struct { db_path: stdx.c.StringZ(256) = .literal("app.db") };

const settings = try stdx.env.load(Settings, arena, io, init.environ_map, .{});
_ = c.sqlite3_open(settings.db_path.slice(), &db); // slice() is [:0]const u8
```

```zig
pub fn StringZ(comptime len_max: usize) type {
    return struct {
        pub fn parse(text: []const u8) error{ TooLong, HasZero }!@This();
        pub fn literal(comptime text: []const u8) @This();
        pub fn slice(self: *const @This()) [:0]const u8;
        pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void;
    };
}
```

Good points:

- `csv`, `env` and `flags` need no change.
- It needs no allocator.
- It refuses a zero inside the text. With `dupeSentinel`, C reads only the text
  before that zero, and no error occurs.

Bad points:

- You must choose a maximum length.
- Each value takes that much memory, also when the text is short.
- `slice()` points into the value. Do not use it after the value is gone.
- `--help` shows `<value>` for such a flag, not `<text>`.
- We know of no program that loads settings or records and gives them to C.

## `erase` and `restore`

```zig
/// `pointer` as the `void *` that a C API carries for its callback.
pub fn erase(pointer: anytype) *anyopaque;

/// The typed pointer behind a `void *`. `Pointer` must be the type that was
/// given to `erase`.
pub fn restore(comptime Pointer: type, context: ?*anyopaque) Pointer;
```

```zig
register(onEvent, stdx.c.erase(&state));

fn onEvent(context: ?*anyopaque) callconv(.c) void {
    const state = stdx.c.restore(*State, context);
    state.count += 1;
}
```

- A value that is not a pointer to one item stops the build.
- A null context is a programmer error. `restore` panics in safe builds.
- `restore` cannot check that the type is the same as the type of `erase`.

Use in other projects:

- `mac-zig` has this pair in `src/cast.zig`.
- A private project writes `@ptrCast(@alignCast(context))` by hand in 11 places.

## Not included

| Idea                                   | Reason                                        |
| -------------------------------------- | --------------------------------------------- |
| A C `argv` builder                     | We found no project that gives an `argv` to C |
| A buffer for the last error of a C API | Only one project needs it                     |
| A maker of callback functions          | C APIs put the context in different positions |

## What we tested

In a copy of the repository, with a draft of `StringZ`:

- `stdx.fmt.parseValue`, `stdx.env.load`, `stdx.flags.parseSlice` and
  `stdx.csv` read the type, with a default and as an optional.
- `stdx.csv.Writer.writeRecord` writes it, and `flags` help shows its default.
- The two errors, `TooLong` and `HasZero`, occur.

`erase` and `restore` passed a separate round trip test, with a variable and a
constant pointer. We did not test them with a pointer to an `opaque` type. We did
not test the error messages that `flags` shows for `TooLong` and `HasZero`.

## Work to do

The size is S.

1. Add `src/c/c.zig` and `src/c/tests/c_test.zig`.
2. Add `pub const c` to `src/stdx.zig`, and the test import.
3. Do the two tests that are not done.
4. Add the changelog entry and run `toolsx check`.

## Questions for you

1. Is a fixed maximum length acceptable for `StringZ`?
2. Is `stdx.c` the place for `StringZ`, or do you prefer `stdx.mem`?
3. Will `mac-zig` use `stdx`? If it keeps its own `cast.zig`, only one project
   uses `erase` and `restore`. The [style guide](style.md) asks for more than one.
