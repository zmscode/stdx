const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");
const draw = terminal.draw;

const testing = std.testing;

/// Compares the screen with lines of text.
fn expectScreen(screen: *const terminal.Screen, expected: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
}

test "a histogram stands on an axis" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 6, .columns = 20 });
    defer screen.deinit(testing.allocator);
    var counts: [3]u64 = undefined;
    const bins = draw.bin(&.{ 1, 2, 2, 2, 3, 3 }, &counts, .{});
    try draw.writeHistogram(screen.area(), bins, .{ .width = 20, .height = 4 });
    try expectScreen(&screen,
        \\3 │     ████
        \\  │     ████ ▅▅▅▅
        \\1 │▂▂▂▂ ████ ████
        \\  │████ ████ ████
        \\  └───────────────
        \\   1.0  1.7  2.3
        \\
    );
}

test "a table with lines and stripes" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 5, .columns = 20 });
    defer screen.deinit(testing.allocator);
    var state: terminal.ListState = .{};
    draw.writeTable(screen.area(), &.{ &.{ "one", "1" }, &.{ "two", "2" } }, &state, .{
        .widths = &.{ .fill, .{ .fixed = 5 } },
        .header = &.{ "name", "size" },
        .gap = 3,
        .lines = .light,
        .stripe_style = .{ .background = .{ .basic = .blue } },
    });
    try expectScreen(&screen,
        \\name         │ size
        \\─────────────┼──────
        \\one          │ 1
        \\two          │ 2
        \\
        \\
    );
}

test "the pill switch and the stepper that fits its number" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 20 });
    defer screen.deinit(testing.allocator);
    var toggle: terminal.Toggle = .{ .is_on = true };
    toggle.draw(screen.area(), .{ .marks = .pill });
    var stepper: terminal.NumberStepper = .{ .value = 3, .min = 0, .max = 10 };
    stepper.draw(screen.area().row(1), .{});
    try expectScreen(&screen,
        \\  █ on
        \\[−] 3 [+]
        \\
    );
}
