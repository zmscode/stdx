# Examples of stdx.fmt

Each block is a complete test. `zig build test` compiles and runs it.

## Read the settings of a server

The names and texts can come from a command line or a file.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "read the settings of a server" {
    const settings = [_][2][]const u8{
        .{ "port", "8080" },
        .{ "timeout", "1m30s" },
        .{ "limit", "1.5GiB" },
        .{ "bind", "[::1]:443" },
    };

    var port: u16 = 80;
    var timeout: std.Io.Duration = .fromSeconds(30);
    var limit: stdx.mem.ByteSize = .{ .bytes = 0 };
    var bind: ?std.Io.net.IpAddress = null;

    for (settings) |setting| {
        const name, const text = setting;
        // `parseValue` selects the parser from the type of the setting.
        if (std.mem.eql(u8, name, "port")) port = try stdx.fmt.parseValue(u16, text);
        if (std.mem.eql(u8, name, "timeout")) timeout = try stdx.fmt.parseValue(std.Io.Duration, text);
        if (std.mem.eql(u8, name, "limit")) limit = try stdx.fmt.parseValue(stdx.mem.ByteSize, text);
        if (std.mem.eql(u8, name, "bind")) bind = try stdx.fmt.parseValue(std.Io.net.IpAddress, text);
    }

    try std.testing.expectEqual(8080, port);
    try std.testing.expectEqual(90 * std.time.ns_per_s, timeout.nanoseconds);
    try std.testing.expectEqual(3 << 29, limit.bytes);
    try std.testing.expectEqual(443, bind.?.getPort());
}
```

## Refuse forms that a person did not mean

Each wrong form gives an error, so the program can say what is wrong.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "refuse forms that a person did not mean" {
    try std.testing.expectError(error.InvalidCharacter, stdx.fmt.parseDecimal(u16, "8_080"));
    try std.testing.expectError(error.Overflow, stdx.fmt.parseDecimal(u16, "70000"));
    try std.testing.expectError(error.InvalidCharacter, stdx.fmt.parseFloat(f64, "nan"));
    try std.testing.expectError(error.InvalidCharacter, stdx.fmt.parseDuration("30"));
    try std.testing.expectError(error.InvalidCharacter, stdx.fmt.parseByteSize("64"));
    // Capital letters are loose, so the caller asks for them.
    try std.testing.expectError(error.InvalidCharacter, stdx.fmt.parseBool("TrUe", .{}));
    try std.testing.expect(try stdx.fmt.parseBool("TrUe", .{ .ignore_case = true }));
}
```
