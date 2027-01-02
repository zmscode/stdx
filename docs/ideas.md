# `stdx` ideas

## notes

- we want to use the strongest types we can to reduce unintended behaviour / inputs
- a `(?)` indicates an idea that might need more fleshing out or possibly abandoning
- a (*) indicates that this can probably be deprioritised and saved for later

---

### `stdx.flags`

- [ ] review the [baskingspot/cli](https://github.com/baskingspot/cli) project for additional cli functionality
    - [ ] ease of use mainly
    - [ ] potentially for help and errors, input and output, tests and patterns
- [ ] (?)(*) add functionality for generating `man` pages for certain cli commands
- [ ] (?) accept a flag of the parent after the command
    - now: `tool serve --verbose` is an error, with a hint to write `--verbose` before `serve`
    - [ ] a: keep it. Each flag has one place, and the hint shows it
    - [ ] b: add `Flag{ .global = true }`, so that such a flag can be in each place. A command with a flag of the same name stops the build
    - [ ] c: accept each parent flag after the command. A new flag of a command can then hide a flag of the parent, with no warning
    - suggestion: b, when a program needs it
- [ ] (?) permit `positional` with a `command` field
    - now: the build stops, because a word can be an argument or the name of a command
    - [ ] a: keep it. Each command can declare its own `positional`
    - [ ] b: read necessary arguments before the command, as in `tool <project> deploy`. No lists and no optional arguments
    - [ ] c: read a word that names no command as an argument of the default command. A wrong command name then becomes an argument
    - suggestion: a. Do b only for a real use
- [ ] (?)(*) let a counted flag take a number
    - now: `--verbose=2` is an error. Write `-vv`
    - [ ] a: keep it
    - [ ] b: `--verbose=2` sets the count, and each later `-v` adds to it. This helps a script that has the level as a number
    - suggestion: b. It is small, and no command line that works now changes

### `stdx.atomic`

- [ ] (?) explore adding some easier atomics functionality
    - [ ] is [this](https://github.com/eakova/zigbeam/blob/main/src/prototypes/goldies/tinyufo/atomic_entry.zig) anything?
- [ ] (?) some atomics ideas ... very roughly:
    - [ ] `fetchUpdate()` – Generic atomic update using a CAS loop.
    - [ ] `fetchMax()` / `fetchMin()` – Atomic minimum and maximum.
    - [ ] `toggle()` – Convenient atomic boolean toggle.
    - [ ] `waitUntil()` – Wait until an atomic value meets a condition.
    - [ ] `AtomicBitSet` – Convenient atomic bit manipulation.
    - [ ] `CachePadded(T)` – Prevent false sharing through cache-line padding.
    - [ ] `getOrInit()` – Thread-safe lazy initialization helper.
    - [ ] `swapIf()` – Conditional atomic swap.

### `stdx.config`

- [ ] add functionality to adjust `config.zon` based on:
    - [ ] the user's operating system
    - [ ] system settings
    - [ ] ...
- [ ] (?) add some more standardisation to `config.zon` and hence some functions for facilitating that
    - [ ] have required fields with some room for custom fields

### `stdx.Io`

- [ ] (?) add the capacity for a cross-platform `uring` implementation
    - [ ] automatic detection of the platform and a compile time swap of functionality
    - [ ] one seamless, easy to use API for cross-platform `uring` work
    - [ ] as far as i can tell: Linux = `io_uring`, Mac = `kqueue`, Windows = `IOCP` (?)
    - [ ] similar projects:
        - [ ] [baskingspot/uring](https://github.com/baskingspot/uring) (for zig)
        - [ ] [lalinsky/zio](https://github.com/lalinsky/zio) (unsure here)
        - [ ] [mitchellh/libxev](https://github.com/mitchellh/libxev) (probs good, mitchellh is a well-known zig dev)

### `stdx.math`

- [ ] add some functions that make calculating weight sums, products etc easier
- [ ] add more statistics functions
    - [ ] maybe add like a Frequency type or something

### `stdx.Io`

- [ ] add some efficient concurrency and synchronisation functionality
	- [ ] DX will need to be super easy and clean
	- [ ] related projects:
		- [ ] [lalinsky/xsync.zig](https://github.com/lalinsky/xsync.zig)
		- [ ] [judofyr/spice](https://github.com/judofyr/spice)
		- [ ] [sackosoft/zig-bbq](https://github.com/sackosoft/zig-bbq)

### `stdx.Io.Terminal`

The open item is images: [kitty-graphics-plan.md](kitty-graphics-plan.md).

### `stdx.time`

- [ ] (?) is there any useful functionality we can utilise similarly:
    - [ ] [baskingspot/time](https://github.com/baskingspot/time)

### `stdx.trace`

- [ ] (?) link a span to the work that it starts on another thread
    - now: a span knows only its thread, so a chain of spans stops at the thread
    - [ ] write the flow events of the Chrome Trace Event Format, which Perfetto shows as arrows
    - [ ] `toolsx trace` needs this to show a hot chain across threads

### `stdx.testing`

- [ ] (?) add mutation test result types to `stdx.testing`
    - [ ] will likely utilise `stdx.math` statistical functionality
    - [ ] ensures scoring and all results are structured properly and consistent

### custom `stdx` modules

- [ ] add support for the following data types:
    - [ ] toml
    - [ ] markdown
    - [ ] yaml
    - [ ] mermaid
    - [ ] sql

---

### bugs found while documenting the modules

These were found on 2027-01-01. Most were not checked a second time, so reproduce
each one before you fix it.

- [ ] serious
    - [ ] `heap.ScopeArenaAllocator.resize`: undefined behaviour in release builds when memory of an outer scope grows
    - [ ] `os.TerminalGuard`: `install`, `restore`, `install` and then `SIGTERM` loops with no end
    - [ ] `os.TerminalGuard`: swallows a `SIGSEGV` from `raise`, and from the code also `BUS`, `ILL` and `FPE`
- [ ] `stdx.flags`
    - [ ] a long enum flag makes `--help` fail after part of the output
    - [ ] two flags with the same short name build with no error
    - [ ] `--help=1` says that `--help` is an unknown flag
    - [ ] a failed write to stderr is reported as "out of memory"
- [ ] `stdx.Io`
    - [ ] `BoundedWriter`: text can follow the truncation marker, after `writableSlice`
    - [ ] `BoundedWriter`: `writableSlice` fails with `error.WriteFailed` on a full writer, and does not drop
    - [ ] `BoundedWriter`: a `size_max` lowered below the text length panics
    - [ ] `prompt`: `\r` counts against the buffer, so `abc\r\n` does not fit 3 bytes
    - [ ] `Path.writeFile`: a symlink with no target gives `error.FileNotFound`
    - [ ] `Path.move`: across drives, a symlink becomes a copy of its target (found by reading only)
- [ ] `stdx.os`
    - [ ] `runStreaming`: reports `.timed_out` when a background child holds the pipe of a program that ended
    - [ ] `run`: an empty `argv` panics and does not return an error
    - [ ] Windows console `read`: a buffer under 8 bytes never gets a key (found by reading only)
    - [ ] Windows console: a repeated key gives one character (found by reading only)
- [ ] other modules
    - [ ] `vcs`: git and jj give a different `subject` for the same message
    - [ ] `vcs.copyFiles`: a branch name such as `cafe` fails with `ToolFailed`
    - [ ] `json.fromJson5`: the diagnostic of an unterminated comment points at an earlier token
    - [ ] `zon.Document.set`: on an empty list, writes a struct field and not a list item
    - [ ] `zon.ListFile.appendWith`: a failed append can leave bytes that break the file (found by reading only)
    - [ ] `math` `Length.from`: a wrong enum literal compiles and then panics
    - [ ] `testing.GuardAllocator`: `ReleaseFast` does not find a second free
    - [ ] `shell.split`: `.bash` does not split `$'\?'` as bash does
    - [ ] the test "a signal to the caller stops the program" sometimes panics at `process_test.zig:214`

---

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
- [x] some Io functions to reduce boilerplate when using readers/writers
    - from: `stdx.Io`
    - `stdx.Io.print`, the prompts and the file functions of `stdx.Io.Path`
    - done: 2027-01-01 15:45 +1100, commit `7026772a`
- [x] (?) look at these libraries:
    - from: `stdx.Io.Terminal`
    - done: 2027-01-01
- [x] enforce stronger types (in particular tagged unions?) to avoid unintentional behaviour
    - from: project level
    - done: 2027-01-01 18:06 +1100, commit `cd2a0bea`
    - the result is a rule in `docs/style.md`
- [x] more use of read-only functions
    - from: project level, "enforce better memory management techniques"
    - done: 2027-01-01 18:06 +1100, commit `cd2a0bea`
    - the result is a rule in `docs/style.md`
- [x] avoid pointers to pointers and function pointers where possible
    - from: project level, "enforce better memory management techniques"
    - done: 2027-01-01 18:06 +1100, commit `cd2a0bea`
    - the result is a rule in `docs/style.md`
- [x] formalise and strengthen the `documentation.md` and `style.md` guides
    - from: project level
    - `documentation.md` covers declarations, functions, parameters and errors, and `toolsx docs` makes the site from the same comments
    - `style.md` covers naming, layout, API design, types, errors, control flow and tests
    - to make the code obey them is other work: [documentation-plan.md](documentation-plan.md)
    - done: 2027-01-01 16:18 +1100, commits `1b3dd72b` and `cd2a0bea`
- [x] capability to generate usage text just from the command definitions
    - from: `stdx.flags`, with its part: a more formalised structure for commands
    - `stdx.flags.writeHelp` and `--help`, with `stdx.flags.Flag` and `CommandInfo`
    - done: 2027-01-01 11:48 +1100, commit `66af0047`
- [x] add formatting / parsing support for network related inputs (ip addresses, ports, http methods etc)
    - from: `stdx.fmt`
    - `stdx.fmt.parseIpAddress`, and `parseValue` reads a `std.Io.net.IpAddress`. Ports use `stdx.math.Bounded`, and `parseValue` already read `std.http.Method`
    - done: 2027-01-01 18:12 +1100, commit `239f21b6`
- [x] (*) make a parser that is much more efficient and performant, as was done for `stdx.json`
    - from: `stdx.zon`
    - the result is a fast path in `stdx.zon.parse`, about 6 to 8 times faster than `std.zon`. It reads each type that `std.zon` reads, but not one with a `volatile` pointer
    - done: 2027-01-01 22:29 +1100, commits `c9a32bdb`, `6e9f876d`, `a5871d2b` and `05c6689d`
- [x] `records`: the caller cannot learn which column is missing or duplicated
    - from: bugs found while documenting the modules, `stdx.csv`
    - `Reader.Options.diagnostic` gets the name of the column
    - done: 2027-01-02 01:07 +1100, commit `0c55ff11`
- [x] `writeRecord`: `ValueTooLong` leaves part of a row in the output
    - from: bugs found while documenting the modules, `stdx.csv`
    - `writeRecord` checks each value before it writes
    - done: 2027-01-02 01:23 +1100, commit `a41cb07c`
- [x] `Writer`: an enum value with no name panics
    - from: bugs found while documenting the modules, `stdx.csv`
    - `writeRecord` gives `error.InvalidValue`
    - done: 2027-01-02 01:24 +1100, commit `6e7e16bb`
- [x] `null` and `""` do not read back as they were written
    - from: bugs found while documenting the modules, `stdx.csv`
    - empty text of an optional is `""`. A file of one column still reads it as `null`
    - done: 2027-01-02 01:28 +1100, commit `55d5d661`
- [x] (?)(*) `stdx.parsers`
    - from: custom `stdx` modules
    - the result is `stdx.syntax`, the shared parts, and `stdx.grammars`, the formats
    - done: 2027-01-02 01:55 +1100, commits `5dfd7a77` to `52ec2a18`
- [x] move `stdx.csv` into here
    - from: custom `stdx` modules, `stdx.parsers`
    - the result is `stdx.grammars.csv`
    - done: 2027-01-02 00:54 +1100, commit `295a0d2b`
- [x] make a generic parser, tokeniser etc
    - from: custom `stdx` modules
    - the result is `stdx.syntax`, with `Lexer`, `Parser` and `Tree`
    - done: 2027-01-02 01:40 +1100, commits `5dfd7a77`, `8caa442c`, `f1a09d8b` and `c9575be2`
- [x] csv
    - from: custom `stdx` modules, "add support for the following data types"
    - `stdx.grammars.csv`, with a new reader and `Reader.columns`
    - done: 2027-01-02 02:18 +1100, commits `0c55ff11` and `1264982d`
- [x] xml
    - from: custom `stdx` modules, "add support for the following data types"
    - `stdx.grammars.xml`, and `stdx.grammars.svg` on top of it
    - done: 2027-01-02 02:13 +1100, commits `5f69c70b` to `7aa49cd7`
- [x] ini
    - from: custom `stdx` modules, "add support for the following data types"
    - `stdx.grammars.ini`
    - done: 2027-01-02 01:38 +1100, commit `21267e9e`
- [x] `env`: an unquoted value that starts with `#` is a comment, so `COLOUR=#ff8800` is empty
    - from: bugs found while documenting the modules, serious
    - a `#` starts a comment only after a space
    - done: 2027-01-02 13:39 +1100, commit `805bc783`

---

## parked

### `stdx.math`

- (*) add in 3d capabilities

---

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
- (?) potentially add an `Owned(T)`/`Borrowed(T)` type system
    - from: `stdx.mem`
- (?) a bounded reader, similar to `stdx.Io.BoundedWriter`
    - from: `stdx.Io`
    - `std.Io.Reader.limited` does this work
- (?) Promise/Future types
    - from: `stdx.Io`, "add some functionality for making async io easier"
    - `std.Io` has futures, groups and queues
- add some functionality for making async io easier
    - from: `stdx.Io`
    - as above
- (?)(*) `stdx.data` with toml & xml parsing support
    - from: custom `stdx` modules
    - rejected as `stdx.csv` was added for maximum impact
- formalise and polish the `style.md` guide, look for shortcomings and room for improvement
    - from: project level
    - rejected in favour of splitting `style.md` into `documentation.md` and `style.md`
- (?) a way of enumerating over all possible error types for a module
    - from: project level
    - no use for it yet
- enforce a memory policy via compile time reflection
    - from: project level, "enforce better memory management techniques"
    - reflection sees types and signatures, not the code of a function
- (?) comparison functions for network related inputs (ip addresses, ports, http methods etc)
    - from: `stdx.mem`
    - `std.Io.net.IpAddress.eql` compares addresses, and `==` compares ports and methods
- (?) add conversions between numbers with different bases (detect base from how it's written?)
    - from: `stdx.fmt`
    - `std.fmt.parseInt` with base 0 reads the prefixes `0x`, `0o` and `0b`
- (?) add conversions from text to a specifc based number (as a number)
    - from: `stdx.fmt`
    - `std.fmt.parseInt` takes the base
- [x] clipboard interaction (writing is done, reading is not)
    - from: `stdx.Io.Terminal`
    - done: 2027-01-01 20:52 +1100, commit `e67fbeba`
- [x] (?) resizing
    - from: `stdx.Io.Terminal`, "easier terminal text"
    - the result is large text, `Region.printScaled`
    - done: 2027-01-01 20:55 +1100, commit `f71b8e38`
- [x] the 14 bugs of the terminal: four serious ones and ten others
    - from: "bugs found while documenting the modules", `stdx.Io.Terminal`
    - done: 2027-01-01 20:45 +1100, commit `2f506632`
