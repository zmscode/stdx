# Examples of stdx.uuid

Each block is a complete program. `zig build test` compiles it.

## Check an ID from a request

An API receives an order ID as text. It must be a version 7 ID.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const text = if (arguments.len > 1) arguments[1] else "017f22e2-79b0-7cc3-98c4-dc0c0c07398f";

    const id = try stdx.Uuid.parse(text);
    if (id.version() != .v7) return error.WrongVersion;
    // The ID holds the creation time, in milliseconds.
    std.debug.print("order made at {d} ms\n", .{id.unixMs().?});
}
```
