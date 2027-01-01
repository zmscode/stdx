# Review of ideas.md

_Written 2027-01-01, with Zig 0.17.1. The list is [ideas.md](ideas.md)._

A size is S, M, L or XL.

## Decisions

- `stdx.Io` and `stdx.Io.Terminal` come first.
- A full TUI does not belong in `stdx`. The parts to make one do.

## Advice

- Before you add a thing, read the `std` source. The [style guide](style.md)
  does not permit a second copy of `std`.
- Add a thing when two projects need it. The list is much longer than the time.
- Do not mark an idea as required until it has one real use.

## Project level

| Idea                                       | Verdict                                                                      | Size |
| ------------------------------------------ | ---------------------------------------------------------------------------- | ---- |
| Improve the style guide                    | Do it in small changes, when the code shows a gap                            | S    |
| Stronger types                             | Not one task. Apply it to each new API                                       |      |
| `.env` files                               | Good. `std.process.Environ.Map` holds the values, so only the parser is new  | S    |
| List all errors of a module                | Compile-time reflection can do it. Named error sets already tell the reader  | M    |
| Memory rules                               | Make them `toolsx lint` rules. Reflection cannot read the body of a function | M    |
| `types.zig`, `errors.zig`, `constants.zig` | Drop. A file for each subject is easier to read                              |      |
| Turn modules off in `config.zon`           | Now a permissions rule, in the ideas of `toolsx`                             |      |

## Docs

The work is in `toolsx`, not here. Phosphor icons, a sidebar and a theme picker
are there now.

| Idea                                                      | Verdict                                                             | Size |
| --------------------------------------------------------- | ------------------------------------------------------------------- | ---- |
| More themes, a better sidebar, navigation between modules | Good                                                                | M    |
| Command palette                                           | Good. Start with names, then tags                                   | M    |
| Tags                                                      | Possible. Zig has no tags, so `toolsx` must read them from comments | M    |
| React, Tailwind and routers                               | Drop. They add a Node build to a Zig tool                           | L    |

## stdx.config

`File.load` already gives a default to each field that the file leaves out.

| Idea                               | Verdict                                                     | Size |
| ---------------------------------- | ----------------------------------------------------------- | ---- |
| Edit settings from code            | Good. Build it on `stdx.zon.Document`, which keeps comments | S    |
| Settings for each operating system | Possible, as a second file that wins over the first         | M    |
| Required fields                    | Possible, but a required field stops a program with no file | S    |

## stdx.flags

The parser already suggests the closest command.

| Idea                                     | Verdict                                                 | Size |
| ---------------------------------------- | ------------------------------------------------------- | ---- |
| `Command` type with short and long names | Wait for a use that the struct and union form cannot do | M    |
| Run the guessed command                  | Drop. A wrong guess can destroy files                   |      |
| Limits on values                         | Good. A type with a `parse` function already works      | S    |
| Flag chaining, quotes in config          | Define the need first                                   |      |

## stdx.math

| Idea                                         | Verdict                                                                                 | Size    |
| -------------------------------------------- | --------------------------------------------------------------------------------------- | ------- |
| Casts                                        | `std.math.cast` and `lossyCast` do most of this. An options type hides what can be lost |         |
| `Percent`, `Probability`, angle and ID types | Good, one at a time. `std.Io.Duration` does time                                        | S each  |
| Currency                                     | Possible. Rounding rules make it larger than it looks                                   | L       |
| Set of permitted number properties           | Put the rule in the type that needs it                                                  |         |
| Complex numbers, 3D, expression engine       | Later                                                                                   | L to XL |

## stdx.Io

| Idea                        | Verdict                                                  | Size   |
| --------------------------- | -------------------------------------------------------- | ------ |
| Bounded writer              | Done                                                     | S      |
| Bounded reader              | Drop. `std.Io.Reader.limited` does it                    |        |
| Less reader and writer code | First collect real examples of the repeated code         | S each |
| Easier async, futures       | `std.Io` has `Future`, `Group`, `async` and `concurrent` |        |

## stdx.Io.Terminal

| Part                                                           | State                                          | Size   |
| -------------------------------------------------------------- | ---------------------------------------------- | ------ |
| Colour, bold, italic, hyperlinks, clipboard write, window size | Done                                           | S to M |
| Cursor movement, screen clear, alternate screen, raw mode      | Done                                           | S to M |
| Key, mouse and paste input                                     | Done                                           | L      |
| Cell buffer that writes only changes                           | The base of a TUI that does not flicker        | L      |
| Text width of Unicode                                          | Necessary for correct columns. It needs tables | L      |
| Kitty graphics                                                 | Later                                          | L      |

Compare the design with [libvaxis](https://github.com/rockorager/libvaxis) before
the input parser and the cell buffer.

## stdx.mem and stdx.heap

| Idea                            | Verdict                                                                                     | Size |
| ------------------------------- | ------------------------------------------------------------------------------------------- | ---- |
| `fastmem`                       | Done as our own `copy`, `move` and `set`, with no dependency. Faster for short lengths only | M    |
| `Owned`, `Borrowed`             | Zig cannot enforce them. They are names only                                                |      |
| Handles                         | Done: `stdx.mem.SlotMap`, with a fixed number of slots                                      | M    |
| String key and value list       | Done: `stdx.heap.Dict`. `std.BufMap` has no order and frees old values                      | S    |
| More allocators                 | Done: startup-only, counting, size class pool and bump arena                                | M    |
| Arena for lifetimes             | Done: `stdx.heap.ScopeArenaAllocator`. The `toolsx memory` part is open                     | S    |
| `Shared(T)`, retain and release | Rejected                                                                                    |      |

## stdx.fmt, log, shell, http

| Idea                              | Verdict                                                 | Size |
| --------------------------------- | ------------------------------------------------------- | ---- |
| IP addresses, ports, HTTP methods | `std.Io.net` and `std.http` have them                   |      |
| Detect the base of a number       | `std.fmt.parseInt` does it with base 0                  |      |
| Log times and dates               | Mostly done: the export file has dates                  |      |
| Log path in `config.zon`          | Good                                                    | S    |
| More shell support                | `quote` covers POSIX, bash and fish. Name the next need |      |
| URL and status code types         | `std.Uri` and `std.http.Status` exist                   |      |

## Large modules

| Idea                 | Verdict                                              | Size    |
| -------------------- | ---------------------------------------------------- | ------- |
| A faster JSON parser | Much work. Measure that `std.json` is too slow first | XL      |
| JSONC and JSON5      | Possible without a new parser for JSONC              | S to M  |
| CSV                  | The most useful of the data formats                  | M       |
| TOML, XML            | Wait for a use                                       | L to XL |
| `stdx.db`            | A separate project. Each protocol is large           | XL      |
