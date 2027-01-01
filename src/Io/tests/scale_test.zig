//! Tests for large text: the cells, the codes and the query.

const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;

/// A screen with large text support, and the bytes of its last frame.
const Fixture = struct {
    screen: terminal.Screen,
    buffer: [4096]u8 = undefined,

    fn init(size: terminal.Size) !Fixture {
        var screen: terminal.Screen = try .init(testing.allocator, size);
        screen.text_scaling = true;

        return .{ .screen = screen };
    }

    fn deinit(fixture: *Fixture) void {
        fixture.screen.deinit(testing.allocator);
    }

    fn render(fixture: *Fixture) ![]const u8 {
        var out: std.Io.Writer = .fixed(&fixture.buffer);
        try fixture.screen.render(.{ .writer = &out, .mode = .escape_codes });

        return out.buffered();
    }

    fn expectText(fixture: *Fixture, expected: []const u8) !void {
        var buffer: [256]u8 = undefined;
        var out: std.Io.Writer = .fixed(&buffer);
        try fixture.screen.writeText(&out);
        try testing.expectEqualStrings(expected, out.buffered());
    }
};

fn count(haystack: []const u8, needle: []const u8) usize {
    return std.mem.count(u8, haystack, needle);
}

test "large text takes a block of cells, and only whole characters" {
    var fixture: Fixture = try .init(.{ .rows = 2, .columns = 9 });
    defer fixture.deinit();

    const end = fixture.screen.area().printScaled("AB世C", 2, .{});
    // The wide character needs 4 columns, which are left. `C` does not fit.
    try testing.expectEqual(8, end);
    try fixture.expectText("A B 世\n\n");
}

test "without support or room, large text has the usual size" {
    var fixture: Fixture = try .init(.{ .rows = 2, .columns = 8 });
    defer fixture.deinit();

    try testing.expectEqual(2, fixture.screen.area().printScaled("ab", 3, .{}));
    try fixture.expectText("ab\n\n");
    fixture.screen.clear();
    fixture.screen.text_scaling = false;
    try testing.expectEqual(2, fixture.screen.area().printScaled("ab", 2, .{}));
    try fixture.expectText("ab\n\n");
}

test "a write over a part of a large character removes all of it" {
    var fixture: Fixture = try .init(.{ .rows = 3, .columns = 6 });
    defer fixture.deinit();
    const area = fixture.screen.area();
    _ = area.printScaled("ABC", 2, .{});

    _ = area.printAt(.{ .row = 1, .column = 3 }, "x", .{});
    try fixture.expectText("A   C\n   x\n\n");
    for (fixture.screen.cells[2..4]) |cell| try testing.expectEqual(0, cell.scale.factor);

    // A large character over a wide one leaves no half of it.
    _ = area.printAt(.{ .row = 2, .column = 0 }, "世世", .{});
    _ = area.sub(.{ .row = 1, .column = 1 }, .{ .rows = 2, .columns = 2 }).printScaled("Z", 2, .{});
    try testing.expect(fixture.screen.cells[12].isSpace());
    try testing.expect(fixture.screen.cells[15].isSpace());
}

test "render writes a large character once, and erases it before its cells change" {
    var fixture: Fixture = try .init(.{ .rows = 3, .columns = 6 });
    defer fixture.deinit();
    const area = fixture.screen.area();

    _ = area.printScaled("A", 2, .{});
    const first = try fixture.render();
    try testing.expectEqual(1, count(first, "\x1b[2J"));
    try testing.expectEqual(1, count(first, "\x1b]66;s=2:w=1;A\x07"));

    fixture.screen.clear();
    _ = area.printScaled("A", 2, .{});
    try testing.expectEqualStrings("", try fixture.render());

    // Usual text where a lower row of the character was.
    fixture.screen.clear();
    _ = area.printAt(.{ .row = 1, .column = 1 }, "x", .{});
    const second = try fixture.render();
    const erase = std.mem.find(u8, second, "\x1b[1;1H ").?;
    try testing.expect(erase < std.mem.findScalar(u8, second, 'x').?);
    try testing.expectEqual(0, count(second, "\x1b]66"));

    // The same character again comes back whole.
    fixture.screen.clear();
    _ = area.printScaled("A", 2, .{});
    try testing.expectEqual(1, count(try fixture.render(), "\x1b]66;s=2:w=1;A\x07"));
}

test "a change below a large character writes it again" {
    var fixture: Fixture = try .init(.{ .rows = 2, .columns = 4 });
    defer fixture.deinit();
    const area = fixture.screen.area();
    _ = area.printScaled("A", 2, .{});
    _ = try fixture.render();

    // A new style on one cell of the block.
    fixture.screen.cells[5].background = 1 << 24;
    const out = try fixture.render();
    try testing.expectEqual(1, count(out, "\x1b]66;s=2:w=1;A\x07"));
}

test "the query finds the text size code" {
    var with: terminal.Capabilities = .{};
    _ = with.read("\x1b[?1;1R\x1b[?1;3R\x1b[?62c");
    try testing.expect(with.text_scaling);

    var without: terminal.Capabilities = .{};
    _ = without.read("\x1b[?1;1R\x1b[?1;1R\x1b[?62c");
    _ = without.read("\x1b[?1;1R\x1b[?1;1R\x1b[?62c");
    try testing.expect(!without.text_scaling);

    var bytes = "\x1b[?1;1R\x1b[?1;3Rq".*;
    try testing.expectEqual(1, terminal.Capabilities.keepTyped(&bytes));

    // A late report is not F3.
    var parser: terminal.Parser = .{};
    try testing.expect(parser.parse("\x1b[?1;3R").?.event.? == .unknown);
}
