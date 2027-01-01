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

The module does not parse JSON. It writes spaces over each comment and trailing
comma in a copy, and then `std.json` reads the copy. Thus `std` owns each JSON
rule, and a line and column are correct for the original text.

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
- The parse makes one copy of the text.
- `std.json` does not limit the depth of a type that contains itself. Limit the
  size of a text from a source that you do not trust.
- `parse` does not give the name of a wrong key.
