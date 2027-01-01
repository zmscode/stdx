# stdx.uuid

A UUID (RFC 9562) of version 4 or 7, and the text of a UUID of any version.

The type is `stdx.Uuid`.

## When to use it

- You need an ID that two computers can make without a shared counter.
- You want database keys that sort by their creation time.
- You read an ID from a request, a file or JSON, and you want to check it.

## What is in it

### Make

- `generateV4`: a random ID, for when a person must not guess the next one.
- `generateV7`: an ID that starts with the time, for a database key.
- `v4`: a version 4 ID from bytes that you give, such as in a test.
- `v7`: a version 7 ID from a time and bytes that you give.
- `nil`: the ID with all bits zero.

### Text

- `parse`: reads the text form, with digits of either case.
- `parseLowercase`: accepts only one spelling.
- `toText`: writes the text form, in either case.
- `jsonStringify`: lets the JSON writer of std write an ID as a string.
- `jsonParse`: lets the JSON reader of std read an ID from a string.
- `ParseError`: why a text was refused.

### Read and compare

- `version`: the version of an ID.
- `unixMs`: the creation time in a version 7 ID.
- `toLayout`: the bits as named fields.
- `toInt`: the ID as a number, to store it.
- `fromInt`: the ID of a number.
- `order`: compares two IDs for a sort.
- `eql`: tells if two IDs are the same.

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
