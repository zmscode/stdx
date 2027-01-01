# stdx.time

Civil dates and times, and their text. `std.Io` reads the clocks, and
`std.time.epoch` handles seconds after 1970. This module adds a date type, a time
type and RFC 3339 text.

## When to use it

- You show or store a date, and you must check that the calendar has it.
- You do sums with days, such as "30 days after this date".
- You write a time in a log or a message that other tools read.

## What is in it

### Dates

- `Date`: a day, from year 0 to year 9999, which the calendar has.
- `Date.parse`: reads a day from text, so a flag or a CSV cell can be a date.
- `Date.addDays`: the day some days later, or earlier.
- `Date.weekday`: the day of the week.
- `Weekday`: the seven days, with Monday first.
- `Date.order`: tells which of two days is first.
- `Date.fromEpochDay`: the date of a number of days from 1970-01-01.
- `Date.toEpochDay`: the number of days from 1970-01-01.

### Times and text

- `Time`: a time of day, with nanoseconds and no leap second.
- `writeRfc3339`: writes a timestamp as RFC 3339 text in UTC.
- `Precision`: the number of fraction digits of that text.
- `WriteError`: why that text was not written.
- `timestamp_min`: the first instant that has text.
- `timestamp_max`: the last instant that has text.

## Example

```zig
// An invoice is due 30 days after its date. Show both days.
const issued = try stdx.time.Date.init(2024, 4, 28);
const due = try issued.addDays(30);
var buffer: [64]u8 = undefined;
const line = try std.fmt.bufPrint(&buffer, "{f} due {f}", .{ issued, due });
std.debug.assert(std.mem.eql(u8, line, "2024-04-28 due 2024-05-28"));
```

## Design

The module does not read a clock. You give it a timestamp, so a test can give a
fixed one.

The precision of `writeRfc3339` is comptime. Thus each line of a log has the same
width, and the lines sort by time.

The conversion between days and dates uses the two functions of Howard Hinnant.
The tests check each day from year 0 to year 9999.

## Limits

- Years are 0 to 9999. A time outside them is an error.
- There are no time zones and no leap seconds.
- `Date.parse` reads a date only. The module does not read an RFC 3339 time.
- To parse a duration such as `1h30m`, use `stdx.fmt.parseDuration`.
