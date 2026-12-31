# stdx.fmt

Text parsing that is more strict than `std.fmt`.

## `parseDecimal`

```zig
const port = try stdx.fmt.parseDecimal(u16, "8080");
```

| Text | `std.fmt.parseInt` | `parseDecimal` |
| --- | --- | --- |
| `1000` | 1000 | 1000 |
| `-5` for a signed type | -5 | -5 |
| `+5` | 5 | `error.InvalidCharacter` |
| `1_000` | 1000 | `error.InvalidCharacter` |
| `-0` for an unsigned type | 0 | `error.InvalidCharacter` |

It accepts leading zeros. The error names are those of `std.fmt.parseInt`.

`stdx.flags` and the list indexes of `stdx.zon.Document` use it.

## Ideas

- `parseBool` that accepts more spellings (`true`, `True`, `t`, `1`, and the same for false).
- Options for leading zeros, `+` and `-0`, as in
  [atoi.zig](https://github.com/baskingspot/stdx/blob/main/src/fmt/atoi.zig).
  Add them when a project needs them.
