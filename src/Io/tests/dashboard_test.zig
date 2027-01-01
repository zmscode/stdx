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

const Progress = terminal.Progress;

test "a progress tree shows each job with its bar and count" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 6, .columns = 40 });
    defer screen.deinit(testing.allocator);
    var nodes: [8]Progress.Node = undefined;
    var progress: Progress = .{ .nodes = &nodes };

    const build = progress.add("build", .{ .total = 4 });
    build.advance(1);
    const compile = build.add("compile", .{ .unit = "files" });
    compile.set(2);
    compile.setTotal(8);
    compile.add("parse\n", .{ .state = .done }).advance(3);
    build.add("link", .{ .state = .waiting }).advance(0);
    progress.add("fetch", .{ .total = 2 }).setState(.failed);

    try testing.expectEqual(5, progress.rowCount(.{}));
    try testing.expectEqual(5, progress.draw(screen.area(), 0, .{}));
    try expectScreen(&screen,
        \\⠋ build        ━━━━━──────────────── 1/4
        \\├─ ⠋ compile   ━━━╸─────────── 2/8 files
        \\│  └─ ✓ parse? 3
        \\└─ ◌ link
        \\✗ fetch        ───────────────────── 0/2
        \\
        \\
    );

    screen.clear();
    compile.setState(.done);
    try testing.expectEqual(3, progress.draw(screen.area().sub(.{}, .{ .rows = 3, .columns = 24 }), 0, .{ .ascii = true, .hide_done_children = true }));
    try expectScreen(&screen,
        \\| build      #------ 1/4
        \\|- + compile 2/8 files
        \\+2 more
        \\
        \\
        \\
        \\
    );

    progress.reset();
    try testing.expectEqual(0, progress.rowCount(.{}));
}

test "a progress tree with no room ignores a job" {
    var nodes: [1]Progress.Node = undefined;
    var progress: Progress = .{ .nodes = &nodes };
    _ = progress.add("one", .{});
    const none = progress.add("two", .{});
    none.advance(1);
    none.set(1);
    none.setTotal(1);
    none.setState(.done);
    _ = none.add("three", .{});
    try testing.expectEqual(1, progress.rowCount(.{}));
}

test "threads add and advance jobs" {
    var nodes: [64]Progress.Node = undefined;
    var progress: Progress = .{ .nodes = &nodes };
    const total = progress.add("all", .{ .total = 400 });
    const work = struct {
        fn run(parent: Progress.Task) void {
            for (0..10) |_| {
                const task = parent.add("job", .{ .total = 10 });
                for (0..10) |_| {
                    task.advance(1);
                    parent.advance(1);
                }
                task.setState(.done);
            }
        }
    }.run;
    var threads: [4]std.Thread = undefined;
    for (&threads) |*thread| thread.* = try std.Thread.spawn(.{}, work, .{total});
    for (threads) |thread| thread.join();

    try testing.expectEqual(41, progress.rowCount(.{}));
    try testing.expectEqual(400, nodes[0].done.load(.monotonic));
}

test "writeStat shows a large value with its change and history" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 7, .columns = 18 });
    defer screen.deinit(testing.allocator);

    draw.writeStat(screen.area(), .{ .label = "p99", .value = "41", .unit = "ms", .change = 0.2, .better = .lower, .history = &.{ 0, 7 } });

    try expectScreen(&screen,
        \\p99
        \\█ █ ▄█
        \\▀▀█  █
        \\  ▀ ▀▀▀ ms
        \\▲ 20.0%
        \\▁█
        \\
        \\
    );
}

test "writeStat in a small space" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 24 });
    defer screen.deinit(testing.allocator);

    draw.writeStat(screen.area().row(0), .{ .label = "errors", .value = "3", .change = -0.5, .better = .lower });
    draw.writeStat(screen.area().sub(.{ .row = 1 }, .{ .rows = 2, .columns = 24 }), .{ .label = "up", .value = "n/a\x1b", .change = std.math.nan(f64) });

    try expectScreen(&screen,
        \\errors 3 ▼ 50.0%
        \\up
        \\n/a?
        \\
    );
    screen.clear();
    draw.writeStat(screen.area(), .{ .label = "a", .value = "1,234.5:+-/%kMG", .change = 0, .ascii = true });
    draw.writeStat(screen.area(), .{ .label = "b", .value = "1,2:+-/%kMG" });
}

test "writeGauge marks the limits" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 20 });
    defer screen.deinit(testing.allocator);

    draw.writeGauge(screen.area().row(0), 0.5, .{ .label = "cpu" });
    draw.writeGauge(screen.area().row(1), 0.75, .{ .label = "mem", .ascii = true });
    draw.writeGauge(screen.area().sub(.{ .row = 2 }, .{ .rows = 2, .columns = 16 }), 7, .{ .label = "disk" });

    try expectScreen(&screen,
        \\cpu ████░░░░  50%
        \\mem ######--  75% !
        \\disk
        \\████████ 100% !!
        \\
    );
}

test "grid and panel lay out tiles" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 3, .columns = 20 });
    defer screen.deinit(testing.allocator);

    const tiles = draw.grid(1, 2, screen.area());
    draw.panel(tiles[0][0], .{ .title = "A" }).print("one", .{});
    draw.panel(tiles[0][1], .{ .ascii = true }).print("two", .{});

    try expectScreen(&screen,
        \\╭─ A ────╮+--------+
        \\│ one    │| two    |
        \\╰────────╯+--------+
        \\
    );
    const small = draw.panel(screen.area().row(0), .{});
    try testing.expectEqual(20, small.columns);
}

test "dashboard parts draw in each small size" {
    var nodes: [4]Progress.Node = undefined;
    var progress: Progress = .{ .nodes = &nodes };
    const top = progress.add("世界世界", .{ .total = std.math.maxInt(u64), .unit = "bytes" });
    top.set(std.math.maxInt(u64));
    _ = top.add("below", .{});
    for (0..7) |rows| {
        for (0..14) |columns| {
            var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = @intCast(rows), .columns = @intCast(columns) });
            defer screen.deinit(testing.allocator);
            _ = progress.draw(screen.area(), 1, .{});
            draw.writeStat(screen.area(), .{ .label = "x", .value = "99", .change = 1e300, .history = &.{1} });
            draw.writeGauge(screen.area(), std.math.nan(f64), .{ .label = "世" });
            _ = draw.panel(screen.area(), .{ .title = "t" });
            _ = draw.grid(3, 3, screen.area());
        }
    }
}
