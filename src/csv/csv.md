# stdx.csv

CSV and other delimited text: read and write rows, or a struct for each row.

## When to use it

- You read a table that a person exported from a spreadsheet.
- You write results that a spreadsheet or a script must read.
- You read a file that is too large to hold in memory.

## What is in it

### Read

- `Reader`: gives one row at a time, as a slice of fields.
- `Reader.records`: gives each row as your own struct.

### Write

- `Writer.writeRow`: one row from a slice of fields.
- `Writer.writeHeader`: the names of the fields of a struct as the first row.
- `Writer.writeRecord`: one row from a struct.

## Example

```zig
const Sale = struct { item: []const u8, count: u32, note: ?[]const u8 = null };

var record: [4096]u8 = undefined;
var fields: [16][]const u8 = undefined;
var reader: stdx.csv.Reader = .init(input, .{ .record = &record, .fields = &fields }, .{});

var sales = try reader.records(Sale);
const writer: stdx.csv.Writer = .{ .out = out };
try writer.writeHeader(Sale);
// Keep the large sales.
while (try sales.next()) |sale| {
    if (sale.count > 100) try writer.writeRecord(sale);
}
```

## Defaults

- `Reader.Options.delimiter`: `,`. Set it in `Reader.init`.
- `Writer.delimiter`: `,`. Set the field.
- `Writer.line_end`: `.lf`, which is `\n`. Set `.crlf` for `\r\n`.
- `Writer.value_len_max`: 512 bytes for the text of one value. You cannot change
  it.

## Design

The rules are those of RFC 4180, with `\n` also permitted at the end of a row.
The reader does not allocate: your two buffers set the limits for input that you
do not control.

The field types of a struct are those of `stdx.flags`, so a type with `parse`
works in both.

## Limits

- A `"` in a field with no quotes is an error. Some programs write such files.
- `writeRecord` writes `null` and empty text the same. `Reader.records` gives
  `null` or the default for an empty cell, except for a `[]const u8` field.
- `writeRecord` can fail with `error.ValueTooLong` after it wrote a part of the
  row.
- The reader does not guess the delimiter or the encoding.
- Quotes work the same for each delimiter. Strict TSV has no quotes.
- A spreadsheet can read a field that starts with `=` as a formula. The writer
  does not change it. Do not write text from a stranger without a check.
