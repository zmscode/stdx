const std = @import("std");
const Path = @import("../Path.zig");

const testing = std.testing;
const Environ = std.process.Environ;

fn environment(pairs: []const [2][]const u8) !Environ.Map {
    var environ: Environ.Map = .init(testing.allocator);
    errdefer environ.deinit();
    for (pairs) |pair| try environ.put(pair[0], pair[1]);

    return environ;
}

fn handler(system: std.Target.Os.Tag, environ: *const Environ.Map) Path {
    var paths: Path = .init(testing.io, environ);
    paths.system = system;

    return paths;
}

fn expectPath(system: std.Target.Os.Tag, home: []const u8, text: []const u8, expected: []const u8) !void {
    const home_name = if (system == .windows) "USERPROFILE" else "HOME";
    var environ = try environment(&.{ .{ home_name, home }, .{ "APP", "my app" } });
    defer environ.deinit();
    var buffer: [256]u8 = undefined;

    const path = try handler(system, &environ).resolve(&buffer, text);

    try testing.expectEqualStrings(expected, path);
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

test "findUp finds the nearest folder with a name" {
    var dir = testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.createDirPath(testing.io, "project/src/deep");
    try dir.dir.writeFile(testing.io, .{ .sub_path = "project/marker", .data = "" });
    var environ = try environment(&.{});
    defer environ.deinit();
    var paths: Path = .init(testing.io, &environ);
    paths.dir = dir.dir;
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;

    const root = (try paths.findUp(&buffer, "project/src/deep", &.{ "none", "marker" })).?;
    try testing.expectEqualStrings("project", std.fs.path.basename(root));
    const same = (try paths.findUp(&buffer, "project", &.{"marker"})).?;
    try testing.expectEqualStrings("project", std.fs.path.basename(same));
    try testing.expectEqual(null, try paths.findUp(&buffer, "project", &.{"stdx-no-such-marker"}));
    try testing.expectError(error.FileNotFound, paths.findUp(&buffer, "no/folder", &.{"marker"}));
}

test "spaces, quotes and escapes from a paste" {
    const expected = "/h/Library/Application Support/x";
    try expectPath(.macos, "/h", "~/Library/Application Support/x", expected);
    try expectPath(.macos, "/h", "~/Library/Application\\ Support/x", expected);
    try expectPath(.macos, "/h", "\"~/Library/Application Support/x\"", expected);
    try expectPath(.macos, "/h", "  '~/Library/Application Support/x' \n", expected);
    try expectPath(.macos, "/h", "a\\ ", "a ");
    try expectPath(.macos, "/h", "it's", "it's");
}

test "variables" {
    try expectPath(.linux, "/h", "$HOME/a", "/h/a");
    try expectPath(.linux, "/h", "${HOME}\\a", "/h/a");
    try expectPath(.linux, "/h", "%USERPROFILE%\\a", "/h/a");
    try expectPath(.windows, "C:\\a", "$HOME/b", "C:\\a\\b");
    try expectPath(.linux, "/h", "x/$APP/${APP}/%APP%", "x/my app/my app/my app");
    // Text that only looks like a variable stays.
    try expectPath(.linux, "/h", "$RECYCLE.BIN/100% done/a$", "$RECYCLE.BIN/100% done/a$");
    try expectPath(.linux, "/h", "%a/b%", "%a/b%");
    try expectPath(.linux, "/h", "${}/$1", "${}/$1");
}

test "resolve failures" {
    var environ = try environment(&.{});
    defer environ.deinit();
    var buffer: [8]u8 = undefined;
    const paths = handler(.linux, &environ);

    for ([_][]const u8{ "", "  ", "\"\"", "a\x00b" }) |text| {
        try testing.expectError(error.InvalidPath, paths.resolve(&buffer, text));
    }
    try testing.expectError(error.UnsupportedUser, paths.resolve(&buffer, "~ana/x"));
    try testing.expectError(error.NoHomeFolder, paths.resolve(&buffer, "~/x"));
    try testing.expectError(error.NoHomeFolder, paths.resolve(&buffer, "$HOME/x"));
    try testing.expectError(error.UnknownVariable, paths.resolve(&buffer, "${NO}"));
    try testing.expectError(error.OtherSystem, paths.resolve(&buffer, "C:\\x"));
    try testing.expectError(error.NameTooLong, paths.resolve(&buffer, "123456789"));
}

fn joinAll(gpa: std.mem.Allocator) !void {
    var environ = try environment(&.{.{ "HOME", "/h" }});
    defer environ.deinit();
    const paths = handler(.linux, &environ);

    const file = try paths.join(gpa, &.{ "", "~/My Stuff/", "logs", "", "/a\\b.txt" });
    defer gpa.free(file);
    try testing.expectEqualStrings("/h/My Stuff/logs/a/b.txt", file);

    const config = try paths.appPath(gpa, .config, "notes", "a\\b");
    defer gpa.free(config);
    try testing.expectEqualStrings("/h/.config/notes/a/b", config);
}

test "join and appPath, when each allocation can fail" {
    try testing.checkAllAllocationFailures(testing.allocator, joinAll, .{});
}

fn expectShort(system: std.Target.Os.Tag, home: []const u8, text: []const u8, expected: []const u8) !void {
    var environ = try environment(&.{.{ if (system == .windows) "USERPROFILE" else "HOME", home }});
    defer environ.deinit();

    const short = try handler(system, &environ).shorten(testing.allocator, text);
    defer testing.allocator.free(short);

    try testing.expectEqualStrings(expected, short);
}

test "shorten" {
    try expectShort(.linux, "/home/a", "/home/a/x", "~/x");
    try expectShort(.linux, "/home/a", "~", "~");
    try expectShort(.linux, "/home/a", "/home/ab/x", "/home/ab/x");
    try expectShort(.linux, "/home/a", "x\\y", "x/y");
    try expectShort(.windows, "C:\\Users\\A", "c:/users/a/x", "~/x");
    try expectShort(.windows, "C:\\Users\\a", "D:\\x", "D:/x");
}

test "the file operations take a path as a person writes it" {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    var environ = try environment(&.{});
    defer environ.deinit();
    var paths: Path = .init(testing.io, &environ);
    paths.dir = directory.dir;

    try testing.expect(!try paths.exists("My Folder"));
    try paths.writeFile("My Folder\\sub dir/a.txt", "hello");
    try testing.expect(try paths.exists("My\\ Folder/sub dir"));

    const text = try paths.readFileAlloc(testing.allocator, "'My Folder/sub dir/a.txt'", .b(5));
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("hello", text);
    try testing.expectError(
        error.StreamTooLong,
        paths.readFileAlloc(testing.allocator, "My Folder/sub dir/a.txt", .b(4)),
    );

    (try paths.openFile("My Folder/sub dir/a.txt")).close(testing.io);
    (try paths.createFile("other/b")).close(testing.io);
    try paths.createDirPath("x/y z");
    try paths.deleteFile("My Folder\\sub dir\\a.txt");
    try testing.expect(!try paths.exists("My Folder/sub dir/a.txt"));
}

test "stat gives the size and the kind of a path" {
    var dir = testing.tmpDir(.{});
    defer dir.cleanup();
    var environ = try environment(&.{});
    defer environ.deinit();
    var paths: Path = .init(testing.io, &environ);
    paths.dir = dir.dir;
    try paths.writeFile("notes/a b.txt", "hello");

    const file = try paths.stat("\"notes\\a b.txt\"");
    try testing.expectEqual(5, file.size);
    try testing.expectEqual(.file, file.kind);
    try testing.expectEqual(.directory, (try paths.stat("notes")).kind);
    try testing.expectError(error.FileNotFound, paths.stat("notes/none"));
    try testing.expectError(error.InvalidPath, paths.stat(""));
}
