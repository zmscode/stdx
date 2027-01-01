# Feasibility of the ideas

_Written 2027-01-01, with Zig 0.17.1. The list is [ideas.md](ideas.md). The short
verdicts of the earlier review are in [ideas-review.md](ideas-review.md)._

This document gives the feasibility, the good points and the bad points of each
open idea. It covers `stdx.math` in the most detail. It is for discussion, and no
code changed.

**Size:** S is one file and its tests. M is some files or a new type family. L is
a new module. XL is a project of its own.

**Feasibility:** how sure we are that Zig permits a good design. _Done_ means that
the code exists now.

## Summary

### What to do

| Priority | Item                                           | Size   | Why                                         |
| -------- | ---------------------------------------------- | ------ | ------------------------------------------- |
| 1        | An exact cast for all number types             | S      | `std` has no such function                  |
| 2        | Checked number types: `Percent`, `Probability` | S      | Stronger types, and `flags` can read them   |
| 3        | A distinct ID type                             | S      | Small, and easy to get wrong by hand        |
| 4        | A `Money` type in minor units                  | M      | Only if a project needs money               |
| 5        | `Angle`, then distance units                   | S to M | Add when `Geometry` or a project needs them |

### What not to do

| Item                                             | Why                                                 |
| ------------------------------------------------ | --------------------------------------------------- |
| One cast with an options struct                  | It hides what the call can lose                     |
| Maths rules in `config.zon`                      | A file would change what the code means at run time |
| A set of number properties for all types         | Each type must check different rules                |
| Expression engine, custom JSON parser, `stdx.db` | Large, with no known use                            |

### Items that are done or almost done

Tick or reword these in `ideas.md`.

| Item                                   | What exists                                                        |
| -------------------------------------- | ------------------------------------------------------------------ |
| `stdx.log`: path from `config.zon`     | `stdx.log.Settings.path`. It needs `-Dlog_export`                  |
| `stdx.log`: timestamps and civil dates | Lines have a time, the file has a date, and `stdx.time` has `Date` |
| `stdx.flags`: find the closest command | The parser suggests it. It does not run it                         |
| `stdx.fmt`: base of a number           | `std.fmt.parseInt` with base 0, or with the base that you give     |
| `stdx.config`: edit settings from code | `stdx.zon.Document` has `set`, `append` and `remove`               |
| `stdx.config`: fallback to defaults    | `File.load` does this. Optionals are not necessary                 |

## stdx.math

The module now has statistics, safe integer calculations, fixed point, matrices,
quaternions and geometry. The open ideas are mostly about **types** and
**conversions**.

### Number checks, as in the parsers of stdx.fmt

Functions that tell if a number has a property, or return an error if not.

- **Feasibility:** high. Size S.
- **Exists:** `std.math.isNan`, `isInf`, `isFinite`, `isPowerOfTwo` and
  `stdx.math.isPrime`.
- **Good:** one place to reject bad input from outside the program.
- **Bad:** most checks are one comparison. A function such as `isPositive` only
  renames `x > 0`, which the style guide does not permit. A check also gives a
  `bool`, and the type does not remember it.
- **Verdict:** do not add loose functions. Put each check in the `init` of a
  checked type (see "Concrete types"). The type then carries the proof.

### An easier cast

#### What is difficult now

- Each cast builtin needs a result type from the context, so it often needs `@as`.
- The builtin depends on both types: `@intCast`, `@floatFromInt`, `@floatCast`,
  `@trunc`, `@round`, `@bitCast`.
- A value that does not fit stops a safe build. In `ReleaseFast` it is undefined
  behaviour.

#### What std has

| Function             | Types               | A value that does not fit |
| -------------------- | ------------------- | ------------------------- |
| `std.math.cast`      | integers only       | `null`                    |
| `std.math.lossyCast` | integers and floats | saturates                 |

We ran `lossyCast` to see what it loses, with no sign of it:

| Call                     | Result     |
| ------------------------ | ---------- |
| `-1` to `u8`             | `0`        |
| NaN to `i32`             | `0`        |
| `2.9` to `i32`           | `2`        |
| `16777217` to `f32`      | `16777216` |
| `1e300` (`f64`) to `f32` | `inf`      |

So there is one real gap: **a cast between any two number types that gives `null`
when the value would change.** A small prototype did this and passed its tests,
also at the limits of `i64` and `u64`.

#### Design A: one function with options

```zig
const small = stdx.math.cast(u8, value, .{ .overflow = .saturate, .precision = .exact });
```

- **Good:** one name to learn. The options are comptime, so the return type can
  change with them.
- **Bad:** many pairs of options have no meaning (for example "truncate" for a
  float to a float). Each pair needs a rule and a test. The reader must know the
  defaults to see what is lost. The return type is harder to read in the docs.
  `stdx.math.cast` would also differ from `std.math.cast`, against naming rule 5.

#### Design B: one function for each intent

| Name (a proposal)        | Result                                            |
| ------------------------ | ------------------------------------------------- |
| `exactCast(T, x)`        | `?T`: `null` when the value would change          |
| `roundCast(T, x, .down)` | `?T`: float to integer, with `stdx.math.Rounding` |
| `std.math.lossyCast`     | saturates (use `std`)                             |
| `@truncate`, `@bitCast`  | keeps the low bits, or the same bits (use Zig)    |

- **Good:** the name tells what can be lost. Only two functions are new. It agrees
  with the rule to use an enum and clear names.
- **Bad:** it is not the "one cast function" of the idea.

#### The sub-options

| Option                 | Feasibility and comment                                              |
| ---------------------- | -------------------------------------------------------------------- |
| Ignore overflow        | Possible. Saturate and wrap are different, so one flag is not enough |
| Allow truncation       | Possible. `@truncate` does it for integers                           |
| Less precision         | Possible. It applies only to a result that is a float                |
| Comptime numbers       | Easy. A value that does not fit can stop the build                   |
| `isize` and `usize`    | Easy. They are integers, with a size that the target gives           |
| Ignore up or down cast | This is what each design above does                                  |

**Verdict:** Design B. Size S.

### Conversion between signedness

For example, `u64` to `i64`. It has three meanings, and each exists:

| Meaning                                        | Now                          |
| ---------------------------------------------- | ---------------------------- |
| The same number, or no result                  | `std.math.cast(i64, x)`      |
| The nearest number that fits                   | `std.math.lossyCast(i64, x)` |
| The same bits (the largest `u64` becomes `-1`) | `@bitCast(x)`                |

- **Good:** a named function could make the third meaning clear at the call.
- **Bad:** it only renames `std` and a builtin.
- **Verdict:** add no function. Put this table in `math.md`.

**Maths rules in `config.zon`.** A user could select "saturate" or "fail" for all
casts. This is technically possible, with a check at run time. It is a bad idea:
a person who edits a file can then change what the code does, and tests run with
one rule only. If a project needs one rule, a comptime option in the code is
better.

### Concrete types

Zig has no newtype keyword. There are two patterns:

- An integer: `enum(u32) { _ }`. No implicit conversion, and no arithmetic.
- A float: a `struct` with one field and an `init` that checks.

Both cost nothing at run time. The price is at the call: `a + b` becomes
`a.add(b)`, because Zig has no operator overloading. So a type is worth it when a
mix-up is likely and arithmetic is rare.

Two limits that we must design for:

- `stdx.flags` can read a type that has a `parse` function.
- `std.zon` has no such hook. In `config.zon`, a struct type shows as
  `.{ .value = 0.5 }`, not as `0.5`. `std.json` does have a hook.

| Type          | Feasibility | Size | Good                                           | Bad                                     | Verdict                           |
| ------------- | ----------- | ---- | ---------------------------------------------- | --------------------------------------- | --------------------------------- |
| `Percent`     | High        | S    | Stops the mix of 0.5 and 50 %                  | Must decide if 150 % and -5 % are valid | Yes                               |
| `Probability` | High        | S    | Always 0 to 1, and no NaN                      | Sums and products need rules            | Yes, with `Percent`               |
| Angles        | High        | S    | Stops degrees in a function that wants radians | `std.math` converts already             | When `Geometry` gets rotation     |
| Distance      | Medium      | M    | Stops metres plus feet                         | A full unit system grows fast           | Lengths only, on need             |
| Time          | Done        |      | `std.Io.Duration` and `stdx.time`              |                                         | Add nothing                       |
| IDs           | High        | S    | Stops a user ID as an order ID                 | See the note below                      | Yes                               |
| `...`         |             |      |                                                |                                         | Add one when two projects need it |

**A note on the ID type.** The obvious generic does not work:

```zig
fn Id(comptime Tag: type) type {
    _ = Tag; // Wrong: Id(User) and Id(Order) are the same type.
    return enum(u32) { _ };
}
```

The new type must use `Tag`, for example with `pub const tag = Tag;`. We tested
both forms. This trap is a good reason to have the type in `stdx`.

**One unit system** (a `Quantity` with a comptime dimension) is possible with Zig
comptime. It would make metres ÷ seconds a speed. It is L, the compile errors are
hard to read, and each operation is a method call. Do not start with it.

### A BigNumber type

The idea compares it with `BigInt` of JavaScript. The name can mean three things:

| Meaning                | What exists                                         | Size            |
| ---------------------- | --------------------------------------------------- | --------------- |
| A fixed, large integer | Zig has `u256`, `u1024` and more. `{d}` prints them | Done            |
| Any size of integer    | `std.math.big.int.Managed`                          | S for a wrapper |
| Any size of decimal    | Nothing                                             | L               |

- **Good (a wrapper):** `std.math.big.int` needs an allocator and method calls
  with result arguments. A wrapper could give shorter calls.
- **Bad (a wrapper):** it hides allocations, and each operation can fail. A short
  form such as `a.add(b).mul(c)` either leaks or needs an arena.
- **Good (decimal):** exact money and exact input from text.
- **Bad (decimal):** rounding, division and printing are difficult to get right.
- **Verdict:** wait for a use. Tell us which of the three you want.

### More complex number capabilities

- **Feasibility:** high. Size S to M for each function family.
- **Exists:** `std.math.Complex` has arithmetic, and `std.math.complex` has
  roots, powers, logarithms and trigonometry. `stdx.math.fft` uses it.
- **Good:** few. **Bad:** it copies `std`.
- **Verdict:** drop, until you can name a function that is absent.

### Currency

- **Feasibility:** high for the type, low for "all of currency". Size M.
- **A good first form:** an `i64` count of minor units (cents), with the currency
  as a type parameter or a field. Add, subtract, multiply by a ratio with a
  `Rounding`, split with no lost cent, and print.
- **Good:** a float cannot hold money (`0.1 + 0.2` prints
  `0.30000000000000004`). `mulDiv` already does the difficult middle step.
- **Bad:** the number of decimals differs (JPY 0, KWD 3). Tax rounding rules differ
  by country. Print formats differ by locale. Exchange rates need live data, and
  must stay out.
- **A related problem:** the doc example of `stdx.math.Fixed` is
  `const Money = Fixed(i64, 16)`. `Fixed` is binary, so it cannot hold `0.10`
  exactly. Change the example, with or without a `Money` type.
- **Verdict:** only if a project handles money. If yes, a submodule
  `stdx.math.currency` is a good place.

### A set of number properties (EnumSet)

Properties such as "negative permitted", "zero permitted" or "normalised".

- **Feasibility:** high. Size M.
- **Two forms:** `std.EnumSet` is a value at run time. A comptime options struct,
  as `GeometryOptions`, is part of the type.

```zig
const Weight = stdx.math.Number(f64, .{ .negative = false, .infinite = false });
```

- **Good:** one generic type gives `Percent`, `Probability` and more. An options
  struct also holds a choice that is not yes or no, such as a rounding mode.
- **Bad:** an `EnumSet` cannot hold that choice. Arithmetic on two setups needs
  rules for the result (what is a positive number minus a positive number?). Many
  options make many types that do not mix, and errors are hard to read.
- **Verdict:** write `Percent` and `Probability` first. If they share most code,
  a private generic behind them is good. A public one can come later.

### An expression calculator

- **Feasibility:** high. M for arithmetic with brackets, L with variables and
  functions.
- **Good:** useful for a config value or a CLI tool, and a good fuzz target.
- **Bad:** no project needs it now. It needs decisions on types, precedence,
  errors and limits. It does not depend on the rest of `stdx.math`.
- **Verdict:** drop from the list, or keep as a separate project.

### 3D capabilities

- **Feasibility:** high. Size M.
- **Exists:** `Matrix`, `Quaternion`, `dot`, `cross`, `normalise` and Morton codes
  for 3D.
- **Absent:** translate, scale, look-at and projection matrices, a 3D box and a ray.
- **Good:** the base is there, and the formulae are well known.
- **Bad:** each graphics system has its own axis and depth rules, so options grow.
  Without a renderer, no real use tests the design.
- **Verdict:** later, when a project draws in 3D.

## Project level

| Idea                        | Feasibility      | Good                                                                | Bad                                                              | Verdict                        |
| --------------------------- | ---------------- | ------------------------------------------------------------------- | ---------------------------------------------------------------- | ------------------------------ |
| Improve the style guide     | High, S          | Cheap, and helps each later task                                    | A large rewrite goes out of date                                 | Small changes, as gaps show    |
| Stronger types              | High             | Errors at build time                                                | More method calls, not one task                                  | A rule in the style guide      |
| `.env` files                | High, S          | `std.process.Environ.Map` holds the values, so only a parser is new | `.env` has no standard, so quotes and `$VAR` need rules          | Yes. No expansion at first     |
| List all errors of a module | Medium, M        | Docs can show them                                                  | Reflection sees public names only, not inferred sets of generics | `toolsx docs` can do it better |
| Memory policy               | Low to medium, M | Finds pointer-to-pointer fields and function pointers               | Comptime sees types, not function bodies                         | Rules in `toolsx lint`         |
| More read-only parameters   | Medium, M        | Clear intent                                                        | A lint must know if a function writes through a pointer          | Review by hand                 |

## Docs

This work is in `toolsx`. It has a search field and a theme picker now.

| Idea                         | Feasibility | Good                  | Bad                                                                | Verdict                           |
| ---------------------------- | ----------- | --------------------- | ------------------------------------------------------------------ | --------------------------------- |
| Themes, sidebar, navigation  | High, M     | Easier to read        | Visual work with no end                                            | Yes, with a fixed list of changes |
| React, Tailwind, routers     | High, L     | Many ready components | Adds a Node build to a Zig tool                                    | Drop                              |
| Docs from the Zig files only | Done        | One source            |                                                                    | Keep it as a rule                 |
| Tags                         | Medium, M   | Links related items   | Zig has no tags, so comments need a format that a person must keep | After the palette                 |
| Command palette              | High, M     | Fast navigation       | Overlaps the search field                                          | Extend the search with a key      |

## stdx.config

| Idea                               | Feasibility            | Good                        | Bad                                                                              | Verdict               |
| ---------------------------------- | ---------------------- | --------------------------- | -------------------------------------------------------------------------------- | --------------------- |
| Add, remove and edit from code     | Done in `zon.Document` | Keeps comments              | No typed helper on `config.File`                                                 | A small helper, S     |
| Settings for each operating system | High, M                | One file for many computers | Two layers make "where is this value from?" harder                               | On need               |
| Settings from system settings      | Unclear                |                             | "System settings" has no definition                                              | Define it             |
| Required and custom fields         | Medium, M              | A clear contract            | A required field stops a program with no file. Unknown fields hide typing errors | Keep defaults for all |

## stdx.flags

| Idea                            | Feasibility       | Good                                | Bad                                                                                              | Verdict                      |
| ------------------------------- | ----------------- | ----------------------------------- | ------------------------------------------------------------------------------------------------ | ---------------------------- |
| A `Command` type                | High, M           | All facts of a flag in one place    | A second way to say what the struct says. `short` and `positional` exist                         | Not now                      |
| Run the closest command         | High, S           | Less typing                         | A wrong guess can destroy data. A prompt stops scripts, and the program cannot know what is safe | Drop. Keep the hint          |
| Limits on values                | Done with `parse` | Checked at the edge                 |                                                                                                  | The checked types above help |
| Stronger Command and Flag types | Medium            | One standard form                   | The same cost as the `Command` type                                                              | Wait                         |
| More config support             | Done in part      | `config.override` puts flags on top | "More" has no definition                                                                         | Define it                    |
| Flag chaining                   | High, S           | `-vx` is usual on Unix              | `-p8080` becomes ambiguous                                                                       | Bool flags only, if wanted   |
| Quotes after the separator      | Low value         |                                     | The shell removes quotes before the program starts                                               | Drop                         |

The "Not included" section of `flags.md` says that there are no suggestions for a
wrong name. The parser has them. Check that section.

## stdx.Io

| Idea                        | Feasibility      | Good                                     | Bad                                                                              | Verdict                     |
| --------------------------- | ---------------- | ---------------------------------------- | -------------------------------------------------------------------------------- | --------------------------- |
| Less reader and writer code | Medium, S each   | Shorter programs                         | An interface points at its buffer, so a helper that returns both by value breaks | Collect real examples first |
| Bounded reader              | Done             | `std.Io.Reader.limited`                  |                                                                                  | Drop                        |
| Easier async, futures       | Done in `std.Io` | `async`, `concurrent`, `Future`, `Group` | A layer on a young API breaks often                                              | Drop                        |

## stdx.Io.Terminal

| Idea                                 | Feasibility  | Good                                   | Bad                                                           | Verdict                                       |
| ------------------------------------ | ------------ | -------------------------------------- | ------------------------------------------------------------- | --------------------------------------------- |
| Screen buffer for TUIs               | High, L      | No flicker, panels and popups          | Unicode width needs tables                                    | Yes. Done |
| Resizing of text                     | Depends      | `ResizeWatcher` and `windowSize` exist | It can mean wrapping (S to M) or larger text (few terminals)  | Define it                                     |
| Read the clipboard                   | Medium, M    | Completes the pair                     | Many terminals refuse or ask. Needs raw mode and a time limit | Best effort, or use a system command          |
| Kitty graphics                       | High, M to L | Real images                            | Few terminals, and no fallback                                | Later                                         |
| Compare with libvaxis and libghostty | High, S      | Learn before the design is fixed       | Time only                                                     | With the screen buffer                        |
| Permission from `config.zon`         | Low          |                                        | A library cannot stop a program from writing to the terminal  | Drop                                          |

## stdx.mem, stdx.heap

| Idea                                   | Feasibility  | Good                                    | Bad                                                                                  | Verdict                            |
| -------------------------------------- | ------------ | --------------------------------------- | ------------------------------------------------------------------------------------ | ---------------------------------- |
| `Owned`, `Borrowed`, `BorrowedMutable` | Low, M       | Shows intent in a signature             | Zig has no move semantics, so a copy also "owns". Only names, or a check at run time | Drop. `SlotMap` gives safe handles |
| Arena that enforces lifetimes          | Done in part | `ScopeArenaAllocator` has checked `Ref` | A plain slice has no check                                                           | The `toolsx memory` link is open   |
| `Pool(T)`                              | Done in part |                                         | `std.heap.MemoryPool` and `SlotMap` cover it                                         | Drop                               |

## stdx.fmt

| Idea                              | Feasibility   | Good                                            | Bad                                                | Verdict |
| --------------------------------- | ------------- | ----------------------------------------------- | -------------------------------------------------- | ------- |
| IP addresses, ports, HTTP methods | Done in `std` | `std.Io.net.IpAddress.parse`, `std.http.Method` | A copy of `std`                                    | Drop    |
| Numbers in other bases            | Done in `std` | `std.fmt.parseInt`                              | Base 0 reads only the prefixes `0b`, `0o` and `0x` | Drop    |

## stdx.http

| Idea                    | Feasibility   | Good                                                                                                      | Bad                                               | Verdict                             |
| ----------------------- | ------------- | --------------------------------------------------------------------------------------------------------- | ------------------------------------------------- | ----------------------------------- |
| Port, URL, status types | Done in `std` | `std.Uri`, `std.http.Status`                                                                              |                                                   | Drop                                |
| Cookies and caches      | Medium, L     | Needed for a real client                                                                                  | Both have long specifications with security rules | Wait for a client                   |
| Endpoint type           | High, S       | One value for host, port and path                                                                         | Little more than `std.Uri`                        | Wait                                |
| Set of client options   | Medium, M     | `std.http.Client` has keep-alive and redirects. Retries and a time limit for a whole request would be new | Retries are safe only for some requests           | A good first `http` task, if needed |

## stdx.shell

| Idea              | Feasibility | Good                | Bad                        | Verdict   |
| ----------------- | ----------- | ------------------- | -------------------------- | --------- |
| More fish support | Unclear     | `quote` covers fish | No need is named           | Define it |
| Shell styles      | Unclear     |                     | "Styles" has no definition | Define it |

## stdx.json

| Idea            | Feasibility | Good                                 | Bad                                                  | Verdict                  |
| --------------- | ----------- | ------------------------------------ | ---------------------------------------------------- | ------------------------ |
| JSONC           | High, S     | Remove comments, then use `std.json` | A copy of the input                                  | Yes, if needed           |
| JSON5           | High, M     | Friendlier files                     | A larger grammar to test. `stdx` uses ZON for config | Wait                     |
| A faster parser | Medium, XL  | Speed                                | Much work, and many unsafe edge cases                | Measure `std.json` first |

## Custom modules

| Idea                         | Feasibility | Good                                                     | Bad                                                                                               | Verdict                   |
| ---------------------------- | ----------- | -------------------------------------------------------- | ------------------------------------------------------------------------------------------------- | ------------------------- |
| `stdx.colour`                | High, M     | `std` has nothing. Gradients and the terminal can use it | Colour spaces need care with rounding and out-of-range values                                     | The best of the three     |
| A general conversions module | High        |                                                          | No clear limit. Units belong with their types                                                     | Drop                      |
| `stdx.db`                    | Low, XL     |                                                          | SQLite needs a C library, against the rule to depend only on `std`. Each server protocol is large | Separate project          |
| CSV and TSV                  | High, M     | The most useful data format                              | Dialects differ                                                                                   | First of the data formats |
| TOML                         | High, L     | Common in other tools                                    | A large specification                                                                             | On need                   |
| XML                          | Medium, XL  |                                                          | Large, with security traps                                                                        | Do not                    |

## Questions for the discussion

1. Casts: do you accept two clear functions, and not one with options?
2. Which types do you need first? Which project uses them?
3. Is there real work with money?
4. BigNumber: a large integer, any integer, or an exact decimal?
5. What do "system settings", "text resizing" and "shell styles" mean to you?
6. Is the screen buffer still before all of `stdx.math`? The earlier review put
   `stdx.Io` and `stdx.Io.Terminal` first.
