# Examples of stdx.shell

Each block is a complete program. `zig build test` compiles it.

## Run a command that a person wrote

Split the line without a shell, then show it again.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    if (comptime builtin.os.tag == .windows) return error.UnsupportedSystem;

    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const line = if (arguments.len > 1) arguments[1] else "echo 'my photo.png'";
    const dialect = stdx.shell.Dialect.fromPath("/bin/zsh") orelse .posix;

    var words = try stdx.shell.split(init.gpa, dialect, line);
    defer words.deinit(init.gpa);
    if (words.items.len == 0) return error.NoCommand;

    // Show the command again, safe to paste.
    var buffer: [256]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try out.interface.writeAll("$ ");
    try stdx.shell.writeCommand(.posix, &out.interface, words.items);
    try out.interface.writeByte('\n');

    var result = try stdx.os.run(init.gpa, init.io, words.items, .{});
    defer result.deinit(init.gpa);
    try out.interface.writeAll(result.stdout);
    try out.interface.flush();
}
```

## Print lines that set the variables of a shell

A person runs the lines with `eval` or `source`.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    var buffer: [256]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);

    try stdx.shell.writeExport(.fish, &out.interface, "EDITOR", "zed --wait");
    try stdx.shell.writeList(.fish, &out.interface, "MANPATH", &.{ "/opt/man", "/usr/share/man" });
    try stdx.shell.writeUnset(.fish, &out.interface, "VIRTUAL_ENV");
    try out.interface.flush();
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

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const text = if (arguments.len > 1) arguments[1] else "${HOME}/notes $UNKNOWN";

    var buffer: [256]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const variables: *const std.process.Environ.Map = init.environ_map;
    // A name with no value stays as it is.
    try stdx.shell.expand(&out.interface, text, variables, lookup);
    try out.interface.writeByte('\n');
    try out.interface.flush();
}
```
