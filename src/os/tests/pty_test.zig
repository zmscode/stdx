const std = @import("std");
const Pty = @import("../Pty.zig");
const terminal = @import("../../Io/Terminal/terminal.zig");

const testing = std.testing;
const Io = std.Io;
const Emulator = terminal.Emulator;

fn environment() !std.process.Environ.Map {
    var map: std.process.Environ.Map = .init(testing.allocator);
    errdefer map.deinit();
    try map.put("PATH", "/usr/bin:/bin");

    return map;
}

/// Reads a program to its end, and gives its screen.
fn readAll(pty: *Pty, emulator: *Emulator) !void {
    var buffer: [512]u8 = undefined;
    for (0..2000) |_| {
        const len = pty.read(testing.io, &buffer, .fromMilliseconds(5)) catch |err| switch (err) {
            error.EndOfStream => return,
            else => |other| return other,
        };
        emulator.feed(buffer[0..len]);
    }
    return error.TestTimeout;
}

fn wait(pty: *Pty) !Pty.Term {
    for (0..2000) |_| {
        if (pty.tryWait()) |term| return term;
        try Io.sleep(testing.io, .fromMilliseconds(5), .awake);
    }
    return error.TestTimeout;
}

test "a program sees a terminal with its size, and gives its status" {
    if (!Pty.is_supported) return error.SkipZigTest;
    var environ = try environment();
    defer environ.deinit();
    var pty: Pty = try .spawn(testing.allocator, .{
        .argv = &.{ "sh", "-c", "test -t 0 && stty size && echo $TERM && pwd; exit 3" },
        .environ = &environ,
        .cwd = "/",
        .size = .{ .rows = 7, .columns = 33 },
    });
    defer pty.deinit(testing.io);
    var emulator: Emulator = try .init(testing.allocator, .{ .rows = 4, .columns = 20 }, .{});
    defer emulator.deinit();

    try readAll(&pty, &emulator);
    try testing.expectEqual(Pty.Term{ .exited = 3 }, try wait(&pty));
    var buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    try emulator.writeText(&out);
    try testing.expectEqualStrings("7 33\nxterm-256color\n/\n\n", out.buffered());
}

test "input goes to the program, and a new size reaches it" {
    if (!Pty.is_supported) return error.SkipZigTest;
    var environ = try environment();
    defer environ.deinit();
    var pty: Pty = try .spawn(testing.allocator, .{ .argv = &.{ "sh", "-c", "read x; stty size; echo got $x" }, .environ = &environ });
    defer pty.deinit(testing.io);
    var emulator: Emulator = try .init(testing.allocator, .{ .rows = 4, .columns = 20 }, .{});
    defer emulator.deinit();

    var buffer: [64]u8 = undefined;
    try testing.expectEqual(0, try pty.read(testing.io, &buffer, .zero));
    try pty.resize(.{ .rows = 11, .columns = 22 });
    try testing.expectEqual(3, try pty.write("hi\r"));
    try testing.expectEqual(0, try pty.write(""));
    try readAll(&pty, &emulator);
    var text: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&text);
    try emulator.writeText(&out);
    try testing.expectEqualStrings("hi\n11 22\ngot hi\n\n", out.buffered());
}

test "a missing program and a missing folder fail" {
    if (!Pty.is_supported) return error.SkipZigTest;
    var environ = try environment();
    defer environ.deinit();
    const missing: Pty.Options = .{ .argv = &.{"no-such-program-here"}, .environ = &environ };
    try testing.expectError(error.FileNotFound, Pty.spawn(testing.allocator, missing));
    const no_folder: Pty.Options = .{ .argv = &.{"sh"}, .environ = &environ, .cwd = "/no/such/folder" };
    try testing.expectError(error.FileNotFound, Pty.spawn(testing.allocator, no_folder));
    const not_program: Pty.Options = .{ .argv = &.{"/etc/hosts"}, .environ = &environ };
    try testing.expectError(error.AccessDenied, Pty.spawn(testing.allocator, not_program));
}

test "deinit ends a program that ignores the hang up" {
    if (!Pty.is_supported) return error.SkipZigTest;
    var environ = try environment();
    defer environ.deinit();
    var pty: Pty = try .spawn(testing.allocator, .{ .argv = &.{ "sh", "-c", "trap '' HUP; sleep 30" }, .environ = &environ });
    pty.deinit(testing.io);
}

test "a pane runs a program, takes input and shows its end" {
    if (!Pty.is_supported) return error.SkipZigTest;
    var environ = try environment();
    defer environ.deinit();
    const pane: *terminal.TerminalPane = try .start(testing.io, testing.allocator, .{
        .argv = &.{ "sh", "-c", "printf '\\033]2;job\\007'; read x; echo got $x; read y" },
        .environ = &environ,
    });
    defer pane.stop();
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 5, .columns = 30 });
    defer screen.deinit(testing.allocator);

    pane.draw(screen.area(), .{});
    pane.send("a");
    _ = try pane.handle(screen.area(), .{ .key = .char('b') });
    _ = try pane.handle(screen.area(), .{ .key = .enter });
    _ = try pane.handle(screen.area(), .{ .key = .enter });
    for (0..2000) |_| {
        try pane.update();
        if (pane.status() != null) break;
        try Io.sleep(testing.io, .fromMilliseconds(5), .awake);
    }
    try pane.update();
    screen.clear();
    pane.draw(screen.area(), .{});

    try testing.expectEqual(Pty.Term{ .exited = 0 }, pane.status().?);
    try testing.expectEqualStrings("job", pane.title());
    var text: [512]u8 = undefined;
    var out: Io.Writer = .fixed(&text);
    try screen.writeText(&out);
    try testing.expect(std.mem.find(u8, out.buffered(), "got ab") != null);
    try testing.expect(std.mem.find(u8, out.buffered(), "exited with 0") != null);
}
