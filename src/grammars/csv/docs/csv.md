# stdx.grammars.csv

CSV and other delimited text: read and write rows, a struct for each row, or a
column for each field.

## When to use it

- You read a table that a person exported from a spreadsheet.
- You write results that a spreadsheet or a script must read.
- You read a file that is too large to hold in memory.

## What is in it

### Read

- `Reader`: gives one row at a time, as a slice of fields.
- `Reader.records`: gives each row as your own struct.
- `Reader.isEmptyInQuotes`: tells `""` from an empty field.
- `Reader.Options.diagnostic`: the line, the column and the name of an error.
- `Records`: the type that `Reader.records` returns.
- `Reader.columns`: a whole file as a `std.MultiArrayList`, one array for each
  field. `ColumnsOptions` and `ColumnsError` go with it.
- `Reader.Buffers` and `Reader.Options`: your memory and the delimiter.
- `Reader.Error` and `RecordError`: why a row or a record was refused.

### Write

- `Writer.writeRow`: one row from a slice of fields.
- `Writer.writeHeader`: the names of the fields of a struct as the first row.
- `Writer.writeRecord`: one row from a struct.
- `Writer.writeColumns`: a header and all the rows of a `std.MultiArrayList`.
- `Writer.LineEnd`: `\n` or `\r\n` after each row.
- `Writer.RecordError`: the errors of `writeRecord`, such as a float that is not
  finite.

## Defaults

- `Reader.Options.delimiter`: `,`. Set it in `Reader.init`.
- `Writer.delimiter`: `,`. Set the field.
- `Writer.line_end`: `.lf`, which is `\n`. Set `.crlf` for `\r\n`.
- `ColumnsOptions.rows_max`: 1,048,576 rows.
- `Writer.value_len_max`: 512 bytes for the text of one value that `writeRecord`
  formats, such as a number. Text fields have no limit. You cannot change it.

## Configuration

This module reads no `config.zon` key and has no build option. The caller gives
each setting in the code.

## Behaviour

- Memory: only `Reader.columns` allocates. The two buffers of the reader set the
  size of a row and the number of its fields.
- `Reader.columns` puts the list in `gpa`. It copies into `arena` the text of
  each field whose type holds a pointer. Use an arena, because nothing frees the
  texts one at a time.
- Lifetime: a row, and the text in a record, are valid until the next call of
  `next`. Copy what you keep.
- Errors: `Reader.line` is the line of the row. For `error.InvalidValue`,
  `Records.column` is the name of the column. After `error.InvalidValue` or
  `error.WrongFieldCount`, the next call reads the next row.
- Diagnostic: `error.InvalidQuote` has a line and a column. A column counts
  bytes. The other errors concern a whole row, so their column is 0.
- `error.MissingColumn` and `error.DuplicateColumn` put the name of the field in
  `Diagnostic.name`.
- Speed: a row with no quotes that the source holds is read in one step. Give the
  source a buffer that is longer than a usual row.
- Empty cells: an optional field gets `null`, also when it has a default that is
  not `null`. `""` gives the empty text to a `?[]const u8` field. Another field
  gets its default.
- Input: the reader skips empty lines and a byte order mark at the start. It
  ignores columns that the struct does not have.
- Output: the writer does not flush. Flush your `std.Io.Writer`. `writeRecord`
  checks each value before it writes, so a row that it refuses writes nothing.
  `writeColumns` writes the rows before the one that it refuses.
- Preconditions: `Reader.init` asserts that the delimiter is not `"`, `\r` or
  `\n`. `writeRow` asserts that it has at least one field. The writer does not
  check its delimiter.
- Threads: do not share one reader or writer between threads without your own
  lock.

## Design

The rules are those of RFC 4180, with `\n` also permitted at the end of a row.
The reader does not allocate: your two buffers set the limits for input that you
do not control.

The reader copies a whole row in one step when it can, and splits it there. Other
rows go field by field, with the runs of `stdx.syntax.takeRun`. Both give the
same rows and the same errors.

The field types of a struct are those of `stdx.flags`, so a type with `parse`
works in both.

## Limits

- `Reader.columns` holds the whole table. For a file that does not fit in memory,
  use `Reader.records`.
- A `"` in a field with no quotes is an error. Some programs write such files.
- In a file of one column, `null` and the empty text of a `?[]const u8` read back
  the same, as `null`.
- The reader does not guess the delimiter or the encoding.
- Quotes work the same for each delimiter. Strict TSV has no quotes.
- A spreadsheet can read a field that starts with `=` as a formula. The writer
  does not change it. Do not write text from a stranger without a check.
