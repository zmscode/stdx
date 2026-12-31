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

Zig makes the API pages from the source. Thus the source must explain itself. A
reader must understand a module without its code.

The generator shows only `pub` declarations. It reads `//!`, `///` and example
tests. It does not read `//` comments or `_test.zig` files.

### Modules and files

1. Start each file with a `//!` comment.
2. In the first line, tell what the file is for. Use one sentence.
3. In the root file of a module, also give these items:
    - the problem that the module solves
    - the main declarations, and when to use each one
    - a short example in a `zig` code block
    - the limits, and what the module does not do

### Declarations

1. Give each public declaration a `///` comment. This includes types, functions,
   constants, errors, fields and enum tags.
2. Give each private global variable and constant a clear label.
3. In the first line, tell what the item does or holds. Use simple words.
4. Define each term that a new reader may not know.
5. Give the facts that the types do not show:
    - units
    - ownership and lifetime
    - errors and limits
    - blocking behaviour
6. Explain why, not what. Do not repeat the name in other words.
7. Do not document imports.
8. Make sure that each statement is true for the pinned Zig version.

### Functions

1. Start the `///` comment with what the function does.
2. Put a `///` comment on each parameter. This includes `comptime` parameters and
   the first parameter of a method. Tell what it is, its unit and its permitted values.
3. In the function comment, tell what the function returns. Also tell when it
   returns `null`, `true` or `false`.
4. Tell who owns returned memory, and how long it stays valid.
5. Do not write "none" or repeat the type. Write what the caller must know.
6. Tell each condition that stops the program, such as an assertion.

### Errors

1. Put a `///` comment on each name in an error set. Tell what causes the error.
2. In the function comment, list the errors that the function returns, with the
   cause of each one.
3. For an error set from `std`, you cannot comment each name. List the errors that
   a caller may handle.

### Examples

1. Give each public function and each public type an example.
2. For a function, write a test with the name of the function (`test clampIndex`).
   Put it after the function, in the same file and the same container.
3. For a function that returns a type, do the same.
4. For other types and constants, put a `zig` code block in the `///` comment. The
   compiler does not check this block, so read it again when the type changes.
5. Show the usual use first. Keep each example short.
6. Put edge cases and failure tests in the `_test.zig` file, not in an example.
7. An example inside a type runs only if a `test {}` block names that type
   (`_ = Histogram(5);`). Add the type to the block, then check that the test runs.

This is the pattern:

```zig
//! Helpers to keep an index in the range of a list.

const std = @import("std");

pub const ClampError = error{
    /// The list has no items, so no index is correct.
    EmptyList,
};

/// Keeps an index in the range of a list.
///
/// Returns `index`, or the index of the last item when `index` is too large.
///
/// Errors:
/// - `error.EmptyList`: `len` is 0.
pub fn clampIndex(
    /// The index that the caller wants. All values are permitted.
    index: usize,
    /// The number of items in the list.
    len: usize,
) ClampError!usize {
    if (len == 0) return error.EmptyList;

    return @min(index, len - 1);
}

test clampIndex {
    try std.testing.expectEqual(2, try clampIndex(10, 3));
}
```

### Design notes

Each file describes itself. Do not add an `.md` file for a module.

Put design decisions in the `//!` comment of the file that they apply to: why,
what you rejected and what you measured. Some older modules still have an `.md`
file. Move its content into the source when you document that module.

To make the pages, run `zig build docs`. Then serve them, because a browser cannot
open them from a file:

```bash
python3 -m http.server -d zig-out/docs
```

## Writing

Write all documentation, doc comments and error messages in Simplified Technical
English. Use the [asd-ste100 skill](https://github.com/danyuchn/asd-ste100-skill).

1. Use the active voice and simple tenses.
2. Give one instruction in each sentence.
3. Use a maximum of 20 words for an instruction and 25 words for a description.
4. Do not use semicolons or phrasal verbs.
5. Use one word for one thing. Do not change between synonyms.
6. Keep words such as "can" and "may" when the fact is not certain.

To check a file, run the linter from a copy of the skill:

```bash
python3 ~/.claude/skills/asd-ste100/scripts/ste-lint.py docs/style.md
```

## API design

1. Pass `Allocator` and `Io` as parameters. Do not hide globals, clocks or threads.
2. Separate pure code from code that reads the system. For example, `v4` receives
   random bytes, and `generateV4` gets them from the system.
3. Use buffers that the caller owns, when possible. Tell who frees the memory.
4. Set a limit on each read, list and loop that input controls.
5. Use a comptime option when it changes the structure of the code.
6. Use an enum, not a `bool`, when a `bool` makes the call unclear.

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
4. Give each loop a visible limit.

## Tests

1. Put each test in a `_test.zig` file in the `tests/` directory of its module
   (`src/math/tests/math_test.zig`). Do not put a test in a source file. Two
   exceptions are permitted:
    - an example test with the name of a function (`test clampIndex`)
    - a `test {}` block that only imports test files or names types
2. Test behaviour, not implementation details.
3. Test each failure path with `expectError`.
4. Write a fuzz test for each parser.
5. Use `std.testing.allocator` to test code that allocates memory.
6. Run the tests in Debug, ReleaseSafe and ReleaseFast.
7. Run the tests with each `log_export` value.

## Before you commit

Run these commands:

```bash
zig fmt --check build.zig src tools && zig build lint test
```

`zig build lint` checks some of these rules. Refer to [lint.md](../tools/lint/lint.md).
Each exception must have a reason: `// lint:allow <rule>: <reason>`.
