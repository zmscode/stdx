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

## Write and read a list of fields

A field cannot hold `|` as it is, so the writer replaces it. The reader takes one
run at a time from a stream.

```zig
const std = @import("std");
const stdx = @import("stdx");

const escapes: []const stdx.syntax.Escape = &.{
    .{ .byte = '|', .text = "\\p" },
    .{ .byte = '\\', .text = "\\\\" },
};

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());

    // Each argument is one field of the line.
    var line: std.Io.Writer.Allocating = .init(init.arena.allocator());
    for (arguments[1..]) |argument| {
        try stdx.syntax.writeEscaped(&line.writer, argument, escapes);
        try line.writer.writeByte('|');
    }

    var source: std.Io.Reader = .fixed(line.written());
    var field: [256]u8 = undefined;
    var len: usize = 0;
    // Each run ends at a `|`. The end of the source gives `null`.
    while (try stdx.syntax.takeRun(&source, 1, .{'|'}, &field, &len)) |_| {
        std.debug.print("field: {s}\n", .{field[0..len]});
        len = 0;
    }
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

    const letters: ByteSet = comptime ByteSet.range('a', 'z').join(.init("_"));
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

## Make tokens from a table of rules

Each rule takes bytes in one mode. A rule with no kind skips them.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Kind = enum { number, plus };
const Mode = enum { sum };
const digits: stdx.syntax.ByteSet = .range('0', '9');

const Lexer = stdx.syntax.Lexer(Kind, Mode, &.{
    .{ .mode = .sum, .match = .{ .run = .{ .first = .init(" "), .rest = .init(" ") } }, .kind = null },
    .{ .mode = .sum, .match = .{ .run = .{ .first = digits, .rest = digits } }, .kind = .number },
    .{ .mode = .sum, .match = .{ .literal = "+" }, .kind = .plus },
});

pub fn main() !void {
    var lexer: Lexer = try .init("1 + 22 + 333", .sum);
    var total: u64 = 0;
    while (try lexer.next()) |token| {
        if (token.kind == .number) total += try std.fmt.parseInt(u64, lexer.slice(token), 10);
    }
    std.debug.print("{d}\n", .{total}); // 356
}
```

## Parse a grammar of your own

Your functions give the grammar. The parser gives the next token and records each
error.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Kind = enum { number, plus };
const Mode = enum { sum };
const digits: stdx.syntax.ByteSet = .range('0', '9');

const Lexer = stdx.syntax.Lexer(Kind, Mode, &.{
    .{ .mode = .sum, .match = .{ .run = .{ .first = .init(" "), .rest = .init(" ") } }, .kind = null },
    .{ .mode = .sum, .match = .{ .run = .{ .first = digits, .rest = digits } }, .kind = .number },
    .{ .mode = .sum, .match = .{ .literal = "+" }, .kind = .plus },
});
const Parser = stdx.syntax.Parser(Lexer);

fn sum(parser: *Parser) !u64 {
    var total: u64 = 0;
    while (true) {
        const token = try parser.expect(.number, "a number");
        total += try std.fmt.parseInt(u64, parser.lexer.slice(token), 10);
        if (try parser.accept(.plus) == null) return total;
    }
}

pub fn main() !void {
    var diagnostics: [4]stdx.syntax.Diagnostic = undefined;
    var parser: Parser = .init(try .init("1 + + 2", .sum), &diagnostics);

    _ = sum(&parser) catch {};
    for (parser.errors()) |found| {
        std.debug.print("column {d}: expected {s}\n", .{ found.place.column, found.expected });
    }
}
```

## Build a tree

`open` adds a node that gets the next nodes as its children, until `close`.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Kind = enum { list, item };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var tree: stdx.syntax.Tree(Kind) = .init("[ab]");
    defer tree.deinit(gpa);

    _ = try tree.open(gpa, .list, 0);
    _ = try tree.add(gpa, .item, 1, 1);
    _ = try tree.add(gpa, .item, 2, 1);
    tree.close(4);

    var children = tree.children(.root);
    while (children.next()) |child| std.debug.print("{s}\n", .{tree.slice(child)});
}
```
