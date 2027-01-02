# `stdx` Documentation Guide

Use this guide for all documentation, doc comments and error messages. The
[style guide](style.md) has the rules for the code.

Zig makes the API pages from the source. Thus the source must explain itself. A
reader must understand a module without its code.

The generator shows only `pub` declarations. It reads `//!` and `///` comments. It does not read `//` comments or `_test.zig` files.

## Modules and files

1. Start each file with a `//!` comment.
2. In the first line, tell what the file is for. Use one sentence.
3. Give each module these files, in a `docs` directory beside its root file
   (`src/math/docs/math.md`). `toolsx docs` can show each file as a tab. Leave out a file that has no content.

   | File           | Contents                                              |
   | -------------- | ----------------------------------------------------- |
   | `<module>.md`  | The overview. Each module has one.                    |
   | `examples.md`  | Examples of whole tasks. Each module has one.         |
   | `visual.md`    | Diagrams, as `mermaid` code blocks.                   |
   | `benchmark.md` | Measured speed, for a module where speed is important |
   | `config.zon`   | Each `config.zon` key of the module, with its default |

4. In `<module>.md`, put the `# stdx.<module>` title, then one or two sentences
   about what the module is for. Then give these parts, in this order, with these
   `##` headings. Leave out a part that has no content.
    - "When to use it": the problems that the module solves, and when `std` is
      enough
    - "What is in it": each main declaration, and when to use it
    - "Defaults": each default value (refer to rule 8)
    - "Configuration": each `config.zon` key and build option, with its type,
      default and effect
    - "Behaviour": allocation and ownership, threads, platforms, panics and cost
    - "Design": why the module is as it is
    - "Limits": what the module does not do
5. In "What is in it", a `###` heading and its list make one card on the page.
   Each name has its line as a tooltip. Use only headings, paragraphs, lists,
   links, tables, inline code and code blocks. `src/math/docs/math.md` is the model.
6. In `examples.md`, put one `##` heading for each task, then a sentence, then a
   `zig` block. Each block is a complete program with a `pub fn main`, written
   as a user writes it. `zig build test` compiles it. To run one, use
   `zig build doc-example -Dexample=uuid.examples.md.1`. A large module has
   more than one.
7. In `visual.md`, put one `##` heading for each diagram, then a sentence, then a
   `mermaid` block. Add a diagram only if it helps a reader understand. If two
   sentences do the same, write the sentences. Render each diagram and look at
   it before you commit.
8. Declare each default value that the module uses in the "Defaults" part of the
   overview. A default value is a value that the module uses when the caller
   gives none. Examples are an option, a limit, a timeout and a setting of
   `config.zon`. Give its name, its value, its unit and how to change it.
9. In the `//!` comment of the root file, give the first line of the overview and
   the name of the `.md` file.
10. In `benchmark.md`, give only numbers that you measured. Give the computer, the
    version of Zig, the build mode, the date and the command.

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
3. Do not put an example test in a source file. `zig build test` compiles each
   `zig` block of a comment, as the body of a function. It does not run the block.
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

## Names in an example

A block can use a name that it does not declare. `tools/doc_examples.zig` takes
the declaration of the name from the first of these:

1. A `// docs:context` line of the same file, such as
   `// docs:context var item_count: usize = undefined;`. Write one declaration
   on each line.
2. A public declaration of the same file.
3. A value of a public type of the file. For `ScopeArena`, the name is
   `scope_arena`.
4. `gpa`, `allocator`, `arena`, `io`, `writer`, `reader` and `terminal`.

A compile error gives the `.doc.zig` file of the source. The function `line_40`
holds the block that starts on line 40. Use `text` as the language of a block
that is not Zig.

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
