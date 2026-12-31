# stdx.time

Civil dates and times, and their text. `std.Io` reads the clocks, and
`std.time.epoch` handles seconds after 1970 only.

```zig
const date: stdx.time.Date = try .init(2024, 4, 28);
const time: stdx.time.Time = try .init(16, 33, 0, 0); // the last one is nanoseconds

try out.print("{f} {f}", .{ date, time }); // 2024-04-28 16:33:00

try stdx.time.writeRfc3339(out, .now(io, .real), .milliseconds); // 2024-04-28T16:33:00.000Z
```

- Years are 0 to 9999. A time outside them is an error.
- There are no time zones and no leap seconds.
- `Date.fromEpochDay` and `toEpochDay` count days from 1970-01-01.

## Ideas

- Read RFC 3339 text.
- `Duration.parse` for text such as `1h30m`, which returns `std.Io.Duration`.
