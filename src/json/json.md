# stdx.json

JSON, JSONC and JSON5 into your own type.

## When to use it

- A person writes the file, and wants to add comments to it.
- Another tool gives JSONC, such as the settings file of an editor.

For JSON that a program writes, use `std.json`. For your own settings, ZON and
`stdx.config` give more checks.

## What is in it

### Parse

- `parse`: JSON, JSONC or JSON5 text into a value of your type.
- `parseBorrowed`: the same, without the copy of the text. Strings of the result
  can point into your text. Use it for many small texts.
- `ParseOptions`: the dialect, unknown keys and the place of an error.
- `Dialect`: JSON, JSONC or JSON5.
- `ParseError`: each error of a parse.

### Text

- `blankComments`: JSONC into JSON, in place, with each byte in its place.
- `fromJson5`: JSON5 into JSON, in a new text.

### Errors

- `Diagnostic`: the line and column of an error.
- `SyntaxError`: the error of `blankComments`.
- `Json5Error`: the errors of `fromJson5`.

## Example

```zig
const Settings = struct { port: u16 = 8080, name: []const u8 };

var diagnostic: stdx.json.Diagnostic = .{};
const settings = try stdx.json.parse(Settings, arena,
    \\{
    \\  "name": "lamp", // A comment and a trailing comma are permitted.
    \\}
, .{ .diagnostic = &diagnostic });
```

For many small texts, such as a file with one value on each line, use one arena
and empty it for each text. It then has its memory after the first texts, and
`parseBorrowed` allocates only for lists and for strings with escapes.

```zig
var lines = std.mem.tokenizeScalar(u8, log, '\n');
while (lines.next()) |line| {
    _ = scratch.reset(.retain_capacity);
    const event = try stdx.json.parseBorrowed(Event, scratch.allocator(), line, .{});
    // `event` is valid until the next turn.
}
```

## Defaults

| Name | Value | How to change it |
| --- | --- | --- |
| `ParseOptions.dialect` | `.jsonc` | Set `.dialect`. |
| `ParseOptions.ignore_unknown_fields` | `false` | Set it to `true`. |
| `ParseOptions.diagnostic` | `null`, no place | Give a pointer to a `Diagnostic`. |

## Design

For most types, `parse` first uses its own parser. That parser reads only a text
that is well formed and fits the type, and reads many string bytes at a time. It
reads the keys of a struct fastest when they are in the order of its fields. For
each other text it stops, and `std.json` reads the text again. Thus each error of the JSON
and each rare form comes from `std`, and the result is the same as the result of
`std`.

`parse` gives the fast parser a copy of the text, and the parser writes the
characters of escapes over them. `parseBorrowed` does not change the text, so it
allocates each string with an escape in the arena. Both make the same values and
errors.

For JSONC, `std.json` reads a copy with spaces over each comment and trailing
comma. Thus a line and column are correct for the original text.

JSON5 has tokens that are longer in JSON, such as `.5` and `'a'`. Thus
`fromJson5` writes a new text. It refuses each token that is not JSON5, and
`std.json` checks the order of the tokens. For an error of `std.json`, the module
reads the JSON5 text again to find the line and column.

The default dialect is JSONC. Select `.json5` for a JSON5 file.

The idea for JSONC comes from `jsonc.zig` of baskingspot/stdx.

## Limits

- In JSON5, `Infinity` and `NaN` are `error.NonFiniteNumber`, because JSON
  cannot hold them.
- A number that is too large for its float type, such as `1e999`, gives
  infinity, as `std.json` does.
- A key without quotes can have each character that is not ASCII. JSON5 permits
  only letters and digits there.
- A hexadecimal number has a maximum of 128 bits.
- The module parses a text two times when `std.json` must read it. An error is
  such a case.
- A union, a tuple, a `[N]u8` array, `std.json.Value` and a type with
  `jsonParse` go to `std.json`, with no gain in speed.
- `parse` makes a copy of the text. A result of `parseBorrowed` is valid only
  while the text stays as it is.
- The parsers do not limit the depth of a type that contains itself. Limit the
  size of a text from a source that you do not trust.
- `parse` does not give the name of a wrong key.

## Speed

Run the measurement with:

```bash
zig build json-speed -Doptimize=ReleaseFast
```

The table compares `parse` with `std.json.parseFromSliceLeaky`, on an Apple M6.
The texts are in [`examples/json_speed.zig`](../../examples/json_speed.zig). JSONC
with no comments has almost the same speed.

| Text                  | Times faster |
| --------------------- | ------------ |
| Small config          | 4.5          |
| Indented config       | 2.9          |
| 5000 records          | 5.5          |
| Indented records      | 3.1          |
| 5000 numbers          | 3.8          |
| Exponent numbers      | 3.5          |
| Long strings          | 11           |
| Long escaped strings  | 2.2          |
| Short escaped strings | 2.4          |

For 2 million documents of one line each, parsed alone into a struct of strings
and numbers, in ReleaseSafe:

| Parser                              | Time   |
| ----------------------------------- | ------ |
| `std.json`                          | 474 ms |
| `parse`                             | 128 ms |
| `parseBorrowed`                     | 107 ms |
| A parser written for this one shape | 54 ms  |

The last parser reads only one order of keys, with no spaces and no escapes. It is
not in the repository.
