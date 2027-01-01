const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;
const diff = terminal.diff;
const DiffView = terminal.DiffView;

/// A terminal that writes to `buffer`.
const Fixed = struct {
    buffer: [4096]u8 = undefined,
    writer: std.Io.Writer = undefined,

    fn start(fixed: *Fixed, mode: std.Io.Terminal.Mode) std.Io.Terminal {
        fixed.writer = .fixed(&fixed.buffer);

        return .{ .writer = &fixed.writer, .mode = mode };
    }

    fn expect(fixed: *Fixed, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, fixed.writer.buffered());
    }

    fn expectScreen(fixed: *Fixed, screen: *const terminal.Screen, expected: []const u8) !void {
        _ = fixed.start(.no_color);
        try screen.writeText(&fixed.writer);
        try fixed.expect(expected);
    }
};

const old_source = "fn f(a: u32) bool {\n    if (a < 10) {\n        return true;\n    }\n    return false;\n}\n";
const new_source = "fn f(a: u32) bool {\n    if (a <= 10) {\n        return true;\n    }\n    return false;\n}\n";

/// Writes each line as its mark, its numbers and its text.
fn expectLines(lines: []const diff.Line, expected: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    for (lines) |line| {
        const mark: u8 = switch (line.kind) {
            .same => ' ',
            .removed => '-',
            .added => '+',
            .header => '@',
        };
        try out.print("{c}{d},{d} {s};", .{ mark, line.old, line.new, line.text });
    }
    try testing.expectEqualStrings(expected, out.buffered());
}

fn expectCompute(old: []const u8, new: []const u8, expected: []const u8) !void {
    const lines = try diff.compute(testing.allocator, old, new);
    defer testing.allocator.free(lines);
    try expectLines(lines, expected);
}

test "compute finds the least changes, removed lines first" {
    try expectCompute("a\nb\nc\n", "a\nB\nc\n", " 1,1 a;-2,0 b;+0,2 B; 3,3 c;");
    try expectCompute("a\nb\nc\nd", "b\nc\nx\nd", "-1,0 a; 2,1 b; 3,2 c;+0,3 x; 4,4 d;");
    try expectCompute("a\nb\n", "x\ny\n", "-1,0 a;-2,0 b;+0,1 x;+0,2 y;");
    try expectCompute("", "a", "+0,1 a;");
    try expectCompute("a", "", "-1,0 a;");
    try expectCompute("", "", "");
    try expectCompute("a\r\n", "a\n", " 1,1 a;");
}

test "compute with too many changes still gives a correct diff" {
    var old: std.ArrayList(u8) = .empty;
    defer old.deinit(testing.allocator);
    var new: std.ArrayList(u8) = .empty;
    defer new.deinit(testing.allocator);
    for (0..diff.edits_max) |_| {
        try old.appendSlice(testing.allocator, "a\n");
        try new.appendSlice(testing.allocator, "b\n");
    }
    const lines = try diff.compute(testing.allocator, old.items, new.items);
    defer testing.allocator.free(lines);
    const stats = diff.countChanges(lines);
    try testing.expectEqual(diff.edits_max, stats.added);
    try testing.expectEqual(diff.edits_max, stats.removed);
}

test "compute refuses a text with too many lines" {
    const text = try testing.allocator.alloc(u8, diff.lines_max + 1);
    defer testing.allocator.free(text);
    @memset(text, '\n');
    try testing.expectError(error.TooLarge, diff.compute(testing.allocator, text, ""));
    try testing.expectError(error.TooLarge, diff.parseUnified(testing.allocator, text));
}

test "parseUnified reads hunks and headers" {
    const patch = "--- a/x\n+++ b/x\n@@ -3,2 +3,2 @@ fn\n a\n-b\n+c\n\\ No newline at end of file\n@@ bad\n";
    const lines = try diff.parseUnified(testing.allocator, patch);
    defer testing.allocator.free(lines);

    try expectLines(lines, "@0,0 --- a/x;@0,0 +++ b/x;@0,0 @@ -3,2 +3,2 @@ fn; 3,3 a;-4,0 b;+0,4 c;@0,0 @@ bad;");
}

test "changedWords marks the changed operator" {
    const changes = diff.changedWords("if (a < b)", "if (a <= b)");
    try testing.expectEqualSlices(terminal.diff.Range, &.{.{ .start = 6, .end = 7 }}, changes.old());
    try testing.expectEqualSlices(terminal.diff.Range, &.{.{ .start = 6, .end = 8 }}, changes.new());
    const other = diff.changedWords("one two", "three four five");
    try testing.expectEqual(0, other.old().len);
    try testing.expectEqual(0, other.new().len);
}

test "a mutant prints well without colour" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try DiffView.writeTexts(testing.allocator, out, old_source, new_source, .{ .title = "src/f.zig", .context = 1 });

    try fixed.expect(
        \\src/f.zig  +1 -1
        \\1 1 │   fn f(a: u32) bool {
        \\2   │ -     if (a < 10) {
        \\                  ^
        \\  2 │ +     if (a <= 10) {
        \\                  ^^
        \\3 3 │           return true;
        \\      ⋯ 3 unchanged lines
        \\
    );
}

test "two sides, in ASCII" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);

    try DiffView.writeTexts(testing.allocator, out, "a\nsame\n", "same\nnew\n", .{ .layout = .split, .width = 31, .is_ascii = true, .carets = .never });

    try fixed.expect(
        \\1 - a          |               
        \\2   same       | 1   same
        \\               | 2 + new       
        \\
    );
}

test "a diff colours the changed words" {
    var fixed: Fixed = .{};
    const out = fixed.start(.escape_codes);

    try DiffView.writeTexts(testing.allocator, out, "x = 1", "x = 2", .{ .line_numbers = false });

    try fixed.expect("\x1b[0;48;2;72;24;34m- \x1b[0m\x1b[0;48;2;72;24;34mx = \x1b[0m\x1b[0;1;4;48;2;150;44;60m1\x1b[0m\n" ++
        "\x1b[0;48;2;22;60;38m+ \x1b[0m\x1b[0;48;2;22;60;38mx = \x1b[0m\x1b[0;1;4;48;2;36;128;70m2\x1b[0m\n");
}

test "a narrow width and odd text do not fail" {
    var fixed: Fixed = .{};
    const out = fixed.start(.no_color);
    for ([_]u16{ 0, 1, 2, 5, 24 }) |width| {
        for ([_]DiffView.Layout{ .unified, .split, .auto }) |layout| {
            _ = fixed.start(.no_color);
            try DiffView.writeTexts(testing.allocator, out, "\t世界 \x1b[2J\xff", "\t世界界 \x07", .{ .width = width, .layout = layout, .title = "t", .carets = .always, .theme = .tinted, .language = .zig });
            try testing.expect(std.mem.findScalar(u8, fixed.writer.buffered(), 0x1b) == null);
            try testing.expect(std.mem.findScalar(u8, fixed.writer.buffered(), 0x07) == null);
        }
    }
}

test "DiffView.write takes a region and a unified diff" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 20 });
    defer screen.deinit(testing.allocator);
    const lines = try diff.parseUnified(testing.allocator, "@@ -1 +1 @@\n-a\n+b\n");
    defer testing.allocator.free(lines);

    try DiffView.write(screen.area(), lines, .{});

    var text: Fixed = .{};
    try text.expectScreen(&screen, "@@ -1 +1 @@\n1   │ - a\n  1 │ + b\n\n");
}

test "DiffView folds, jumps to a change and scrolls" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 24 });
    defer screen.deinit(testing.allocator);
    const old = "1\n2\n3\n4\n5\n6\n7\n8\n9\n";
    const new = "1\nX\n3\n4\n5\n6\n7\nY\n9\n";
    const lines = try diff.compute(testing.allocator, old, new);
    defer testing.allocator.free(lines);
    var view: DiffView = .{};
    var text: Fixed = .{};

    view.draw(screen.area(), lines, .{ .context = 1 });
    try text.expectScreen(&screen,
        \\1 1 │   1              ┃
        \\2   │ - 2              ┃
        \\  2 │ + X              │
        \\3 3 │   3              │
        \\
    );
    try testing.expect(view.handle(.{ .key = .char('n') }));
    screen.clear();
    view.draw(screen.area(), lines, .{ .context = 1 });
    try testing.expectEqual(1, view.change);
    try text.expectScreen(&screen,
        \\7 7 │   7              │
        \\8   │ - 8              │
        \\  8 │ + Y              ┃
        \\9 9 │   9              ┃
        \\
    );
    try testing.expect(view.handle(.{ .key = .char('p') }));
    try testing.expect(view.handle(.{ .key = .char('f') }));
    try testing.expect(!view.is_folded);
    try testing.expect(view.handle(.{ .key = .down }));
    try testing.expect(!view.handle(.{ .key = .char('x') }));
    screen.clear();
    view.draw(screen.area(), lines, .{ .title = "t", .layout = .split });
    try testing.expectEqual(0, view.change);
}
