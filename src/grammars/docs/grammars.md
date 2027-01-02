# stdx.grammars

Readers and writers of text formats, each one in its own namespace.

## When to use it

- You read or write a text format that `std` does not read or write.
- For JSON and ZON, use `stdx.json` and `stdx.zon`, which extend `std`.

## What is in it

### Formats

- `csv`: rows of delimited text, or a struct for each row.
- `env`: settings from environment variables and `.env` files.
- `ini`: settings with sections, into a struct and back.
- `xml`: XML documents, one event at a time.
- `svg`: the paths, transforms and colours of SVG.

## Defaults

- `value_len_max`: 512 bytes for the text of one value that the writer of
  `csv`, `env` or `ini` formats. Text fields have no limit. You cannot change it.
- The overview of each format gives its other defaults.

## Behaviour

- Allocation: each format tells what it allocates. The `csv` and `xml` readers
  use the buffers that you give.
- Threads: the formats have no global state.
- Each format reads and writes bytes that you give, or a `std.Io` reader or
  writer. The code does not depend on the platform.
- Errors: a reader can give the place of an error in a `stdx.syntax.Diagnostic`.
  `svg` has no diagnostic.

## Design

Each format uses the parts of `stdx.syntax` that it needs. The plan for the other
formats is in `docs/syntax-plan.md`.

## Limits

- There is no common interface of the formats. Each one has the API that fits it.
