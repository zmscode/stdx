# stdx.json

JSON with comments and trailing commas, into your own type.

## When to use it

- A person writes the file, and wants to add comments to it.
- Another tool gives JSONC, such as the settings file of an editor.

For JSON that a program writes, use `std.json`. For your own settings, ZON and
`stdx.config` give more checks.

## What is in it

### Parse

- `parse`: JSON or JSONC text into a value of your type.
- `ParseOptions`: the dialect, unknown keys and the place of an error.

### Text

- `blankComments`: JSONC into JSON, in place, with each byte in its place.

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

The idea comes from `jsonc.zig` of baskingspot/stdx.

## Limits

- JSON5 is not supported.
- The parse makes one copy of the text.
- `std.json` does not limit the depth of a type that contains itself. Limit the
  size of a text from a source that you do not trust.
- `parse` does not give the name of a wrong key.
