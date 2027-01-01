# stdx.fmt

Text parsing with a fixed set of accepted forms.

## When to use it

Use it for text from outside the program:

- A command line, a configuration file, an environment variable or a CSV file.
- You want to refuse forms that a person did not mean, such as a number with an underscore.
- You want durations, byte sizes or colours, which have their own forms.

## What is in it

### Numbers

- `parseDecimal`: a base 10 integer.
- `parseFloat`: a finite decimal number.
- `parseByteSize`: a number of bytes with a unit.
- `parseDuration`: a duration with units.

### Other values

- `parseBool`: one of a fixed list of spellings.
- `parseColour`: a colour that starts with `#`.
- `parseIpAddress`: an IPv4 or IPv6 address, with or without a port.

### A value of any type

- `parseValue`: selects the parser from a type.

## Example

A program reads the settings of a server from a list of names and texts.

```zig
const settings = [_][2][]const u8{
    .{ "port", "8080" },
    .{ "timeout", "1m30s" },
    .{ "limit", "1.5GiB" },
};

var port: u16 = 80;
var timeout: std.Io.Duration = .fromSeconds(30);
var limit: stdx.mem.ByteSize = .{ .bytes = 0 };

for (settings) |setting| {
    const name, const text = setting;
    // `parseValue` selects the parser from the type of the setting.
    if (std.mem.eql(u8, name, "port")) port = try stdx.fmt.parseValue(u16, text);
    if (std.mem.eql(u8, name, "timeout")) timeout = try stdx.fmt.parseValue(std.Io.Duration, text);
    if (std.mem.eql(u8, name, "limit")) limit = try stdx.fmt.parseValue(stdx.mem.ByteSize, text);
}

std.debug.assert(port == 8080 and timeout.nanoseconds == 90 * std.time.ns_per_s);
std.debug.assert(limit.bytes == 3 << 29);
```

## Defaults

- `ParseBoolOptions.ignore_case` is `false`. Set it to `true` in the options of `parseBool`.
- `parseValue` reads a `bool` with the default options. To change this, call `parseBool`.
- `parseIpAddress` gives port 0 when the text has no port.

## Design

Each function accepts a small set of forms. A loose form is an option, so that you
see it at the call. `stdx.flags`, `stdx.csv` and `stdx.env` use `parseValue`,
so a field reads the same text in each. The list indexes of
`stdx.zon.Document` use `parseDecimal`.

`parseDecimal` is more strict than `std.fmt.parseInt`:

- `+5`: `std` gives 5. `parseDecimal` gives `error.InvalidCharacter`.
- `1_000`: `std` gives 1000. `parseDecimal` gives `error.InvalidCharacter`.
- `-0` for an unsigned type: `std` gives 0. `parseDecimal` gives `error.InvalidCharacter`.

Both accept `1000`, and `-5` for a signed type.

`std.fmt.parseFloat` accepts `nan`, `inf`, hexadecimal, `+` and `_`. It gives
infinity for a number that is too large. `parseFloat` refuses all of these.

`std` has no function that parses a boolean. `parseBool` accepts the spellings
of `strconv.ParseBool` in Go.

`std` has no function that parses a duration. `parseDuration` accepts the syntax
of `time.ParseDuration` in Go, with these differences:

- It refuses `+`, `.5s` and `5.s`.
- It also accepts `d`, `w` and `y`, so it can read each text that
  `std.Io.Duration` writes.
- It accepts a duration that is as large as `std.Io.Duration` can hold.

`std.fmt.parseIntSizeSuffix` reads a size, but accepts `_` and a size with no
`B`, and has no fraction. `parseByteSize` returns `stdx.mem.ByteSize`.

## Limits

- The module parses only. To write text, use `std.fmt`.
- No function removes spaces. Trim the text first.
- `parseIpAddress` does not look up a host name, and refuses an IPv6 zone.
- `std.Io.Duration` writes at most three digits after the point. Thus a long
  duration that it writes can lose its smallest digits.
- There are no options for leading zeros, `+` or `-0`. They can come from
  [atoi.zig](https://github.com/baskingspot/stdx/blob/main/src/fmt/atoi.zig),
  when a project needs them.
