const std = @import("std");
const os = @import("../os.zig");
const windows_console = @import("../windows_console.zig");

const testing = std.testing;
const builtin = @import("builtin");

fn expectFolder(
    system: std.Target.Os.Tag,
    pairs: []const [2][]const u8,
    folder: os.Folder,
    expected: []const u8,
) !void {
    var environ: std.process.Environ.Map = .init(testing.allocator);
    defer environ.deinit();
    for (pairs) |pair| try environ.put(pair[0], pair[1]);

    const path = try os.folderPathFor(testing.allocator, system, &environ, folder, "app");
    defer testing.allocator.free(path);

    try testing.expectEqualStrings(expected, path);
}

test "folderPathFor" {
    const home = [_][2][]const u8{.{ "HOME", "/home/a" }};

    try expectFolder(.linux, &home, .config, "/home/a/.config/app");
    try expectFolder(.linux, &home, .cache, "/home/a/.cache/app");
    try expectFolder(.linux, &home, .data, "/home/a/.local/share/app");
    try expectFolder(.macos, &home, .config, "/home/a/Library/Application Support/app");
    try expectFolder(.macos, &home, .cache, "/home/a/Library/Caches/app");
    try expectFolder(.macos, &home, .data, "/home/a/Library/Application Support/app");
    try expectFolder(.linux, &.{.{ "XDG_CONFIG_HOME", "/x" }}, .config, "/x/app");
    // A path that is not a full one does not count.
    try expectFolder(.linux, &.{ home[0], .{ "XDG_CACHE_HOME", "x" } }, .cache, "/home/a/.cache/app");
    try expectFolder(.windows, &.{.{ "APPDATA", "C:\\r" }}, .config, "C:\\r\\app");
    try expectFolder(.windows, &.{.{ "LOCALAPPDATA", "C:\\l" }}, .data, "C:\\l\\app");
    try expectFolder(.windows, &.{.{ "LOCALAPPDATA", "C:\\l" }}, .cache, "C:\\l\\app\\Cache");
}

test "folderPath failures" {
    var environ: std.process.Environ.Map = .init(testing.allocator);
    defer environ.deinit();

    try testing.expectError(error.NoHomeFolder, os.folderPath(testing.allocator, &environ, .config, "app"));
    for ([_][]const u8{ "", ".", "..", "a/b", "a\\b", "a\x00" }) |name| {
        try testing.expectError(error.InvalidName, os.folderPath(testing.allocator, &environ, .data, name));
    }
}

test "openWithDefaultApp refuses a target that could be an option" {
    for ([_][]const u8{ "", "-a", "--help", "a\nb" }) |target| {
        try testing.expectError(error.InvalidTarget, os.openWithDefaultApp(testing.io, target));
    }
}

test "TerminalGuard allows one guard, and puts the handlers back" {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return error.SkipZigTest;
    var before: std.posix.Sigaction = undefined;
    std.posix.sigaction(.TERM, null, &before);

    const guard = try os.TerminalGuard.install(.{ .output = .stdout() });
    try testing.expectError(error.AlreadyInstalled, os.TerminalGuard.install(.{ .output = .stdout() }));
    guard.uninstall();

    var after: std.posix.Sigaction = undefined;
    std.posix.sigaction(.TERM, null, &after);
    try testing.expectEqual(before.handler.handler, after.handler.handler);
}

test "TerminalGuard puts the terminal back only one time" {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return error.SkipZigTest;
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    const file = try directory.dir.createFile(testing.io, "output", .{ .read = true });
    defer file.close(testing.io);

    var before: std.posix.Sigaction = undefined;
    std.posix.sigaction(.SEGV, null, &before);
    const guard = try os.TerminalGuard.install(.{ .output = file, .reset = "back" });
    os.TerminalGuard.restore();
    os.TerminalGuard.restore();
    guard.uninstall();

    var buffer: [16]u8 = undefined;
    const count = try file.readPositionalAll(testing.io, &buffer, 0);
    try testing.expectEqualStrings("back", buffer[0..count]);
    var after: std.posix.Sigaction = undefined;
    std.posix.sigaction(.SEGV, null, &after);
    try testing.expectEqual(before.handler.handler, after.handler.handler);
}

test "ResizeWatcher reports a signal one time" {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return error.SkipZigTest;
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    const file = try directory.dir.createFile(testing.io, "plain", .{});
    defer file.close(testing.io);

    var watcher = try os.ResizeWatcher.install(testing.io, file);
    defer watcher.uninstall();
    try testing.expectError(error.AlreadyInstalled, os.ResizeWatcher.install(testing.io, file));
    try testing.expect(!try watcher.changed(testing.io));

    try std.posix.raise(.WINCH);

    try testing.expect(try watcher.changed(testing.io));
    try testing.expect(!try watcher.changed(testing.io));
}

fn expectUtf8(units: []const u16, expected: []const u8) !void {
    var decoder: windows_console.Utf16Decoder = .{};
    var text: [32]u8 = undefined;
    var len: usize = 0;

    for (units) |unit| {
        var bytes: [8]u8 = undefined;
        const size = decoder.add(unit, &bytes);
        @memcpy(text[len..][0..size], bytes[0..size]);
        len += size;
    }

    try testing.expectEqualStrings(expected, text[0..len]);
}

test "Windows key units become UTF-8" {
    try expectUtf8(&.{ 'a', 0, 0xe9 }, "a\x00\u{e9}");
    try expectUtf8(&.{ 0xd83d, 0xde00 }, "\u{1F600}");
    try expectUtf8(&.{ 0xd83d, 'a' }, "\u{FFFD}a");
    try expectUtf8(&.{ 0xd83d, 0xd83d, 0xde00 }, "\u{FFFD}\u{1F600}");
    try expectUtf8(&.{0xde00}, "\u{FFFD}");
}
