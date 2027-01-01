# Plan: `stdx.parse`

Date: 2027-01-01. This is a proposal for review. Names of new declarations are
proposals. No part of it is built.

When you complete a step, tick it here. Record each change in the changelog.

## Goal

One collection holds each text format of `stdx`, on a shared core:

- Each format uses only the layers that it needs.
- Each format reports an error in the same way: kind, line and column.
- A person can use the core to write a parser for their own format.
- The API does not have to match `std`.

Not in this plan: a grammar language, a code generator, YAML, Markdown, SQL and
Mermaid. Each one is a large project. Decide on them after the core is stable.

## Names

The collection is `stdx.parse`. The core is at the top, and each format is a
namespace in it:

```text
stdx.parse.Cursor        core
stdx.parse.Diagnostic    core
stdx.parse.Lexer         core
stdx.parse.csv           format: Reader, Writer, Records
stdx.parse.json          format
stdx.parse.zon           format
stdx.parse.xml           format, new
stdx.parse.svg           format, new, uses xml
```

A format joins the collection when it is complete. The collection also holds the
writers of a format, such as `csv.Writer`.

This removes `stdx.csv`, `stdx.json` and `stdx.zon`. Each program that uses them
must change, and this includes `toolsx`. `stdx` has no released version, so the
plan makes one change and keeps no aliases.

## Layers

| Layer  | Gives                                              | Allocates  |
| ------ | -------------------------------------------------- | ---------- |
| Source | `Cursor`, `Span`, line and column, `Diagnostic`    | No         |
| Scan   | The next byte from a set, many bytes at a time     | No         |
| Lexer  | Tokens, from rules that are known at `comptime`     | No         |
| Parser | `peek`, `accept`, `expect`, a depth limit, recovery | No         |
| Tree   | Tokens and nodes in `std.MultiArrayList`            | Yes        |

You write a parser as recursive descent on top of the layers. There are no parser
combinators: Zig has no closures, and their errors are hard to read.

The lexer has modes, because XML has different tokens inside a tag and outside it.

### Slices and streams

`csv.Reader` reads from a `std.Io.Reader` into buffers of the caller. It must
continue to do this. A token that points into the input is easy with a slice. In a
stream, a token can cross a refill of the buffer.

- Source and Scan work with slices and with streams.
- At first, Lexer, Parser and Tree take a slice.

## `MultiArrayList`

`std.MultiArrayList` keeps each field of a struct in its own array. A loop that
reads one field then reads less memory. Padding between fields also goes away.
`std.zig.Ast` keeps its tokens and nodes in this way.

Use it in three places:

1. **Token list.** A kind (`u8`) and a start offset (`u32`). The end comes from a
   second scan, or from the next token.
2. **Document tree**, for XML and SVG. A node has a kind, a parent and a range of
   children. The links are indices, not pointers:
   `const Node = enum(u32) { root = 0, _ };`.
3. **Columns of CSV.** Read a whole table into a `std.MultiArrayList(T)`, and then
   sum or search one column. The list owns a copy of each text field.

Do not use it in the pull readers. They keep one row or one token at a time, and
they do not allocate.

A `u32` offset limits a tree to text below 4 GiB. A longer text is an error.

## Formats

| Format   | Layers                     | Work                                                |
| -------- | -------------------------- | --------------------------------------------------- |
| CSV      | Source, Scan               | Move it. Replace the loop that reads one byte       |
| JSON     | Source, Scan               | Move it. Use the shared `Diagnostic`                |
| ZON      | Source                     | Move it. Use the shared `Diagnostic`                |
| XML      | All                        | New: a pull reader, then a tree                     |
| SVG      | XML, and Lexer for paths   | New                                                 |
| TOML, INI | Lexer, Parser             | Later                                               |

Do not rewrite the fast parsers of JSON and ZON to use the Lexer. They are fast
because each one is written for its format.

### XML

- Elements, attributes, text, CDATA and comments.
- The five named entities and numeric references.
- UTF-8 only.
- Skip `<!DOCTYPE>`. Do not expand its entities, which prevents expansion attacks.

### SVG

- First: elements as types, path data, `transform`, `viewBox`, lengths, colours and
  `style` attributes.
- Later: inheritance of styles.
- Not planned: CSS selectors in `<style>`, and drawing an image.

## Steps

- [ ] 1. Write `Cursor`, `Span`, `Diagnostic` and the scan functions, with tests.
- [ ] 2. Measure the speed of `csv.Reader`.
- [ ] 3. Move CSV to `stdx.parse.csv` on the core. All its tests pass, and it is not
      slower.
- [ ] 4. Write the Lexer and the Parser, with the XML pull reader.
- [ ] 5. Add the XML tree with `MultiArrayList`.
- [ ] 6. Add SVG.
- [ ] 7. Move JSON and ZON into the collection.
- [ ] 8. Add the CSV columns.

The API of the core is not stable until step 4 is complete. CSV and XML are very
different, so the two of them test it.

## Risks

| Risk                                      | What to do                                   |
| ----------------------------------------- | -------------------------------------------- |
| A shared layer makes a parser slower      | Measure before and after each move           |
| The core fits only the first format       | Keep it unstable until XML works             |
| The move breaks programs that use `stdx`  | Do each move in one commit, with a changelog |
| The scope grows                           | Add a format only when a program needs it    |

## Sources

| Source                                                         | Idea to take                                |
| -------------------------------------------------------------- | ------------------------------------------- |
| [lexy](https://github.com/foonathan/lexy)                      | Explicit lookahead and good errors          |
| [parser-toolkit](https://github.com/ikskuh/parser-toolkit)     | A tokenizer apart from the parser core      |
| [re2c](https://github.com/skvadrik/re2c)                       | Rules become direct branches, at `comptime`  |
| [participle](https://github.com/alecthomas/participle)         | A grammar on the fields of a struct, later  |
| [nom](https://github.com/rust-bakery/nom)                      | Small parts that work on slices             |

Check the licence of each source before you copy code, and record the code in
[THIRD_PARTY.md](../THIRD_PARTY.md).

## Questions for the review

1. Is `stdx.parse` the right name, when the collection also holds writers? The
   other name is `stdx.formats`.
2. Does `env` also give its dotenv reader to the collection?
3. Do JSON and ZON move, or only the new formats and CSV? The proposal moves them.
