# Examples of stdx.syntax

Each block is a complete test. `zig build test` compiles and runs it.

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

test "read a line, and find an error" {
    var diagnostic: stdx.syntax.Diagnostic = .{};
    try std.testing.expectEqual(8080, try readPort("port=8080", &diagnostic));

    try std.testing.expectError(error.InvalidValue, readPort("port=80a", &diagnostic));
    // The place is the first byte that is not a digit. A column starts at 1.
    try std.testing.expectEqual(8, diagnostic.place.column);
    try std.testing.expectEqualStrings("a number", diagnostic.expected);
}
```

## Read the lines of a list

Skip blanks and comments, and collect each name.

```zig
const std = @import("std");
const stdx = @import("stdx");
const ByteSet = stdx.syntax.ByteSet;

test "read the lines of a list" {
    const letters: ByteSet = ByteSet.range('a', 'z').join(.init("_"));
    var cursor: stdx.syntax.Cursor = .{ .text = "# tools\n  zig\n  git\n" };
    var count: usize = 0;

    while (!cursor.isAtEnd()) {
        _ = cursor.takeWhile(.init(" \n"));
        if (cursor.eat('#')) {
            _ = cursor.takeUntil("\n");
            continue;
        }
        if (cursor.takeWhile(letters).len > 0) count += 1;
    }

    try std.testing.expectEqual(2, count);
}
```
