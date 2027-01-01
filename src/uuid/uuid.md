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
- `format`: writes the lowercase text for `{f}` in a format string.
- `text_len`: the 36 characters of the text form.
- `isHyphenIndex`: tells where the text has a hyphen.
- `ParseError`: why a text was refused.

### Read and compare

- `version`: the version of an ID.
- `unixMs`: the creation time in a version 7 ID.
- `toLayout`: the bits as named fields.
- `toInt`: the ID as a number, to store it.
- `fromInt`: the ID of a number.
- `order`: compares two IDs for a sort.
- `eql`: tells if two IDs are the same.
- `Version`: the version number, with `v4` and `v7` named.
- `Layout`: the fields of the 128 bits.
- `byte_len`: the 16 bytes of an ID.
- `rfc_variant`: the variant bits of RFC 9562.

## Defaults

- `generateV4`, `generateV7`: the random bytes come from `io.random`. Give your
  own bytes to `v4` or `v7` to change the source.
- `format` and `jsonStringify`: lowercase digits. Use `toText` for uppercase.

## Behaviour

- Allocation: no function of the type allocates. `jsonParse` gives the allocator
  to `std.json`, which can use it for the string.
- Threads: a `Uuid` is a value of 16 bytes. No function has shared state.
- Errors and panics: `generateV7` returns `error.ClockOutOfRange` for a clock
  before 1970 or after the year 2554. It does not panic for such a clock.
- Blocking: `generateV4` and `generateV7` ask `io` for random bytes. `generateV7`
  also reads the clock.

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
