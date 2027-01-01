# stdx.grammars.ini

INI files into a struct, and a struct into an INI file.

## When to use it

- A program has settings that a person edits, with sections.
- You want the line and the column of a wrong setting.

For settings from environment variables, use `stdx.grammars.env`.

## What is in it

### Read

- `parse`: a struct from an INI text.
- `Options`: the diagnostic, and what to do with an unknown name.
- `ParseError`: why `parse` refused a text.

### Write

- `write`: a struct as an INI text.
- `WriteError` and `value_len_max`: when `write` refuses a value.

## Defaults

- `Options.diagnostic`: `null`, so the caller gets no place of an error.
- `Options.allow_unknown`: `false`, so an unknown key or section is an error.
- `value_len_max`: 512 bytes for the text of one value that `write` formats.
  Text fields have no limit.

## Behaviour

- A field with a struct type is a section. A type with `parse`,
  `std.Io.Duration` and `stdx.mem.ByteSize` are values.
- The keys before the first section set the other fields of the struct.
- A key or a section that the text does not have gives the default of its field,
  or `null`. With no default and no `null`, it is `error.MissingKey`.
- A key with no value, such as `port =`, gives `null` to an optional field, the
  empty text to a `[]const u8` field, and the default to another field.
- `""` gives the empty text to a `?[]const u8` field.
- The text of the result points into your input, or into your arena for a value
  with escapes.
- `write` checks each value before it writes. After an error other than
  `error.WriteFailed`, your writer has nothing new.
- `write` does not flush.
- `parse` and `write` keep no state.

## Design

INI has no standard. These are the rules of this module.

- The text is UTF-8, with or without a byte order mark.
- `[section]` starts a section. `key = value` sets a key.
- A line that starts with `;` or `#` is a comment. No comment follows a value or a
  section, so `#ff8800` is a value.
- A value loses the blanks at its ends. Double quotes keep them, and permit
  `\"`, `\\`, `\n`, `\r` and `\t`.
- A key or a section that is in the text two times is an error.

The reader uses `stdx.syntax.Lexer` and `stdx.syntax.Parser`. Its diagnostic
holds the name of a field of your struct, and never a text of the input.

## Limits

- A section cannot hold a section. The build fails for such a struct.
- A list of values is not a type of a key.
- `write` does not keep the comments or the order of an old file.
- With `allow_unknown`, two unknown keys with one name are not an error.
- `write` gives no lines for a `null` section. `parse` then gives the default of
  the field, which can be other than `null`.
- The name of a key or a section is the name of the field, with the same capital
  letters.
