# Examples of stdx.fmt

Each block is a complete program. `zig build test` compiles it.

## Read the settings of a server

The names and texts can come from a command line or a file.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Server = struct {
    port: u16 = 80,
    timeout: std.Io.Duration = .fromSeconds(30),
    limit: stdx.mem.ByteSize = .{ .bytes = 0 },
    bind: ?std.Io.net.IpAddress = null,
};

// `parseValue` selects the parser from the type of the setting.
fn set(server: *Server, name: []const u8, text: []const u8) !void {
    if (std.mem.eql(u8, name, "port")) {
        server.port = try stdx.fmt.parseValue(u16, text);
    } else if (std.mem.eql(u8, name, "timeout")) {
        server.timeout = try stdx.fmt.parseValue(std.Io.Duration, text);
    } else if (std.mem.eql(u8, name, "limit")) {
        server.limit = try stdx.fmt.parseValue(stdx.mem.ByteSize, text);
    } else if (std.mem.eql(u8, name, "bind")) {
        server.bind = try stdx.fmt.parseValue(std.Io.net.IpAddress, text);
    } else return error.UnknownSetting;
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    // Each argument is `name=value`.
    const settings: []const [:0]const u8 = if (arguments.len > 1)
        arguments[1..]
    else
        &.{ "port=8080", "timeout=1m30s", "limit=1.5GiB", "bind=[::1]:443" };

    var server: Server = .{};
    for (settings) |setting| {
        const name, const text = std.mem.cutScalar(u8, setting, '=') orelse return error.MissingValue;
        try set(&server, name, text);
    }

    std.debug.print("port {d}, timeout {d} s, limit {d} bytes\n", .{
        server.port,
        server.timeout.toSeconds(),
        server.limit.bytes,
    });
    if (server.bind) |address| std.debug.print("bind {f}\n", .{address});
}
```

## Refuse forms that a person did not mean

Each wrong form gives an error, so the program can say what is wrong.

```zig
const std = @import("std");
const stdx = @import("stdx");

fn check(comptime T: type, text: []const u8) void {
    if (stdx.fmt.parseValue(T, text)) |_| {
        std.debug.print("'{s}' is correct\n", .{text});
    } else |err| {
        std.debug.print("'{s}' is wrong: {s}\n", .{ text, @errorName(err) });
    }
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    // The arguments are port numbers to check.
    if (arguments.len > 1) {
        for (arguments[1..]) |text| check(u16, text);
        return;
    }

    check(u16, "8_080");
    check(u16, "70000");
    check(f64, "nan");
    check(std.Io.Duration, "30");
    check(stdx.mem.ByteSize, "64");
    // Capital letters are loose, so the caller asks for them.
    std.debug.print("strict: {any}\n", .{stdx.fmt.parseBool("TrUe", .{})});
    std.debug.print("loose: {any}\n", .{stdx.fmt.parseBool("TrUe", .{ .ignore_case = true })});
}
```
