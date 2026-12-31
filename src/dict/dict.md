# stdx.dict

A dictionary of strings that keeps its own copies and the order of its keys. The
type is `stdx.Dict`.

## When to use it

- You collect settings, headers or variables as text.
- You want to write the entries in the order that you added them.
- You do not want to free each key and value.

## What is in it

- `init` and `deinit`: one call frees everything.
- `put` and `putAll`: add or change entries. They copy the strings.
- `get`, `getAs` and `has`: read an entry, as text or as a type.
- `remove` and `clear`: remove one entry, or all of them.
- `count`, `keys` and `values`: visit the entries in order.

## Example

```zig
var dict: stdx.Dict = .init(gpa);
defer dict.deinit();

// The defaults, then the value that the user gave.
try dict.putAll(&.{ .{ "host", "localhost" }, .{ "port", "80" } });
try dict.put("port", "8080");

const host = dict.get("host").?;
const port = try dict.getAs(u16, "port") orelse return error.NoPort;

for (dict.keys(), dict.values()) |key, value| std.log.info("{s}={s}", .{ key, value });
```

## Design

An arena holds the strings, so a slice from `get` stays valid after `put` and
`remove`. `std.BufMap` frees the old value at once, and has no order.

The table is `std.array_hash_map.String`, which keeps the order.

## Limits

- Memory grows with each change of a value. It is not a cache.
- `remove` moves the entries after the removed one.
- A key has one value. It is not a list of pairs.
- It has no limit on its size. Check the input before you fill it from outside.
- It reads and writes no files.
