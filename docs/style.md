# `stdx` Style Guide

Use this guide for all new code. Some older code does not obey all of the rules.

The models are [baskingspot/stdx](https://github.com/baskingspot/stdx) and
`zig-patterns`. If this guide has no rule, obey the Zig
[style guide](https://ziglang.org/documentation/master/#Style-Guide). If that
guide also has no rule, do what `std` does.

## What belongs in `stdx`

Add code only if all of these are true:

1. `std` does not do the same work. Read the `std` source of the pinned Zig version first.
2. More than one project can use it.
3. It depends only on `std`.
4. You can test it without other modules.

Do not wrap or re-export `std` only to change a name or to set an argument.

## Naming

1. Use the case that Zig's style guide gives:

    | What                                  | Case         | Example              |
    | ------------------------------------- | ------------ | -------------------- |
    | type, or function that returns a type | `TitleCase`  | `Uuid`, `Document`   |
    | other function                        | `camelCase`  | `parseLowercase`     |
    | variable, field, constant, namespace  | `snake_case` | `byte_len`, `zon`    |
    | error                                 | `TitleCase`  | `error.PathNotFound` |

2. Make each name unambiguous. A long name is acceptable, especially for internal code.
3. Do not repeat the namespace: `zon.Document`, not `zon.ZonDocument`.
4. A module that extends a `std` namespace takes its name (`fmt`, `mem`, `debug`).
   A concept that `std` does not have gets a new name (`log`, `Uuid`).
5. A name from `std` must have the same meaning here. If the behaviour is different,
   use a different name, or tell the difference in the first line of the doc comment.
6. Put units and bounds last: `size_max`, `len_min`, `timeout_ns`.
7. Do not name an index as a count or a size: `item_count`, `item_index`.
8. In `src/`, do not add an `x` suffix to an import name. Add it only if the name
   without the suffix shadows a declaration.

## Files and layout

1. Put only the public API in `src/stdx.zig`.
2. If a file is one type, give it the name of the type (`Uuid.zig`). If a file is a
   set of declarations, use `snake_case` (`fmt.zig`).
3. Make one directory in `src/` for each module. Put its test files in a `tests/`
   directory.
4. Import a different module only when the code needs it.
5. Do not export an empty module.

## Documentation

Obey the [documentation guide](documentation.md) for doc comments, overviews,
examples and error messages.

## API design

1. Pass `Allocator` and `Io` as parameters. Do not hide globals, clocks or threads.
2. Separate pure code from code that reads the system. For example, `v4` receives
   random bytes, and `generateV4` gets them from the system.
3. Use buffers that the caller owns, when possible. Tell who frees the memory.
4. Set a limit on each read, list and loop that input controls.
5. Use a comptime option when it changes the structure of the code.
6. Use an enum, not a `bool`, when a `bool` makes the call unclear.

## Types

1. Prefer a strong type for new code, so that the compiler finds a mix. For
   example, use `math.Percent`, not `f64`.
2. When some fields are valid only in some states, use a `union(enum)`.

## Pointers

1. If a function only reads through a pointer or a slice, make it read-only:
   `*const T` or `[]const T`.
2. Avoid a pointer to a pointer.
3. Avoid a function pointer.

Rules 2 and 3 are not absolute. Use one when `std` or the operating system needs
it, or when each other design is worse. Give the reason in a comment.

## Errors

1. Give each public function a named error set. A private function can infer its set.
2. Make the set from the `std` sets of the calls. The caller then gets the cause.
3. Add a new error name only if a caller does a different action for it.
4. Return an optional when "no value" is a normal result.
5. A function that `std` calls (`jsonStringify`, `jsonParse`) can infer its set.
6. Add a comment with the reason to each `catch {}` and `catch unreachable`.

## Assertions and panics

1. Assert only the conditions that a bug can break. Add many of these assertions.
2. Return an error for bad input from outside the program. Do not panic.
3. If a check costs more than the work, run it only in safe builds.

## Control flow

1. Use a maximum of 60 lines for a function.
2. In a `switch` on a `stdx` enum, list each tag. Do not use `else`.
3. Use a maximum of three branches in an `if` chain.
4. Give each loop a visible limit. A reader must see from the condition what
   ends the loop.
5. Do not write `while (true)`. Write the end in the condition instead:
    - a range, when the number of turns has a maximum: `for (0..turns_max)`
    - an optional, when each turn takes the next item: `while (next) |item|`
    - the state that ends the loop: `while (is_open)`, `while (count == 0)`

    This also applies to a loop that waits for the user. Do not hide the same loop
    behind a flag that never changes.

## Tests

1. Put each test in a `_test.zig` file in the `tests/` directory of its module
   (`src/math/tests/math_test.zig`). Do not put a test in a source file. One
   exception is permitted: a `test {}` block that only imports test files.
2. Test behaviour, not implementation details.
3. Test each failure path with `expectError`.
4. Write a fuzz test for each parser.
5. Use `std.testing.allocator` to test code that allocates memory.
6. Run the tests in Debug, ReleaseSafe and ReleaseFast.
7. Run the tests with each `log_export` value.

## Before you commit

Run this command:

```bash
toolsx check
```

`toolsx lint` checks some of these rules. Refer to `src/lint/lint.md` in `toolsx`.
Each exception must have a reason: `// lint:allow <rule>: <reason>`.
