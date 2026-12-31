# stdx.Io

Writers and terminals that `std.Io` does not have.

## When to use it

- You collect output in memory, and another program controls how much there is.
- You want styles, links or the clipboard of a terminal.
- You want the size of the terminal window.

## What is in it

### Writers

- [`BoundedWriter`](BoundedWriter.zig): a writer that grows up to `size_max`
  bytes.

### Terminals

- [`Terminal`](Terminal/terminal.zig): styles, hyperlinks, the clipboard and the
  window size. See [terminal.md](Terminal/terminal.md).

## Example

```zig
// A request handler collects a reply, which can have at most 1 MiB.
var reply: stdx.Io.BoundedWriter = .init(gpa, try .of(1, .mib));
defer reply.deinit();

for (names) |name| {
    // A full writer gives `error.LimitExceeded`, and keeps only whole lines.
    try reply.print("{s}\n", .{name});
}
send(reply.written());
```

## Design

`BoundedWriter` never makes its buffer longer than `size_max`. Thus a write that
fits in the buffer needs no check of the limit. A write that does not fit adds
nothing.

`print`, `writeAll` and `writeByte` of `BoundedWriter` return the cause of a
failure. Code that takes a `*std.Io.Writer` uses the `writer` field. `std` permits
only `error.WriteFailed` there, so the `err` field holds the cause.

## Limits

- Through the `writer` field, one call of `print` can be more than one write. Thus
  it can leave a part of its text. The `print` of `BoundedWriter` does not.
- A reader that streams into a full writer can return `error.WriteFailed` before
  it finds its own end.
- There is no bounded reader. `std.Io.Reader.limited` does that work.
