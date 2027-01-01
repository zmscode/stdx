# Examples of stdx.env

Each block is a complete test. `zig build test` compiles and runs it.

## Load the settings of a program

The environment wins over the `.env` file.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Settings = struct { database_url: []const u8, port: u16 = 8080, debug: bool = false };

test "load the settings of a program" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = ".env", .data = "DATABASE_URL=db://local\nPORT=80\n" });

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    try environ.put("PORT", "9000");

    var diagnostic: stdx.env.Diagnostic = .{};
    const settings = try stdx.env.load(Settings, arena.allocator(), io, &environ, .{
        .file = ".env",
        .dir = tmp.dir,
        .diagnostic = &diagnostic,
    });

    try std.testing.expectEqualStrings("db://local", settings.database_url);
    try std.testing.expectEqual(9000, settings.port);
    try std.testing.expectEqual(false, settings.debug);
}
```

## Tell the user where a value is wrong

The diagnostic has the name and the line, but never the value.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "find a wrong value" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = ".env", .data = "# Server\nPORT=high\n" });

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();

    var diagnostic: stdx.env.Diagnostic = .{};
    const result = stdx.env.load(struct { port: u16 }, arena.allocator(), io, &environ, .{
        .file = ".env",
        .dir = tmp.dir,
        .diagnostic = &diagnostic,
    });

    try std.testing.expectError(error.InvalidValue, result);
    try std.testing.expectEqualStrings("PORT", diagnostic.name);
    try std.testing.expectEqual(2, diagnostic.line);
}
```
