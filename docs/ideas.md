# `stdx` ideas

## notes

- we want to use the strongest types we can to reduce unintended behaviour / inputs
- a `(?)` indicates an idea that might need more fleshing out or possibly abandoning
- a (*) indicates that this can probably be deprioritised and saved for later

### project level

- [ ] formalise and polish the `style.md` guide, look for shortcomings and room for improvement
- [ ] enforce stronger types (in particular tagged unions?) to avoid unintentional behaviour
- [ ] (?) a way of enumerating over all possible error types for a module
- [ ] enforce better memory management techniques
    - [ ] more use of read-only functions
    - [ ] avoid pointers to pointers and function pointers where possible
    - [ ] enforce a memory policy via compile time reflection

### docs

- [ ] refresh the design of the `toolsx docs`
    - [ ] (?) possibly add in react, tailwind and routers for more functionality and components
    - [ ] a proper navigation system between different modules
- [ ] keep documentation as derived from the zig files themselves
- [ ] add a #tag system or some way of linking similar/related concepts or functionality?
- [ ] add a command palette component lookup, that maybe uses the #tag system or something else

### `stdx.config`

- [ ] add functionality to adjust `config.zon` based on:
    - [ ] the user's operating system
    - [ ] system settings
    - [ ] ...
- [ ] (?) add some more standardisation to `config.zon` and hence some functions for facilitating that
    - [ ] have required fields with some room for custom fields

### `stdx.debug`

- [ ] a build option for the checks

    `debug.assert` stays on in every build mode, unlike `std.debug.assert`. Once
    `stdx` has its configuration support, let the program choose:

    ```bash
    zig build -Dassert_checks=safe
    ```

    | Value              | `assert` and `internalAssert` are checked in            |
    | ------------------ | ------------------------------------------------------- |
    | `always` (default) | every build mode, as they are now                       |
    | `safe`             | Debug and ReleaseSafe only (`std.debug.runtime_safety`) |

    - A build option, not a runtime setting: the check can then compile to nothing.
    - A check that is off is skipped. It does not become `unreachable`, so a false
      condition is not illegal behaviour, unlike `std.debug.assert`.
    - The condition is still evaluated when it has side effects.
    - `guard` checks the caller's input, so it stays on with either value.
    - `assertComptime`, `panic` and `fatal` are not affected.
    - A project that depends on `stdx` passes the option on, as with `log_export`.

### `stdx.math`

- [ ] (*) add in 3d capabilities

### `stdx.Io`

- [ ] some Io functions to reduce boilerplate when using readers/writers
- [ ] (?) a bounded reader, similar to `stdx.Io.BoundedWriter`
- [ ] add some functionality for making async io easier
    - [ ] (?) may need to implement some Promise/Future types

### `stdx.Io.Terminal`

- [ ] add `terminal.zig` that expands on terminal functionality and allows for the easier creation of TUI's in zig
- [ ] easier terminal text:
    - [ ] resizing
- [ ] clipboard interaction (writing is done, reading is not)
- [ ] (?)(*) kitty graphics protocol compatibility
- [ ] (?) look at the zig library [libvaxis](https://github.com/rockorager/libvaxis) for comparison
    - [ ] (?) possibly also [libghostty](https://github.com/ghostty-org/ghostty) given it is a terminal-related project written in zig
- [ ] (?) possibly lock/grant permission from `config.zon`?

### `stdx.mem`

- [ ] (?) potentially add an `Owned(T)`/`Borrowed(T)` type system
    - [ ] design an API around the use of this system
    - [ ] maybe a `BorrowedMutable(T)` type also

### `stdx.fmt`

- [ ] add formatting support for network related inputs (ip addresses, ports, http methods)
- [ ] (?) add conversions between numbers with different bases (detect base from how it's written?)
- [ ] (?) add conversions from text to a specifc based number (as a number)

### custom `stdx` modules

- [ ] (?)(*) `stdx.data`
    - [ ] toml support
    - [ ] xml support

## completed

- [x] something similar to `BoundedWriter` from [baskingspot/stdx](https://github.com/baskingspot/stdx/blob/main/src/BoundedWriter.zig)
    - from: `stdx.Io`
    - done: 2027-01-01 09:15 +1100, commit `baafe684`
- [x] colouring
    - from: `stdx.Io.Terminal`, "easier terminal text"
    - done: 2027-01-01 09:15 +1100, commit `baafe684`
- [x] bold / italics
    - from: `stdx.Io.Terminal`, "easier terminal text"
    - done: 2027-01-01 09:15 +1100, commit `baafe684`
- [x] hyperlink functionality
    - from: `stdx.Io.Terminal`
    - done: 2027-01-01 09:15 +1100, commit `baafe684`
- [x] (?) handle mouse interactivity
    - from: `stdx.Io.Terminal`
    - done: 2027-01-01 10:03 +1100, commit `85e458f2`
- [x] add capability similar to this: [fastmem](https://github.com/baskingspot/fastmem)
    - from: `stdx.mem`
    - our own `copy`, `move` and `set`. `AGENTS.md` does not require them
    - done: 2027-01-01 10:28 +1100, commit `b73f738f`
- [x] (?) investigate a handle system over the use of raw pointers
    - from: `stdx.mem`
    - the result is `stdx.mem.SlotMap`
    - done: 2027-01-01 10:28 +1100, commit `b73f738f`
- [x] add additonal Allocators that can suit a multitude of more circumstances
    - from: `stdx.heap`
    - `StartupAllocator`, `CountingAllocator`, `SizeClassPool` and `BumpArenaAllocator`
    - done: 2027-01-01 10:47 +1100, commits `e1832588` and `141da346`
- [x] a simple / easier interface for a basic string KV list
    - from: `stdx.heap`
    - the result is `stdx.heap.Dict`
    - done: 2027-01-01 10:44 +1100, commits `b9f22ec1` and `599fb3dc`
- [x] escapes
    - from: `stdx.shell`
    - the result is `stdx.shell.split`, which reads quotes and escapes
    - done: 2027-01-01 11:07 +1100, commit `44bee137`
- [x] quoting compatibility
    - from: `stdx.shell`
    - a test gives the output of `quote` to the real shells
    - done: 2027-01-01 11:07 +1100, commit `44bee137`
- [x] Percent
    - from: `stdx.math`, "(?) possibly add concrete types for the following"
    - the result is `stdx.math.Percent`
    - done: 2027-01-01 11:24 +1100, commit `0ef0cda9`
- [x] Probability
    - from: `stdx.math`, "(?) possibly add concrete types for the following"
    - the result is `stdx.math.Probability`
    - done: 2027-01-01 11:24 +1100, commit `0ef0cda9`
- [x] Radians/Degrees
    - from: `stdx.math`, "(?) possibly add concrete types for the following"
    - the result is `stdx.math.Angle`
    - done: 2027-01-01 11:24 +1100, commit `0ef0cda9`
- [x] distance units
    - from: `stdx.math`, "(?) possibly add concrete types for the following"
    - the result is `stdx.math.Distance`
    - done: 2027-01-01 11:24 +1100, commit `0ef0cda9`
- [x] Ids
    - from: `stdx.math`, "(?) possibly add concrete types for the following"
    - the result is `stdx.math.Id`
    - done: 2027-01-01 11:24 +1100, commit `0ef0cda9`
- [x] add an easier interface for casting numbers from different types
    - from: `stdx.math`
    - the result is `stdx.math.exactCast`, which also takes comptime numbers, `isize` and `usize`
    - done: 2027-01-01 11:24 +1100, commit `0ef0cda9`
- [x] add an easy conversion between signedness (e.g. u64 -> i64)
    - from: `stdx.math`
    - `stdx.math.exactCast`, and a table in `math.md` for the other two meanings
    - done: 2027-01-01 11:24 +1100, commit `0ef0cda9`
- [x] phosphor icons
    - from: `docs`, "refresh the design of the `toolsx docs`"
    - in `toolsx`
    - done: 2027-01-01 09:04 +1100, `toolsx` commit `e7fcb63d`
- [x] more themes
    - from: `docs`, "refresh the design of the `toolsx docs`"
    - in `toolsx`
    - done: 2027-01-01 09:04 +1100, `toolsx` commit `e7fcb63d`
- [x] a refreshed sidebar
    - from: `docs`, "refresh the design of the `toolsx docs`"
    - in `toolsx`, with the new page layout
    - done: 2027-01-01 09:04 +1100, `toolsx` commit `e7fcb63d`
- [x] add the ability to add, remove, edit config settings programatically in the codebase
    - from: `stdx.config`
    - `stdx.zon.Document` has `set`, `append` and `remove`
    - done: 2026-12-31 02:24 +1100, commit `440eb201`
- [x] fallback to default values when fields are left out
    - from: `stdx.config`, "add some more standardisation to `config.zon`"
    - `stdx.config.File` does this, with no optionals
    - done: 2027-01-01 05:44 +1100, commit `48d1b7ac`
- [x] add timestamp / civil date compatibility
    - from: `stdx.log`
    - each line has a time, and the export file has the date
    - done: 2027-01-01 04:07 +1100, commit `d6373e82`
- [x] control through `config.zon` over log output path
    - from: `stdx.log`
    - the result is `stdx.log.Settings.path`
    - done: 2027-01-01 09:52 +1100, commit `26e05c4b`
- [x] (?) add number property validation functions similar to the parsing functions in `stdx.fmt`
    - from: `stdx.math`
    - the result is the checked types `Bounded`, `Percent` and `Probability`, and no loose functions
    - done: 2027-01-01 11:37 +1100, commit `661f127f`
- [x] add support for a custom `BigNumber` type, sort of similar to `BigInt` from like js/ts
    - from: `stdx.math`
    - the result is `stdx.math.BigInt`, over `std.math.big.int`
    - done: 2027-01-01 11:37 +1100, commit `661f127f`
- [x] (?)(*) add an improved arena allocator that helps enforce lifetimes
    - from: `stdx.heap`
    - the result is `stdx.heap.ScopeArenaAllocator`, which checks when the program runs
    - done: 2027-01-01 10:47 +1100, commit `141da346`
- [x] (?) further support for fish interactivity / functionality
    - from: `stdx.shell`
    - fish completions from a `stdx.flags` type, `writeUnset`, `writeList` and the escapes of `split`
    - done: 2027-01-01 11:27 +1100, commit `ed132309`
- [x] [baskingspot/stdx/shell](https://github.com/baskingspot/stdx/blob/main/src/shell.zig)
    - from: `stdx.shell`
    - `quote`, `word` and `expand`. No SIMD, `$$` or `$-`
    - done: 2027-01-01 11:27 +1100, commit `ed132309`
- [x] if a command is misspelt, find the closest and go ahead
    - from: `stdx.flags`, "expand on functionality and ease of use"
    - `stdx.flags.Settings.closest`, from `config.zon`, and `confirm` for the commands that change things
    - done: 2027-01-01 11:48 +1100, commit `eea29637`
- [x] (?) add constraints on outcome types of cli args
    - from: `stdx.flags`, "expand on functionality and ease of use"
    - `stdx.math.Bounded`, `Percent` and each type with `parse`
    - done: 2027-01-01 11:37 +1100, commit `661f127f`
- [x] (?) more config support
    - from: `stdx.flags`
    - `config.override`, and the `config.zon` section `stdx.flags.Settings`
    - done: 2027-01-01 11:48 +1100, commit `eea29637`
- [x] (?) flag chaining
    - from: `stdx.flags`
    - `-vx`, for flags without a value, with `group_short` in `config.zon`
    - done: 2027-01-01 11:48 +1100, commit `eea29637`
- [x] stronger types (standardised form for Commands / Flags possibly)
    - from: `stdx.flags`
    - `stdx.flags.Flag` and `CommandInfo`, in `flags` and `commands`
    - done: 2027-01-01 11:55 +1100, commit `66af0047`
- [x] (?)(*) `stdx.colour`: rgb, rgba, oklab and conversions
    - from: custom `stdx` modules
    - `Rgb`, `Rgba`, `BasicColour` and `Oklab`. No HSV, because nothing needs it yet
    - done: 2027-01-01 12:25 +1100, commits `81b6df7d` and `b929aa56`
- [x] csv/tsv support
    - from: custom `stdx` modules, `stdx.data`
    - the result is `stdx.csv`
    - done: 2027-01-01 12:25 +1100, commit `fe0e69bd`
- [x] add functionality for environment variable / `.env` file support
    - from: project level
    - the result is `stdx.env`. `stdx.fmt.parseValue` reads its values, and those of `stdx.flags` and `stdx.csv`
    - done: 2027-01-01 12:31 +1100, commits `01931f3a` and `97c63426`
- [x] add a custom json parser that is more efficient and faster, with support for json5 and jsonc
    - from: `stdx.json`
    - the result is `stdx.json`. `parse` reads JSON, JSONC and JSON5, and uses `std.json` for what its own parser does not read
    - done: 2027-01-01 13:48 +1100, commits `f3c657a9`, `9fbfd020` and `ef2e8bef`
- [x] replace `assert` with an assert with a specific message
    - from: `stdx.debug`
    - the result is `stdx.debug.assert`, which takes a message and its values
    - done: 2026-12-31 02:24 +1100, commit `440eb201`
    - the sketch of the idea:

      ```zig
      // e.g.

      pub fn panic(comptime format: []const u8, args: anytype) noreturn {
          std.debug.panic(format, args);
      }

      pub inline fn assert(ok: bool, comptime message: []const u8, args: anytype) void {
          if (!ok) {
              @branchHint(.cold);
              panic(message, args);
          }
      }
      ```

## rejected

- a `types.zig` for each module containing the module specific types
    - from: module structure
- a `errors.zig` for each module containing the module specific errors
    - from: module structure
- a `constants.zig` for each module containing the module specific constants
    - from: module structure
- `Shared(T)` explicit ownership sharing
    - from: `stdx.heap`
- (?) make operations that share resources explicit, and have retain/release functions
    - from: project level, "enforce better memory management techniques"
- (?) an Options parameter for casts: ignore overflow, allow truncation, less precision, ignore up and down casts
    - from: `stdx.math`, "add an easier interface for casting numbers"
    - it hides what a cast can lose
- `config.zon` maths rules
    - from: `stdx.math`, "add an easy conversion between signedness"
    - a text file would change what the code means
- time units
    - from: `stdx.math`, "(?) possibly add concrete types for the following"
    - `std.Io.Duration` and `stdx.fmt.parseDuration` do this work
- temperature
    - from: `stdx.math`, "(?) possibly add concrete types for the following"
    - no use for it yet
- (*) further complex number capabilities
    - from: `stdx.math`
    - `std.math.Complex` and `std.math.complex` have the usual operations
- `toolsx memory`, and an arena that works with it
    - from: `stdx.heap`
    - `toolsx` rejected the tool
- (?) `Pool(T)` controlled object allocation and reuse
    - from: `stdx.heap`
    - `std.heap.MemoryPool` does this. `stdx.mem.SlotMap` and `stdx.heap.SizeClassPool` are also there
- `styles`
    - from: `stdx.shell`, "posix/bash/fish"
    - the rules for each shell are already inside `stdx.shell.quote`
- `classify`
    - from: `stdx.shell`, "posix/bash/fish"
    - it is the inside of `quote`, not a function that a program needs
- some additional support for interacting with "infinity"
    - from: `stdx.math`
    - `stdx.math.Limit` covers "no limit". The other forms have no use yet
- (?) `stdx.math.Currency` / `stdx.math.currency`
    - from: `stdx.math`
    - no project handles money yet
- an EnumSet that allows for the selective inclusion of certain mathematical properties
    - from: `stdx.math`, with its parts: negative numbers, zero, infinite, normalised, floats, rounding
    - `Bounded`, `Probability` and `Limit` cover the values. Rounding belongs to a calculation
- (?)(*) an expression calculator or calculation engine
    - from: `stdx.math`
    - no project needs one
- a `Command` type that declares its names and whether it is positional
    - from: `stdx.flags`, "expand on functionality and ease of use"
    - the struct already says this, with `short` and `positional`
- (?) allow for quotes in config for declaring variables
    - from: `stdx.flags`
    - the shell removes the quotes before the program starts
- `stdx.db`: sql, postgres, mysql etc support
    - from: custom `stdx` modules
    - SQLite needs a C library, and each server protocol is large. It would be a separate project
- a general conversions module in `stdx.colour`
    - from: custom `stdx` modules, `stdx.colour`
    - it has no clear limit. Units belong with their types
- types for ports, HTTP endpoints, URLs, cookies, caches and status codes
    - from: `stdx.http`, "(?) possibly add concrete types for the following"
    - `std.Uri` and `std.http.Status` do most of this work, and no project needs the rest
- an EnumSet that allows for the selective inclusion of certain http properties
    - from: `stdx.http`
    - retries and time limits need a number, and `std.http.Client` has the other options
