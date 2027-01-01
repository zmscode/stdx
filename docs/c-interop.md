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

Build `stdx.c` with one string type, two pointer functions and one test
function.

| Part                 | Recommendation | Reason                                      |
| -------------------- | -------------- | ------------------------------------------- |
| `StringZ(len_max)`   | Build          | `std` has no such field type                |
| `erase`, `restore`   | Build          | Two projects write this code                |
| `expectSameLayout`   | Build          | It finds a C header that went out of date   |
| Conversion functions | Do not build   | `std` and the language already convert      |

## Pros and cons of `stdx.c`

| Pros                                          | Cons                                                   |
| --------------------------------------------- | ------------------------------------------------------ |
| One place for the C boundary                  | A small module: most of the work is already in `std`   |
| A zero inside a string becomes an error       | `StringZ` has no known user                            |
| No allocator, and it depends only on `std`    | `mac-zig` already has its own pointer functions        |
| A test finds a C header that is out of date   | The name `c` can hide an import such as `const c = …`  |
| Neither library that we read has a string type | Thus there is no proven design to copy                |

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

## `expectSameLayout`

A C library that you write in Zig needs a header. A private project keeps a
header of 212 lines in step by hand, and we found no check of it. A wrong field
gives wrong data at run time, not a build error.

```zig
/// Fails the test when two `extern` structs differ in size, alignment, field
/// names, field offsets or field sizes.
pub fn expectSameLayout(comptime Zig: type, comptime C: type) !void;
```

```zig
const header = @import("header"); // from b.addTranslateC in build.zig

test "the header matches" {
    try stdx.c.expectSameLayout(Diagnostic, header.rk_diagnostic);
}
```

- It does not check functions, enum values or field types of the same size.
- `mac-zig` checks size and alignment for the same reason, in `cArray`.

## What can come up later

| Need                                   | Where we saw it            | Recommendation                          |
| -------------------------------------- | -------------------------- | --------------------------------------- |
| Write a C header from Zig types        | TigerBeetle                | Later. Large, and the check is enough   |
| Turn C status codes into Zig errors    | `mac-zig`                  | No. Each library has its own codes      |
| Read `errno`                           | TigerBeetle                | No. `std.posix.errno` does this         |
| Load a dynamic library                 | A private project          | No. `std.DynLib` does this              |
| C bit flags                            | `mac-zig`                  | No. Use a `packed struct`               |
| Create and destroy an exported handle  | A private project          | Wait for a second project               |
| A C `argv` for `execve`                | TigerBeetle takes one      | Wait. No project of ours builds one     |
| A value that means "none", such as -1  | `baskingspot/stdx`         | Not C only. Consider it as its own idea |

## Other libraries

We read [baskingspot/stdx](https://github.com/baskingspot/stdx) at `e35cecd` and
[TigerBeetle](https://github.com/tigerbeetle/tigerbeetle) at `aea893f`.

**baskingspot/stdx:** we found no helper for C interop. It has socket option
functions over POSIX calls, and `sentinel.Optional`, which packs an optional into
a value of the same size. That is not about zero-terminated text.

**TigerBeetle `src/stdx`:** we found no string type and no pointer helper.

- It declares Windows functions by hand in `windows.zig`.
- Its `execveZ` takes zero-terminated arguments from the caller, and
  `std.posix.toPosixPath` copies paths.
- Its `flags` accepts `[:0]const u8` fields, as `stdx.flags` does.

**TigerBeetle, outside `stdx`:** the C client generates `tb_client.h` from the
Zig types (`tb_client_header.zig`), and a test compares the two. It writes
`@ptrCast(@alignCast(context))` by hand.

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
constant pointer. A draft of `expectSameLayout` passed with two equal Zig
structs. We did not test it with a translated header. We did not test `erase` and
`restore` with a pointer to an `opaque` type. We did not test the error messages
that `flags` shows for `TooLong` and `HasZero`.

## Work to do

The size is S.

1. Add `src/c/c.zig` and `src/c/tests/c_test.zig`.
2. Add `pub const c` to `src/stdx.zig`, and the test import.
3. Do the tests that are not done.
4. Add the changelog entry and run `toolsx check`.

## Questions for you

1. Is a fixed maximum length acceptable for `StringZ`?
2. Is `stdx.c` the place for `StringZ`, or do you prefer `stdx.mem`?
3. Will `mac-zig` use `stdx`? If it keeps its own `cast.zig`, only one project
   uses `erase` and `restore`. The [style guide](style.md) asks for more than one.
