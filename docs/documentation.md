# `stdx` Documentation Guide

Use this guide for all documentation, doc comments and error messages. The
[style guide](style.md) has the rules for the code.

Zig makes the API pages from the source. Thus the source must explain itself. A
reader must understand a module without its code.

The generator shows only `pub` declarations. It reads `//!` and `///` comments. It does not read `//` comments or `_test.zig` files.

## Modules and files

1. Start each file with a `//!` comment.
2. In the first line, tell what the file is for. Use one sentence.
3. Give each module an overview in `<module>.md`, beside its root file
   (`src/math/math.md`). `toolsx docs` shows it when a reader selects the
   module. Give these items, in this order:
    - what the module is for, after the `# stdx.<module>` title
    - "When to use it": the problems that the module solves
    - "What is in it": each main declaration, and when to use it
    - "Example": one realistic task in a `zig` code block, with comments
    - "Defaults": each default value that the module uses (refer to rule 6)
    - "Design": why the module is as it is
    - "Limits": what the module does not do
4. Use a `##` heading for each item after the first. In "What is in it", a `###`
   heading and its list make one card on the page. The card shows the names, and
   each name has its line as a tooltip. Use only headings,
   paragraphs, lists, links, inline code and code blocks. `src/math/math.md` is
   the model.
5. In the `//!` comment of the root file, give the first line of the overview and
   the name of the `.md` file.
6. Declare each default value that the module uses in the "Defaults" part of the
   overview. A default value is a value that the module uses when the caller
   gives none. Examples are an option, a limit, a timeout and a setting of
   `config.zon`. Give its name, its value, its unit and how to change it. If the
   module has no default values, do not add the part.

## Declarations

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

## Functions

1. Start the `///` comment with what the function does.
2. Put a `///` comment on each parameter. This includes `comptime` parameters and
   the first parameter of a method. Tell what it is, its unit and its permitted values.
3. In the function comment, tell what the function returns. Also tell when it
   returns `null`, `true` or `false`.
4. Tell who owns returned memory, and how long it stays valid.
5. Do not write "none" or repeat the type. Write what the caller must know.
6. Tell each condition that stops the program, such as an assertion.

## Errors

1. Put a `///` comment on each name in an error set. Tell what causes the error.
2. In the function comment, list the errors that the function returns, with the
   cause of each one.
3. For an error set from `std`, you cannot comment each name. List the errors that
   a caller may handle.

A private function has a page too, because a link in the source code opens it.
Give it the same comments, but no code block: nothing can compile it from outside
the file. Use a value in the text instead.

## Examples

1. Give each public function and public type a short example in a `zig` code block
   in its `///` comment.
2. Give the root file of a module an example in its `//!` comment.
3. Do not put an example test in a source file. The compiler does not check a code
   block, so read it again when the type changes.
4. Test each public function in the `_test.zig` file.
5. Show the usual use first. Give the example a realistic task.
6. Explain the example with comments: the problem, each step and the result.

This is the pattern:

````zig
//! Helpers to keep an index in the range of a list.

const std = @import("std");

pub const ClampError = error{
    /// The list has no items, so no index is correct.
    EmptyList,
};

/// Keeps an index in the range of a list.
///
/// ```zig
/// const index = try clampIndex(10, 3); // 2
/// ```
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
````

## Design notes

Put the design decisions of a module in the "Design" part of its overview: why,
what you rejected and what you measured. Put a decision about one declaration in
its `///` comment. Do not copy the API list of the doc comments into other files.

To read the pages, run `toolsx docs`. It builds them, serves them on this
computer and opens them.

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
python3 ~/.claude/skills/asd-ste100/scripts/ste-lint.py docs/documentation.md
```
