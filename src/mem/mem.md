# mem

Status: `lines`, `findWord` and `findLastNonZero` exist. The others are ideas.

`stdx.mem` is for operations on slices and bytes that `std.mem` does not have.

## Rules

- Use the names and the argument order of `std.mem`: `comptime T` first, then
  the slices.
- Allocate nothing. Return slices into the input, or write into a buffer that
  the caller owns.
- Do not wrap `std` only to make a name shorter.
- Give an iterator `next`, `peek` and `rest`.
- Use an `enum`, not a `bool`, when a call has a choice.
- Put a test beside each function.

## Candidates

"Origin" says where the idea came from.

| Function | What it does | Origin | Order |
| --- | --- | --- | --- |
| `lines` (done) | Iterates lines, with number and offset | new | 1 |
| `commonPrefixLen` | Counts the equal items at the start | new | 2 |
| `overlaps` | Tells if two slices share memory | new | 2 |
| `dedupAdjacent` | Removes adjacent equal items in place | new | 2 |
| `findWord` (done), `tokenizeWords` | Matches whole words only | baskingspot | 3 |
| `findLastNonZero` (done) | Finds the last byte that is not zero | baskingspot | 3 |

### `lines`

```zig
pub const Line = struct {
    text: []const u8, // without the line ending
    number: usize, // the first line is 1
    offset: usize, // index of the first byte in the input
};

pub fn lines(buffer: []const u8) LineIterator;
```

```zig
var it = stdx.mem.lines("name\r\n\nada\n");
while (it.next()) |line| {
    std.debug.print("{d} at {d}: [{s}]\n", .{ line.number, line.offset, line.text });
}
// 1 at 0: [name]
// 2 at 6: []
// 3 at 7: [ada]
```

Why: `std.mem.splitScalar(u8, text, '\n')` keeps the `\r`, gives one more
empty item after a final newline, and does not count.

| Input | Lines |
| --- | --- |
| `""` | none |
| `"a"` | `a` |
| `"a\n"` | `a` |
| `"a\n\n"` | `a`, empty |
| `"a\r\nb"` | `a`, `b` |
| `"a\r"` | `a\r` (a `\r` without `\n` is text) |

For one offset and no loop, `std.zig.findLineColumn` exists.

### `commonPrefixLen`

```zig
pub fn commonPrefixLen(comptime T: type, a: []const T, b: []const T) usize;
```

```zig
const shared = stdx.mem.commonPrefixLen(u8, "zig-out", "zig-cache"); // 4

// With `std`, equal slices and a short slice need their own case:
const same = std.mem.findDiff(u8, a, b) orelse a.len;
```

The result is never more than the shorter length.

### `overlaps`

```zig
pub fn overlaps(comptime T: type, a: []const T, b: []const T) bool;
```

```zig
fn upper(out: []u8, text: []const u8) []u8 {
    stdx.debug.assert(!stdx.mem.overlaps(u8, out, text), "out overlaps text", .{});
    return std.ascii.upperString(out, text);
}
```

- An empty slice overlaps nothing.
- Two slices that only touch do not overlap.
- `@memcpy` already checks this in safe modes. Use `overlaps` for code that
  writes item by item.

### `dedupAdjacent`

```zig
pub fn dedupAdjacent(comptime T: type, items: []T) []T;
```

```zig
var ids = [_]u32{ 1, 1, 2, 2, 2, 3, 1 };
const unique = stdx.mem.dedupAdjacent(u32, &ids); // { 1, 2, 3, 1 }
```

- The result is a prefix of `items`. Do not read the items after it.
- Sort first to remove all duplicates.
- `std.mem.collapseRepeats` does this for only one value that you name.

### `findWord` and `tokenizeWords`

```zig
pub fn findWord(
    haystack: []const u8,
    needle: []const u8,
    comptime is_word: fn (byte: u8) bool,
) ?usize;

pub fn tokenizeWords(comptime is_word: fn (byte: u8) bool, buffer: []const u8) WordIterator(is_word);
```

```zig
fn isName(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

const at = stdx.mem.findWord("source_env x source", "source", isName); // 13

var words = stdx.mem.tokenizeWords(isName, "a_b | c");
// words.next(): "a_b", then "c", then null
```

The caller says which bytes are part of a word, because each format has its own
rule. An empty `needle` gives `null`.

### `findLastNonZero`

```zig
pub fn findLastNonZero(bytes: []const u8) ?usize;
```

```zig
const block = [_]u8{ 'h', 'i', 0, 0, 0, 0 };
const last = stdx.mem.findLastNonZero(&block); // 1
```

Use it to find where the data ends in a zero-padded block.

`std.mem.findLastNone` gives the same result, one byte at a time. Measured once
on an Apple Silicon Mac, ReleaseFast, with one non-zero byte at the start:

| Block | `findLastNonZero` | `std.mem.findLastNone` |
| --- | --- | --- |
| 64 bytes | 33 GB/s | 4 GB/s |
| 4 KB | 62 GB/s | 4 GB/s |
| 64 KB | 71 GB/s | 5 GB/s |

baskingspot calls it `lastIndexOfNonZero`, and theirs asserts that the input is
not empty.

## Later

- **SIMD `findScalarLast` and `findAny`.** baskingspot has versions with the same
  results as `std.mem`. Their one advantage is speed, so measure first. Each needs
  a test that compares it with `std`.

## Not planned

| Idea | Why not |
| --- | --- |
| A splitter with a keep or skip choice | `splitScalar` keeps empty items and `tokenizeScalar` skips them. For a choice at run time, use `if (part.len == 0 and empty == .skip) continue;` |
| `eql` and other `u8` short forms | They only rename `std.mem` |
| A fixed array with `secureZero` (baskingspot `mem.Array`) | `std.crypto.secureZero` works on any array |
| Constant-time compare | It is security code, not a slice helper. baskingspot puts it in `ct` |

## Tests

- A table of cases for each function: empty input, one item, and both ends.
- A fuzz test that compares each function with a simple model.
- For SIMD code, inputs longer than one vector and a remainder.

## Open questions

- Which of these does a real project need? The
  [report](../../stdx-report.md) says that "two real users" is more important
  than its tables.
- Should `lines` also accept a `*std.Io.Reader`? A reader has
  `takeDelimiter`, so the first version takes a slice only.

## Sources

- [baskingspot/stdx](https://github.com/baskingspot/stdx), `src/mem.zig`, commit
  `73c3634`. MIT, copyright (c) 2026 Matt Robenolt. If you copy code from it,
  keep that notice.
- The local `zig-patterns` pages on iterators, strings and API signatures.
