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
var reply: stdx.Io.BoundedWriter = .init(gpa, 1024 * 1024);
defer reply.deinit();

for (names) |name| {
    reply.writer.print("{s}\n", .{name}) catch |err| {
        // `failure` tells a full writer from a system with no memory.
        if (reply.failure == .limit_exceeded) return error.ReplyTooLong;
        return err;
    };
}
send(reply.written());
```

## Design

`BoundedWriter` never makes its buffer longer than `size_max`. Thus a write that
fits in the buffer needs no check of the limit. A write that does not fit adds
nothing.

`std.Io.Writer.Error` has one name, so the `failure` field holds the cause.

## Limits

- One call of `print` can be more than one write. Thus a `print` that fails can
  leave a part of its text.
- A reader that streams into a full writer can return `error.WriteFailed` before
  it finds its own end.
- There is no bounded reader. `std.Io.Reader.limited` does that work.
