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

## Make database keys and send them as JSON

A service makes keys that sort by time, and writes a record as JSON.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Order = struct { id: stdx.Uuid, total: u32 };

test "make database keys and send them as JSON" {
    const gpa = std.testing.allocator;
    // A test gives the times and the bytes, so each run makes the same keys.
    const first: stdx.Uuid = .v7(1_000_000_000, @splat(0xff));
    const second: stdx.Uuid = .v7(2_000_000_000, @splat(0));
    try std.testing.expectEqual(.lt, first.order(second));

    // A program asks the system for them.
    const live = try stdx.Uuid.generateV7(std.testing.io);
    try std.testing.expectEqual(.lt, second.order(live));

    // The database stores the key as a number.
    try std.testing.expect(stdx.Uuid.fromInt(live.toInt()).eql(live));

    const json = try std.json.Stringify.valueAlloc(gpa, Order{ .id = first, .total = 5 }, .{});
    defer gpa.free(json);
    const parsed = try std.json.parseFromSlice(Order, gpa, json, .{});
    defer parsed.deinit();
    try std.testing.expect(parsed.value.id.eql(first));
}
```
