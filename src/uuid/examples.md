# Examples of stdx.uuid

Each block is a complete test. `zig build test` compiles and runs it.

## Check an ID from a request

An API receives an order ID as text. It must be a version 7 ID.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "check an ID from a request" {
    const text = "017f22e2-79b0-7cc3-98c4-dc0c0c07398f";
    const id = try stdx.Uuid.parse(text);
    try std.testing.expectEqual(.v7, id.version());
    // The ID holds the creation time, in milliseconds.
    try std.testing.expectEqual(1_645_557_742_000, id.unixMs().?);
}
```
