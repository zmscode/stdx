# Examples of stdx.syntax

Each block is a complete program. `zig build test` compiles it.

## Read a setting, and report where it is wrong

The cursor reads the parts. The diagnostic keeps the place of the error.

```zig
const std = @import("std");
const stdx = @import("stdx");

const ByteSet = stdx.syntax.ByteSet;

/// Reads a line such as "port=8080".
fn readPort(line: []const u8, diagnostic: *stdx.syntax.Diagnostic) !u16 {
    var cursor: stdx.syntax.Cursor = .{ .text = line };
    // The key is each byte before the `=`.
    const key = cursor.takeUntil("=");
    if (!std.mem.eql(u8, key, "port") or !cursor.eat('=')) {
        diagnostic.* = .init(cursor.place(), "port=", "");
        return error.UnknownKey;
    }
    // The value is a run of digits, which must be the rest of the line.
    const digits = cursor.takeWhile(ByteSet.range('0', '9'));
    if (digits.len == 0 or !cursor.isAtEnd()) {
        diagnostic.* = .init(cursor.place(), "a number", "port");
        return error.InvalidValue;
    }
    return stdx.fmt.parseDecimal(u16, digits);
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const line = if (arguments.len > 1) arguments[1] else "port=80a";

    var diagnostic: stdx.syntax.Diagnostic = .{};
    const port = readPort(line, &diagnostic) catch |err| {
        // The place is the first byte that is wrong. A column starts at 1.
        std.debug.print("column {d}: expected {s} ({s})\n", .{
            diagnostic.place.column, diagnostic.expected, @errorName(err),
        });
        return;
    };
    std.debug.print("port {d}\n", .{port});
}
```

## Read the lines of a list

Skip blanks and comments, and print each name.

```zig
const std = @import("std");
const stdx = @import("stdx");

const ByteSet = stdx.syntax.ByteSet;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const text = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(1024 * 1024))
    else
        "# tools\n  zig\n  git\n";

    const letters: ByteSet = ByteSet.range('a', 'z').join(.init("_"));
    var cursor: stdx.syntax.Cursor = .{ .text = text };
    var count: usize = 0;

    while (!cursor.isAtEnd()) {
        _ = cursor.takeWhile(.init(" \n"));
        if (cursor.eat('#')) {
            _ = cursor.takeUntil("\n");
            continue;
        }
        const name = cursor.takeWhile(letters);
        if (name.len > 0) {
            std.debug.print("{s}\n", .{name});
            count += 1;
        } else if (!cursor.isAtEnd()) {
            // Any other byte would stop the loop from moving.
            return error.UnknownByte;
        }
    }

    std.debug.print("{d} names\n", .{count});
}
```
