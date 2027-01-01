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
  point into your text. Use it for many small texts.
- `ParseOptions`: the dialect, unknown keys and the place of an error.

### Text

- `blankComments`: JSONC into JSON, in place, with each byte in its place.
- `fromJson5`: JSON5 into JSON, in a new text.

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

## Design

`parse` first uses its own parser. That parser reads only a text that is well
formed and fits the type, and reads many string bytes at a time. For each other
text it stops, and `std.json` reads the text again. Thus each error and each rare
form comes from `std`, and the result is the same as the result of `std`.

`parse` gives the fast parser a copy of the text, and the parser writes the
characters of escapes over them. `parseBorrowed` does not change the text, so it
allocates each string with an escape in the arena. Both make the same values and
errors.

For JSONC, `std.json` reads a copy with spaces over each comment and trailing
comma. Thus a line and column are correct for the original text.

JSON5 has tokens that are longer in JSON, such as `.5` and `'a'`. Thus
`fromJson5` writes a new text. It refuses each token that is not JSON5, and
`std.json` checks the order of the tokens. For an error, the module reads the
text again to find the line and column.

The default dialect is JSONC. Select `.json5` for a JSON5 file.

The idea for JSONC comes from `jsonc.zig` of baskingspot/stdx.

## Limits

- `Infinity` and `NaN` are `error.NonFiniteNumber`, because JSON cannot hold
  them.
- A key without quotes can have each character that is not ASCII. JSON5 permits
  only letters and digits there.
- A hexadecimal number has a maximum of 128 bits.
- A text that `std.json` must read is parsed two times. An error is such a case.
- A union, a tuple, a fixed array of bytes, `std.json.Value` and a type with
  `jsonParse` go to `std.json`, with no gain in speed.
- `parse` makes a copy of the text. A result of `parseBorrowed` is valid only
  while the text stays as it is.
- `std.json` does not limit the depth of a type that contains itself. Limit the
  size of a text from a source that you do not trust.
- `parse` does not give the name of a wrong key.

## Speed

The table compares `parse` with `std.json.parseFromSliceLeaky`, in ReleaseFast
on an Apple M6. JSONC with no comments has almost the same speed.

| Text                  | Times faster |
| --------------------- | ------------ |
| Small config          | 4.2          |
| 5000 records          | 4.8          |
| 5000 numbers          | 3.6          |
| Long strings          | 11           |
| Long escaped strings  | 2.5          |
| Short escaped strings | 3.5          |

For 2 million small documents, each parsed alone into a struct of strings and
numbers, in ReleaseSafe:

| Parser                              | Time   |
| ----------------------------------- | ------ |
| `std.json`                          | 469 ms |
| `parse`                             | 135 ms |
| `parseBorrowed`                     | 116 ms |
| A parser written for this one shape | 50 ms  |
