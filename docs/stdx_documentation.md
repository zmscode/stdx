# Requirements of the `stdx` documentation

This file lists what the documentation of `stdx` must do. It does not tell how to
write a comment, and it does not describe what is built now.

"Must" is a requirement. "May" is optional.

## Principles

1. The `stdx` repository must describe the library by itself. A tool such as
   `toolsx docs` only shows what is in the repository.
2. All documentation must start and stay close to the source code: in the source
   file, or in the directory of the module.
3. Write each fact in one place.
4. Generate each list from the source. Do not keep a list of names by hand.

## Library

1. The library must say what it is and what it is for.
2. It must list each module, with one line for each.
3. It must tell which version of Zig it needs and which platforms it supports.

## Source files

1. Each file must document itself: its purpose, and each constant, variable,
   function, type, field, error set and error.
2. Each function must document its parameters, its return value and its errors.
3. Each function must have a usage example, beside the function. The build should
   compile the example.
4. Each public function must name its error set, so that a reader and a tool can
   list the errors.

## Module overview

Each module must have an overview, `<module>.md`, in its directory. A nested
namespace that is large, such as `Io.Terminal`, must have its own overview. All
modules use the same headings in the same order. Leave out a heading that has no
content.

1. Purpose.
2. When to use it, and when `std` is enough.
3. Capabilities.
4. Examples: at least one example that joins the main parts of the module. A large
   module may have more than one.
5. Defaults: each value that the module uses when the caller gives none.
6. Configuration: each `config.zon` key and each build option, with its section,
   type, default and effect.
7. Behaviour: allocation and ownership, thread safety, platform support, panics
   and preconditions, and cost, where they apply.
8. Design.
9. Limitations.

## Benchmarks

A module where speed is important, such as `json`, must have a `benchmarks.md` in
its directory. It must give the numbers, the machine, the version of Zig, the
build mode, the date and the command that repeats the run.

## Lists

1. A reader must be able to see all functions, types, error sets and constants of
   a module.
2. The function list must show the signature, the return type and the errors.
3. A reader must be able to order the list from A to Z, or by group of related
   functions.

## Source access

1. Each function, type, error set and constant must have a small source code
   button close to its name. It shows the source of that declaration.
2. Line numbers are not required.

## Private declarations

A reader must be able to tell these apart:

| Level        | Meaning                                  | How to show it                   |
| ------------ | ---------------------------------------- | -------------------------------- |
| Public       | A user of `stdx` can reach it            | Normal                           |
| Internal     | `pub`, but only the module uses it       | Marked, in a part of its own     |
| File-private | No `pub`                                 | Hidden until the reader asks     |

## Diagrams

A module may have Mermaid diagrams in `.mmd` files in its directory. Write a
diagram by hand only for what the code cannot show, such as a flow or a
lifecycle. Generate a diagram of types or imports, and do not keep it in the
repository.

## Checks

The check of the project must fail when:

1. A declaration that needs a comment has none.
2. A public function has no example.
3. An example does not compile.
4. A module has no overview.
5. A name in an overview does not exist.
