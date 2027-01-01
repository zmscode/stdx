# Plan: `stdx.syntax` and `stdx.grammars`

Date: 2027-01-01. This is a proposal for review. Names of new declarations are
proposals. A ticked step is built.

When you complete a step, tick it here. Record each change in the changelog.

## Goal

Two modules read and write text formats:

- `stdx.syntax` holds the shared parts: cursor, scan, lexer, parser, tree and
  diagnostic. It knows no format.
- `stdx.grammars` holds one namespace for each format, on top of `stdx.syntax`.

Each grammar reads and writes its format. A format uses only the parts that it needs. A person can use `stdx.syntax` to
write a parser for their own format. The API does not have to match `std`.

The first targets are `csv` and `env`. They move into `stdx.grammars` as soon as
the parts of `stdx.syntax` that they need are ready.

Not in this plan: a grammar language, a code generator, YAML, Markdown, SQL,
Mermaid and drawing an image.

## Decisions

| Subject          | Decision                                                          |
| ---------------- | ----------------------------------------------------------------- |
| Shared parts     | `stdx.syntax`                                                     |
| Formats          | `stdx.grammars`                                                   |
| `csv` and `env`  | Move into `stdx.grammars`. No aliases stay at the old path        |
| `json` and `zon` | Do not change. Each one is the parallel of a part of `std`        |
| Direction        | Each grammar reads and writes                                     |
| Parser style     | Recursive descent. No parser combinators                          |
| Memory           | Pull readers and writers do not allocate. Trees do                |
| Test grammar     | INI tests `Lexer` and `Parser`                                    |
| Overviews        | One `.md` file for each grammar. `toolsx docs` changes to show it |

Zig has no closures, and the errors of parser combinators are hard to read.

No released version of `stdx` exists, so the moves keep no aliases. `toolsx` uses
only `json` and `zon`, so it needs no change.

## Layout

```text
src/syntax/
  syntax.zig        root
  syntax.md         overview
  Diagnostic.zig    Diagnostic, Place
  Cursor.zig        Cursor
  ByteSet.zig       ByteSet
  scan.zig          run-time byte sets, streams
  lexer.zig         Lexer, Rule, TokenList
  parser.zig        Parser
  tree.zig          Tree
  escape.zig        Escape, writeEscaped
  tests/
src/grammars/
  grammars.zig      root
  grammars.md       overview
  csv/              csv.zig, Reader.zig, records.zig, Writer.zig, csv.md, tests/
  env/              env.zig, entries.zig, env.md, tests/
  ini/              ini.zig, ini.md, tests/
  xml/              xml.zig, Reader.zig, Writer.zig, Document.zig, xml.md, tests/
  svg/              svg.zig, path.zig, transform.zig, paint.zig, Document.zig, Writer.zig,
                    svg.md, tests/
```

`stdx.syntax` imports only `std` and `stdx.simd`. `stdx.grammars` can also import
`fmt`, `mem`, `colour` and `math`. `stdx.syntax` never imports a grammar.

## `stdx.syntax`

### Diagnostic

The error that a function returns tells the kind. The diagnostic tells the place.

```zig
/// A place in a text. The line and the column start at 1. The column counts bytes.
pub const Place = struct { offset: u64 = 0, line: u64 = 0, column: u64 = 0 };

pub const Diagnostic = struct {
    place: Place = .{},
    /// What the parser expected. Text from `comptime` only.
    expected: []const u8 = "",
    /// A field, column or variable name of the program.
    name: []const u8 = "",
};
```

The values of a `.env` file are often secrets. Thus no field of `Diagnostic` holds
text from the input. Each function that sets `expected` takes it as a `comptime`
parameter. A test checks that a secret value is not in the diagnostic.

### Cursor

A `Cursor` reads a slice: `text` and `index`.

| Function    | Gives                                           |
| ----------- | ----------------------------------------------- |
| `isAtEnd`   | `true` when each byte is read                   |
| `rest`      | The text that is not read                       |
| `peek`      | The next byte, or `null`                        |
| `peekAt`    | A byte ahead, or `null`                         |
| `next`      | The next byte, and moves                        |
| `eat`       | `true` if the next byte matches, and moves      |
| `eatText`   | The same, for a `comptime` text                 |
| `takeWhile` | The run of bytes that are in a `ByteSet`        |
| `takeUntil` | The run of bytes before the first byte of a set |
| `place`     | The `Place` of `index`                          |

`place` counts the lines only when you call it, which is usually after an error.
Thus the usual path pays nothing for line numbers.

### Scan

- For a set that is known at `comptime`, use `stdx.simd.findAny`. It exists.
- Add `findAnyOf` for bytes that are known only at run time, such as the
  delimiter of CSV.

### Streams

There is no new stream type. A grammar reads from a `*std.Io.Reader`, and one
function copies a run of bytes at a time:

```zig
/// Copies from `source` to `out`, up to the first byte of `stops`. It takes that
/// byte from the source and returns it. Returns `null` at the end.
pub fn takeRun(
    source: *std.Io.Reader,
    comptime count: usize,
    stops: [count]u8,
    out: []u8,
    len: *usize,
) error{ ReadFailed, TooLong }!?u8
```

It uses `peekGreedy(1)` and `toss`, so a refill of the buffer needs no special
code. A buffer of 1 byte still works.

### Lexer

The rules are known at `comptime`. A mode selects the rules, because XML and other
formats have different tokens in different places.

```zig
pub fn Rule(comptime Kind: type, comptime Mode: type) type {
    return struct {
        mode: Mode,
        match: union(enum) {
            literal: []const u8,
            run: struct { first: ByteSet, rest: ByteSet },
            delimited: struct { open: []const u8, close: []const u8 },
        },
        /// `null` skips the text.
        kind: ?Kind,
        /// The mode after this token.
        then: ?Mode = null,
    };
}
```

- The first rule that matches wins.
- The build fails when a literal can never match, because a shorter literal of the
  same mode comes before it and is its start.
- A token is `kind`, `start` and `end`, with `u32` offsets.
- Errors: `UnknownByte`, `Unterminated` and `TooLong` (4 GiB or more).
- A `TokenList` is a `std.MultiArrayList` of `kind` and `start`, for a parser that
  must look back.

### Parser

A `Parser` holds a lexer, one token of lookahead and a depth.

| Function          | Work                                                  |
| ----------------- | ----------------------------------------------------- |
| `peek`, `next`    | Reads tokens                                          |
| `accept(kind)`    | Takes the token if it has this kind                   |
| `expect(kind, t)` | Takes the token, or fails with `t` as `expected`      |
| `enter`, `leave`  | Counts the depth. `enter` fails at `depth_max`        |
| `skipPast(kinds)` | Recovers after an error, so one run finds more errors |

The caller gives a slice for the diagnostics. Its length is the largest number of
errors. `depth_max` is 64 unless the caller sets it.

### Tree

`Tree(Kind)` keeps nodes in a `std.MultiArrayList`, in the order of the text. A
loop that reads one field then reads less memory. `std.zig.Ast` works in this way.

```zig
pub const Index = enum(u32) { root = 0, _ };

pub const Node = struct {
    kind: Kind,
    start: u32,
    len: u32,
    parent: Index,
    /// The first node after this node and all its children.
    end: Index,
};
```

The children of a node are the nodes from `index + 1` to `end`. To get the next
sibling, jump to the `end` of the child. The tree needs no lists of pointers.

Nodes point into the source text, so the text must stay as long as the tree.

### Writing

Most of the work of a writer belongs to its format. The shared part is escaping:

```zig
pub const Escape = struct { byte: u8, text: []const u8 };

/// Writes `text`, with each byte of `escapes` replaced by its text.
pub fn writeEscaped(
    out: *std.Io.Writer,
    text: []const u8,
    comptime escapes: []const Escape,
) std.Io.Writer.Error!void
```

It writes the runs between the special bytes in one call each.

### Rules for each writer

- It writes to a `*std.Io.Writer`, and does not allocate.
- The caller gives plain text. The writer escapes it.
- It never writes what its reader refuses. It returns an error.
- It checks the input of a call before it writes, so a failed call leaves no part
  of a row or a name.
- A fuzz test writes a value, reads it and compares the two.

## `stdx.grammars.csv`

### Public API

`Reader`, `Writer`, `Records` and `RecordError` keep their names. The changes:

- `Reader.Options` gets `diagnostic: ?*syntax.Diagnostic`.
- An error now has a column, not only a line.
- `error.MissingColumn` and `error.DuplicateColumn` put the field name in
  `diagnostic.name`. This fixes a known bug.

### Writer

The writer keeps its functions. It uses `writeEscaped` for the quotes.

### Reader

The reader now takes one byte at a time. The new reader takes a run at a time with
`takeRun`:

| Place in a field | Stops                         |
| ---------------- | ----------------------------- |
| Plain            | Delimiter, `\n`, `\r` and `"` |
| Between quotes   | `"` and `\n`, to count lines  |

The behaviour must stay the same:

- A line with no bytes is not a row.
- A row ends with `\n` or `\r\n`. A `\r` with no `\n` is part of a field.
- `""` between quotes is one quote.
- A `"` in a plain field is `error.InvalidQuote`.
- The reader removes a byte order mark at the start of the first line.
- The reader does not allocate.

## `stdx.grammars.env`

- `load`, `read`, `parse`, `Entries` and `Entry` keep their names.
- `Entries` reads with `Cursor` and the scan functions, not with its own loops.
- `env.Diagnostic` goes away. `syntax.Diagnostic` replaces it, so `line` becomes
  `place.line`, and a syntax error gets a column.
- `load` and `read` also read the environment of the process. They move with the
  rest of the module.
- A new function, `write`, writes a struct as a `.env` file. It adds quotes when a
  value needs them. A `null` field gives no line. An empty optional text reads
  back as `null`.
- The rules of the file do not change. This includes the `#` at the start of a
  value, which is in the list of bugs.

## `stdx.grammars.ini`

CSV, `env`, XML and SVG do not need `Lexer` or `Parser`: each one is simpler or
faster on a `Cursor`. INI is the grammar that tests those two parts. Its lexer has
three modes: the start of a line, after a key, and a value.

INI has no standard. These are the rules of this reader:

- UTF-8, with or without a byte order mark.
- `[section]` starts a section. `key = value` sets a key.
- A line that starts with `;` or `#` is a comment. No comment follows a value, so
  `#ff8800` is a value.
- A value loses the blanks at its ends. Double quotes keep them, and permit
  `\"`, `\\`, `\n`, `\r` and `\t`.
- A key or a section that is in the text two times is an error.

`parse` reads into a struct. A field with a struct type is a section, but a type
with a `parse` function is a value. The other fields are keys, which
`stdx.fmt.parseValue` reads. Keys before the first section set the fields of the
top struct. An unknown key is an error, unless the caller permits it.

`write` writes a struct in the same form. It does not keep comments.

## `stdx.grammars.xml`

### Reader

A pull reader over a slice. It does not allocate. The caller gives the memory for
the names of the open elements, and its length is the largest depth.

```zig
var open: [64][]const u8 = undefined;
var reader: stdx.grammars.xml.Reader = .init(text, .{ .open = &open }, .{});
while (try reader.next()) |event| switch (event) {
    .element_start => |element| try show(element.name, element.attributes()),
    .element_end, .text, .cdata, .comment => {},
};
```

- Text and values are slices of the input. `xml.decode` writes the decoded form to
  a `Writer`, with entities and line ends changed.
- Entities: `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;` and numeric references.
- UTF-8 only.
- Skip the XML declaration, processing instructions and `<!DOCTYPE>`, with its
  internal subset. Never expand its entities, which prevents expansion attacks.
- Errors: `UnexpectedEnd`, `InvalidName`, `MismatchedTag`, `DuplicateAttribute`,
  `UnknownEntity`, `TooDeep`, `TooManyAttributes`, `MultipleRoots` and
  `InvalidUtf8`.
- An element has at most 256 attributes unless the caller sets it.

Limits: no namespace resolution (`xlink:href` is a name), no validation and no
custom entities. Some SVG files from drawing programs declare their own entities.
The reader refuses them.

### Document

`Document.parse` builds a `syntax.Tree` from the events. The attributes are in a
second `MultiArrayList`, in the order of their elements. The caller sets the
largest number of nodes.

### Writer

The writer streams. The caller gives the memory for the names of the open elements
and of the attributes of one element. Each name must stay until its element ends.

```zig
var writer: stdx.grammars.xml.Writer = .init(out, .{ .open = &open, .attributes = &names }, .{});
try writer.start("svg");
try writer.attribute("viewBox", "0 0 10 10");
try writer.start("title");
try writer.text("a < b");
try writer.end();
try writer.end();
try writer.finish();
```

- It also writes comments, CDATA and the XML declaration.
- `attributeBegin`, `attributeValue` and `attributeEnd` write one long value in
  parts, with no buffer.
- Errors: `InvalidName`, `InvalidCharacter`, `InvalidComment`,
  `DuplicateAttribute`, `LateAttribute`, `Unbalanced`, `TooDeep`,
  `TooManyAttributes` and `WriteFailed`.
- `indent` is 0 unless the caller sets it, which adds no line breaks. An element
  with text gets no indent, because the spaces would change its text.

`Document.write` writes a parsed tree. It keeps elements, attributes, text and
comments. It does not keep the spaces inside tags or the type of the quotes. An
edit of a parsed tree is not in the first version.

## `stdx.grammars.svg`

SVG is XML with its own small languages in the attributes. Most of the work is in
those languages.

Each value type has `parse` and `format`, so the reader and the writer share one
set of types: `Command`, `Transform`, `ViewBox`, `Length` and `Paint`.

### Path data

`PathData` reads the `d` attribute, one command at a time, with no allocation.

- Commands: move, line, horizontal, vertical, cubic, smooth cubic, quadratic,
  smooth quadratic, arc and close. Each one can be absolute or relative.
- More numbers after a command repeat it. After a move, they are lines.
- Numbers can touch: `1.5.5` is two numbers, and so is `-1-2`.
- The two flags of an arc are one character each, and need no space.
- At an error, the commands before it stay valid.

`PathData` uses a `Cursor`, not the `Lexer`: the meaning of `011` depends on its
place. `stdx.fmt.parseFloat` refuses `.5` and `+5`, which SVG permits, so SVG scans
its own numbers.

### Other values

| Value       | Type                                                                                        |
| ----------- | ------------------------------------------------------------------------------------------- |
| Points      | `stdx.math.Geometry(f32, .{})`. Its `y` goes down, as in SVG                                |
| `transform` | A `stdx.math.Matrix`. Functions: `matrix`, `translate`, `scale`, `rotate`, `skewX`, `skewY` |
| `viewBox`   | A rectangle. Refuse a negative size before `Rect.init`, which asserts                       |
| Length      | A number and a unit: none, `px`, `pt`, `pc`, `mm`, `cm`, `in`, `em`, `ex`, `%`              |
| Paint       | `none`, `currentColor`, a colour, or `url(#name)`                                           |
| `style`     | `name: value` pairs. A pair wins over the attribute with the same name                      |

`stdx.colour` reads only `#` and hexadecimal digits. SVG adds `rgb()`, `hsl()` and
the colour names.

### Document

An element is a tag of an enum: `svg`, `g`, `defs`, `use`, `path`, `rect`, `circle`,
`ellipse`, `line`, `polyline`, `polygon`, `text`, `title`, `desc` and `other`.

Later: inheritance of styles, and gradients. Not planned: CSS selectors in
`<style>`.

### Writer

`svg.Writer` is a layer on `xml.Writer`, with a function for each shape:

```zig
var svg: stdx.grammars.svg.Writer = .init(&xml);
try svg.begin(.{ .view_box = .{ .x = 0, .y = 0, .width = 100, .height = 50 } });
try svg.rect(.{ .x = 1, .y = 1, .width = 8, .height = 4 }, .{ .fill = .none });
var path = try svg.path(.{});
try path.command(.{ .move_to = .{ .x = 0, .y = 0 } });
try path.command(.{ .line_to = .{ .x = 10, .y = 5 } });
try path.end();
try svg.end();
```

- A number that is not finite is `error.NotFinite`.
- Path data has a space between the numbers, which each reader reads correctly.
- An element with no function here goes through `xml.Writer`.

## `MultiArrayList`

| Use            | Where                | Fields                                  |
| -------------- | -------------------- | --------------------------------------- |
| Token list     | `syntax.TokenList`   | `kind`, `start`                         |
| Document tree  | `syntax.Tree`        | `kind`, `start`, `len`, `parent`, `end` |
| XML attributes | `xml.Document`       | `owner`, `name`, `value`                |
| Columns of CSV | `csv.Reader.columns` | The fields of your struct               |

`columns` reads a whole table, so that you can sum or search one column:

```zig
var table = try reader.columns(Sale, gpa, arena, .{ .rows_max = 1_000_000 });
defer table.deinit(gpa);
for (table.items(.price)) |price| total += price;
```

The list is in `gpa`, and a copy of each text field is in `arena`.
`csv.Writer.writeColumns` writes such a list back.

The pull readers do not use `MultiArrayList`: they keep one row or one token.

## Tests

- Put the tests in the `tests/` directory of each part, and import them in
  `src/stdx.zig`.
- Write a fuzz test for each parser.
- Before a reader changes, add a test for each behaviour in this plan that has
  none.
- For `csv` and `env`, run a differential fuzz test: the old reader and the new
  reader give the same rows and the same errors. Remove the old reader after.
- Test `takeRun` with a 1 byte buffer, and with a refill at each offset.
- Run the tests in Debug, ReleaseSafe and ReleaseFast.

## Overviews

Each grammar keeps its overview beside its root file, such as `csv/docs/csv.md`.
`toolsx docs` now shows an overview only for a module directly in `stdx`. The
change in `toolsx`:

- The server accepts `/overview/grammars/csv.md`, and reads
  `grammars/csv/csv.md`. Each part of the path can hold only letters, digits and
  `_`, so a request cannot leave the source directory.
- The web pages ask for the overview of a nested module.
- Build `app.js` again.

## Speed

Add `examples/csv_speed.zig` and `zig build csv-speed`, as for JSON and ZON. Record
the numbers before the change. Measure four texts: short fields, long fields,
fields with quotes, and a source with a small buffer. The new reader must not be
slower on any of them.

## Steps

Each step is one commit, with its changelog entry. A step is done when
`toolsx check` passes.

### Phase 1: the parts that `csv` and `env` need

- [x] 1. Add `stdx.syntax` with `Diagnostic`, `Place`, `Cursor` and `ByteSet`.
- [x] 2. Add `findAnyOf`, `takeRun` and `writeEscaped`.
- [x] 3. Add `csv-speed`, and record the numbers of the reader and the writer.

### Phase 2: move `csv` and `env`

A move and a change are in different commits, so that the review is easy.

- [ ] 4. In `toolsx`, show the overview of a nested module.
- [ ] 5. Add `stdx.grammars`. Move `csv` with no change of code. Change
      `src/stdx.zig`, `README.md` and the doc comments that name `stdx.csv`.
- [ ] 6. Write the new `csv.Reader` on `stdx.syntax`, and use `writeEscaped` in
      `csv.Writer`. The differential test and the speed gate pass.
- [ ] 7. Move `env` with no change of code.
- [ ] 8. Write the new `env.Entries` on `stdx.syntax`. The differential test passes.
- [ ] 9. Add `env.write`.
- [ ] 10. Fix the other bugs of `csv` in `docs/ideas.md`, one commit each.

### Phase 3: lexer and parser

- [ ] 11. Add `Lexer` and `TokenList`.
- [ ] 12. Add `Parser`.
- [ ] 13. Add `grammars.ini`, which reads and writes.

### Phase 4: XML

- [ ] 14. Add `Tree`.
- [ ] 15. Add `xml.Reader`.
- [ ] 16. Add `xml.Writer`.
- [ ] 17. Add `xml.Document`, with `write`.

### Phase 5: SVG

- [ ] 18. Add the value types with `parse` and `format`, and `PathData`.
- [ ] 19. Add `svg.Document`.
- [ ] 20. Add `svg.Writer`.

### Phase 6

- [ ] 21. Add `csv.Reader.columns` and `csv.Writer.writeColumns`.

The API of `stdx.syntax` is not stable until step 17 is complete. CSV, INI and XML
are very different, so the three of them test it.

## Risks

| Risk                                    | What to do                                 |
| --------------------------------------- | ------------------------------------------ |
| The shared parts make `csv` slower      | The speed gate of step 6                   |
| The new reader reads a text differently | The differential tests                     |
| The core fits only the first formats    | Keep it unstable until XML works           |
| `toolsx docs` does not show `csv.md`    | Step 4 comes before the move               |
| The scope grows                         | Add a grammar only when a program needs it |

## Sources

| Source                                                           | Idea to take                                |
| ---------------------------------------------------------------- | ------------------------------------------- |
| [lexy](https://github.com/foonathan/lexy) (BSL-1.0)              | Explicit lookahead and good errors          |
| [parser-toolkit](https://github.com/ikskuh/parser-toolkit) (MIT) | A tokenizer apart from the parser core      |
| [re2c](https://github.com/skvadrik/re2c) (check its licence)     | Rules become direct branches, at `comptime` |
| [participle](https://github.com/alecthomas/participle) (MIT)     | A grammar on the fields of a struct, later  |
| [nom](https://github.com/rust-bakery/nom) (MIT)                  | Small parts that work on slices             |
| [XML 1.0](https://www.w3.org/TR/xml/)                            | The rules of XML                            |
| [SVG path data](https://www.w3.org/TR/SVG11/paths.html#PathData) | The grammar of the `d` attribute            |

Take ideas, and write new code. If you copy code or a table, check its licence
first and record it in [THIRD_PARTY.md](../THIRD_PARTY.md).
