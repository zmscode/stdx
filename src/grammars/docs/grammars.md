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

## Design

Each format uses the parts of `stdx.syntax` that it needs. The plan for the other
formats is in `docs/syntax-plan.md`.

## Limits

- There is no common interface of the formats. Each one has the API that fits it.
