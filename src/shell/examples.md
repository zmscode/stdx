# Examples of stdx.shell

Each block is a complete test. `zig build test` compiles and runs it.

## Run a command that a person wrote

Split the line without a shell, then show it again.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

test "run a command that a person wrote" {
    if (comptime builtin.os.tag == .windows) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    const dialect = stdx.shell.Dialect.fromPath("/bin/zsh") orelse .posix;

    var words = try stdx.shell.split(gpa, dialect, "echo 'my photo.png'");
    defer words.deinit(gpa);
    var result = try stdx.os.run(gpa, std.testing.io, words.items, .{});
    defer result.deinit(gpa);
    try std.testing.expectEqualStrings("my photo.png\n", result.stdout);

    // Show the command again, safe to paste.
    var buffer: [64]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try stdx.shell.writeCommand(.posix, &out, words.items);
    try std.testing.expectEqualStrings("echo 'my photo.png'", out.buffered());
}
```

## Print lines that set the variables of a shell

A person runs the lines with `eval` or `source`.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "print lines for a fish shell" {
    var buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);

    try stdx.shell.writeExport(.fish, &out, "EDITOR", "zed --wait");
    try stdx.shell.writeList(.fish, &out, "MANPATH", &.{ "/opt/man", "/usr/share/man" });
    try stdx.shell.writeUnset(.fish, &out, "VIRTUAL_ENV");

    try std.testing.expectEqualStrings(
        \\set -gx EDITOR 'zed --wait'
        \\set -gx --path MANPATH '/opt/man' '/usr/share/man'
        \\set -e VIRTUAL_ENV
        \\
    , out.buffered());
}
```

## Put values in a text

`expand` asks your function for the value of each name.

```zig
const std = @import("std");
const stdx = @import("stdx");

fn lookup(map: *const std.process.Environ.Map, name: []const u8) ?[]const u8 {
    return map.get(name);
}

test "put values in a text" {
    var map: std.process.Environ.Map = .init(std.testing.allocator);
    defer map.deinit();
    try map.put("HOME", "/home/ada");

    var buffer: [64]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    const variables: *const std.process.Environ.Map = &map;
    try stdx.shell.expand(&out, "${HOME}/notes $UNKNOWN", variables, lookup);

    // A name with no value stays as it is.
    try std.testing.expectEqualStrings("/home/ada/notes $UNKNOWN", out.buffered());
}
```
