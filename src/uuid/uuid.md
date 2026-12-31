# stdx.uuid

Makes UUIDs (RFC 9562) of version 4 and 7, and reads and writes the text of a UUID
of any version. The type is `stdx.Uuid`.

## When to use it

- You need an ID that two computers can make without a shared counter.
- You want database keys that sort by their creation time.
- You read an ID from a request, a file or JSON, and you want to check it.

## What is in it

- `generateV4`: a random ID. Use it when a person must not guess the next one.
- `generateV7`: an ID that starts with the time. Use it for a database key.
- `v4` and `v7`: the same, from a time and bytes that you give. Use them in tests.
- `parse`: reads the text form. `parseLowercase` accepts only one spelling.
- `toText` and `{f}`: write the text form. `std.json` uses it too.
- `toInt`, `fromInt`, `order` and `eql`: store and compare.
- `version`, `unixMs` and `toLayout`: read the parts.

## Example

```zig
// An API receives an order ID as text. It must be a version 7 ID.
const text = "017f22e2-79b0-7cc3-98c4-dc0c0c07398f";
const id = try stdx.Uuid.parse(text);
if (id.version() != .v7) return error.WrongVersion;
// The ID holds the creation time, in milliseconds.
std.debug.assert(id.unixMs().? == 1_645_557_742_000);
// A new order gets an ID that sorts after this one.
const next = try stdx.Uuid.generateV7(io);
std.debug.assert(id.order(next) == .lt);
```

## Design

`v4` and `v7` take the time and the random bytes, so the same input gives the same
UUID. Only `generateV4` and `generateV7` ask the system for them.

A UUID is 16 bytes with the most significant byte first. Thus a sort of the bytes
is a sort of the UUIDs.

`v7` takes each `u64` time, so it cannot fail. It keeps a fraction of a
millisecond (§6.2, method 3), so IDs that are 245 ns or more apart sort by time.

## Limits

- It makes only versions 4 and 7. It reads the text of each version.
- It does not accept braces, `urn:uuid:` or text without hyphens.
- There is no counter. Two version 7 IDs of the same 244 ns have a random order.
- The order of version 7 IDs breaks when the clock goes back.
- The time in an ID comes from its maker, so it proves nothing.
