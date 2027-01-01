const std = @import("std");
const builtin = @import("builtin");
const Path = @import("../Path.zig");
const files = @import("../files.zig");
const config = @import("../../config/config.zig");
const io_module = @import("../io.zig");

const testing = std.testing;

// Each delete in this file stays in a temporary folder. The paths are deep in it,
// so that even `..` is a part of it. `isProtected` takes made-up paths, and
// tests the refusals of a root without a delete.
const Fixture = struct {
    temporary: std.testing.TmpDir,
    environ: std.process.Environ.Map,
    work: std.Io.Dir,

    fn init() !Fixture {
        var temporary = testing.tmpDir(.{});
        errdefer temporary.cleanup();
        const work = try temporary.dir.createDirPathOpen(testing.io, "outer/inner/work", .{});

        return .{ .temporary = temporary, .environ = .init(testing.allocator), .work = work };
    }

    fn deinit(fixture: *Fixture) void {
        fixture.work.close(testing.io);
        fixture.environ.deinit();
        fixture.temporary.cleanup();
    }

    fn paths(fixture: *Fixture) Path {
        var result: Path = .init(testing.io, &fixture.environ);
        result.dir = fixture.work;

        return result;
    }
};

fn expectText(paths: Path, path: []const u8, expected: []const u8) !void {
    const text = try paths.readFileAlloc(testing.allocator, path, .kib(4));
    defer testing.allocator.free(text);

    try testing.expectEqualStrings(expected, text);
}

test "isProtected keeps a root and each folder that holds a kept path" {
    const s = std.fs.path.sep_str;
    const root = if (builtin.os.tag == .windows) "C:\\" else "/";
    const home = root ++ "users" ++ s ++ "a";
    const kept = [_][]const u8{ home, home ++ s ++ "project" };

    try testing.expect(files.isProtected(root, &.{}));
    try testing.expect(files.isProtected(home, &kept));
    try testing.expect(files.isProtected(root ++ "users", &kept));
    try testing.expect(files.isProtected(home ++ s ++ "project", &kept));
    try testing.expect(!files.isProtected(home ++ s ++ "notes", &kept));
    try testing.expect(!files.isProtected(root ++ "users" ++ s ++ "ab", &kept));
}

test "writeFile replaces the contents and leaves no other file" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();

    try paths.writeFile("a/b.txt", "first, and long");
    try paths.writeFile("a/b.txt", "second");

    try expectText(paths, "a/b.txt", "second");
    var listing = try paths.list(testing.allocator, "a", .{});
    defer listing.deinit();
    try testing.expectEqual(1, listing.entries.len);
}

test "writeFile keeps the permissions and a link" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();
    try paths.writeFile("real", "x");
    const file = try paths.openFile("real");
    try file.setPermissions(testing.io, .fromMode(0o600));
    file.close(testing.io);
    try fixture.work.symLink(testing.io, "real", "link", .{});

    try paths.writeFile("link", "y");

    try expectText(paths, "real", "y");
    const found = try fixture.work.statFile(testing.io, "link", .{ .follow_symlinks = false });
    try testing.expectEqual(.sym_link, found.kind);
    try testing.expectEqual(0o600, (try paths.stat("real")).permissions.toMode() & 0o777);
}

test "appendFile and replaceInFile" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();
    const gpa = testing.allocator;

    try paths.appendFile("logs/a", "one one\n");
    try paths.appendFile("logs/a", "two\n");
    try expectText(paths, "logs/a", "one one\ntwo\n");

    try testing.expectEqual(2, try paths.replaceInFile(gpa, "logs/a", "one", "three", .kib(1)));
    try testing.expectEqual(0, try paths.replaceInFile(gpa, "logs/a", "none", "x", .kib(1)));
    try expectText(paths, "logs/a", "three three\ntwo\n");
}

test "list gives the entries in the order of their paths" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();
    for ([_][]const u8{ "d/b", "d/a/c", "d/.git/x" }) |path| try paths.writeFile(path, "");

    var listing = try paths.list(testing.allocator, "d", .{ .recursive = true, .skip = &.{".git"} });
    defer listing.deinit();

    try testing.expectEqual(3, listing.entries.len);
    try testing.expectEqualStrings("a", listing.entries[0].path);
    try testing.expectEqualStrings("a" ++ std.fs.path.sep_str ++ "c", listing.entries[1].path);
    try testing.expectEqualStrings("b", listing.entries[2].path);
    try testing.expectError(
        error.TooManyEntries,
        paths.list(testing.allocator, "d", .{ .entries_max = 1 }),
    );
}

test "copy and move a folder with its contents" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();
    const gpa = testing.allocator;
    try paths.writeFile("from/sub/a", "A");
    try paths.createDirPath("from/empty");

    try paths.copy(gpa, "from", "new/copy");
    try expectText(paths, "new/copy/sub/a", "A");
    try testing.expect(try paths.exists("new/copy/empty"));

    try paths.move(gpa, "new/copy", "other/moved");
    try expectText(paths, "other/moved/sub/a", "A");
    try testing.expect(!try paths.exists("new/copy"));

    try testing.expectError(error.CopyIntoSelf, paths.copy(gpa, "from", "from/sub/again"));
    try testing.expectError(error.CopyIntoSelf, paths.copy(gpa, "from/sub/a", "from/sub/a"));
    try testing.expectError(error.FileNotFound, paths.move(gpa, "no", "x/y"));
    try testing.expect(!try paths.exists("x"));
}

test "deleteTree refuses the current and the home folder, and their parents" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    var paths = fixture.paths();
    const gpa = testing.allocator;
    try paths.writeFile("home/me/notes/a", "");
    const home = try fixture.work.realPathFileAlloc(testing.io, "home/me", gpa);
    defer gpa.free(home);
    try fixture.environ.put(if (builtin.os.tag == .windows) "USERPROFILE" else "HOME", home);

    for ([_][]const u8{ ".", "..", "~", "home" }) |path| {
        try testing.expectError(error.ProtectedPath, paths.deleteTree(gpa, path));
    }
    try testing.expectError(error.DirNotEmpty, paths.deleteDir("~/notes"));

    try paths.deleteTree(gpa, "~/notes");
    try paths.deleteTree(gpa, "~/notes");

    try testing.expect(try paths.exists("~"));
    try testing.expect(!try paths.exists("~/notes"));
    try paths.deleteDir("~");
}

fn expectChange(watcher: *io_module.Watcher, kind: io_module.Watcher.Change.Kind, name: []const u8) !void {
    const change = (try watcher.next(.fromNanoseconds(0))).?;

    try testing.expectEqual(kind, change.kind);
    try testing.expectEqualStrings(name, std.fs.path.basename(change.path));
}

test "watch reports new, changed and removed files" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();
    try paths.writeFile("d/old", "1");
    var watcher = try paths.watch(testing.allocator, &.{ "d", "later.txt" }, .{});
    defer watcher.deinit();
    try testing.expectEqual(null, try watcher.next(.fromNanoseconds(0)));

    try paths.writeFile("d/new", "1");
    try expectChange(&watcher, .created, "new");
    // A new file in place of the old one, with the same size.
    try paths.writeFile("d/old", "2");
    try expectChange(&watcher, .modified, "old");
    try paths.deleteFile("d/new");
    try expectChange(&watcher, .removed, "new");
    try paths.writeFile("later.txt", "");
    try expectChange(&watcher, .created, "later.txt");
    // A folder that the watcher skips.
    try paths.writeFile("d/.git/x", "");
    try testing.expectEqual(null, try watcher.next(.fromMilliseconds(1)));

    try paths.deleteFile("d/old");
    try expectChange(&watcher, .removed, "old");
}

const Watching = struct { watch: io_module.Watcher.Settings = .{} };

test "the watch section of config.zon agrees with its type, and sets the watcher" {
    const App = config.File(Watching, ".{\n}\n");
    try App.expectTemplate(testing.allocator);
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();
    try paths.writeFile("config.zon",
        \\.{ .watch = .{ .interval_ms = 1, .recursive = false, .skip = .{"out"} } }
    );
    try paths.createDirPath("d/sub");
    var parsed = try App.load(testing.allocator, testing.io, fixture.work, "config.zon", .{});
    defer parsed.deinit();
    const options = parsed.value.watch.options();
    try testing.expectEqual(io_module.Watcher.interval_ms_min, options.interval.toMilliseconds());

    var watcher = try paths.watch(testing.allocator, &.{"d"}, options);
    defer watcher.deinit();
    for ([_][]const u8{ "d/out", "d/sub/deep", "d/seen" }) |path| try paths.writeFile(path, "");

    try expectChange(&watcher, .created, "seen");
    try testing.expectEqual(null, try watcher.next(.fromNanoseconds(0)));
}

fn watchOnce(gpa: std.mem.Allocator, paths: Path) !void {
    var watcher = try paths.watch(gpa, &.{"d"}, .{});
    defer watcher.deinit();
    try paths.appendFile("d/a", "x");
    _ = try watcher.next(.fromNanoseconds(0));
}

test "watch, when each allocation can fail" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const paths = fixture.paths();
    try paths.writeFile("d/a", "");

    try testing.checkAllAllocationFailures(testing.allocator, watchOnce, .{paths});
}

test "printFile" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const file = try fixture.work.createFile(testing.io, "out", .{});
    defer file.close(testing.io);

    try io_module.printFile(testing.io, file, "{d} files\n", .{3});
    try io_module.printFile(testing.io, file, "done\n", .{});

    try expectText(fixture.paths(), "out", "3 files\ndone\n");
}
