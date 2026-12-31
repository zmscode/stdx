const std = @import("std");
const Path = @import("../Path.zig");

const testing = std.testing;
const Environ = std.process.Environ;

fn environment(name: []const u8, value: []const u8) !Environ.Map {
    var environ: Environ.Map = .init(testing.allocator);
    errdefer environ.deinit();
    try environ.put(name, value);

    return environ;
}

fn expectPath(system: std.Target.Os.Tag, home: []const u8, text: []const u8, expected: []const u8) !void {
    var environ = try environment(if (system == .windows) "USERPROFILE" else "HOME", home);
    defer environ.deinit();

    const path: Path = try .initFor(testing.allocator, system, &environ, text);
    defer path.deinit(testing.allocator);

    try testing.expectEqualStrings(expected, path.bytes);
}

test "a path gets the separators and the home folder of the system" {
    try expectPath(.macos, "/Users/a", "~", "/Users/a");
    try expectPath(.macos, "/Users/a/", "~/x/y", "/Users/a/x/y");
    try expectPath(.linux, "/home/a", "~\\x\\y", "/home/a/x/y");
    try expectPath(.linux, "/", "~", "/");
    try expectPath(.linux, "/", "~/x", "/x");
    try expectPath(.linux, "/home/a", "../a\\./b", "../a/./b");
    try expectPath(.linux, "/home/a", "a/~/b", "a/~/b");
    try expectPath(.windows, "C:\\Users\\a", "~/x", "C:\\Users\\a\\x");
    try expectPath(.windows, "C:\\Users\\a", "D:/x/y", "D:\\x\\y");
    try expectPath(.windows, "C:\\Users\\a", "//server/share", "\\\\server\\share");
}

test "init failures" {
    var environ: Environ.Map = .init(testing.allocator);
    defer environ.deinit();
    const gpa = testing.allocator;

    try testing.expectError(error.InvalidPath, Path.init(gpa, &environ, ""));
    try testing.expectError(error.InvalidPath, Path.init(gpa, &environ, "a\x00b"));
    try testing.expectError(error.UnsupportedUser, Path.init(gpa, &environ, "~ana/x"));
    try testing.expectError(error.NoHomeFolder, Path.init(gpa, &environ, "~/x"));
    try testing.expectError(error.OtherSystem, Path.initFor(gpa, .macos, &environ, "C:\\x"));
    try testing.expectError(error.OtherSystem, Path.initFor(gpa, .linux, &environ, "c:/x"));
}

fn joinParts(gpa: std.mem.Allocator) !void {
    var environ = try environment("HOME", "/home/a");
    defer environ.deinit();
    const folder: Path = try .initFor(gpa, .linux, &environ, "~/x/");
    defer folder.deinit(gpa);

    const file = try folder.join(gpa, &.{ "logs", "", "/a\\b.txt" });
    defer file.deinit(gpa);

    try testing.expectEqualStrings("/home/a/x/logs/a/b.txt", file.bytes);
}

test "join, when each allocation can fail" {
    try testing.checkAllAllocationFailures(testing.allocator, joinParts, .{});
}

fn expectPortable(system: std.Target.Os.Tag, home: []const u8, text: []const u8, expected: []const u8) !void {
    var environ = try environment(if (system == .windows) "USERPROFILE" else "HOME", home);
    defer environ.deinit();
    const path: Path = try .initFor(testing.allocator, system, &environ, text);
    defer path.deinit(testing.allocator);
    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);

    try path.writePortable(&out, &environ);

    try testing.expectEqualStrings(expected, out.buffered());
}

test "writePortable" {
    try expectPortable(.linux, "/home/a", "/home/a/x", "~/x");
    try expectPortable(.linux, "/home/a", "~", "~");
    try expectPortable(.linux, "/home/a", "/home/ab/x", "/home/ab/x");
    try expectPortable(.linux, "/home/a", "x/y", "x/y");
    try expectPortable(.windows, "C:\\Users\\A", "c:/users/a/x", "~/x");
    try expectPortable(.windows, "C:\\Users\\a", "D:\\x", "D:/x");
}

test "a path opens a file" {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    var environ: Environ.Map = .init(testing.allocator);
    defer environ.deinit();
    try directory.dir.createDirPath(testing.io, "a");
    try directory.dir.writeFile(testing.io, .{ .sub_path = "a/b", .data = "x" });

    const path: Path = try .init(testing.allocator, &environ, "a\\b");
    defer path.deinit(testing.allocator);
    const file = try directory.dir.openFile(testing.io, path.bytes, .{});
    file.close(testing.io);
}
