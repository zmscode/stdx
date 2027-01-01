# Examples of stdx.vcs

Each block is a complete test. `zig build test` compiles and runs it.

## Get the files of an older commit

List the commits, find the parent and copy its files. The test makes its own
git repository, and stops without `git`.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

const setup =
    \\git init -q -b main
    \\git config user.name tester
    \\git config user.email tester@example.invalid
    \\git config commit.gpgsign false
    \\echo one > notes.txt
    \\git add notes.txt
    \\git commit -q -m first
    \\echo two > notes.txt
    \\git commit -q -a -m second
;

test "get the files of an older commit" {
    if (comptime builtin.os.tag == .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    try tmp.dir.createDirPath(io, "repository");
    const root = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const path = try std.fmt.allocPrint(a, "{s}/repository", .{root});
    const made = try stdx.os.run(a, io, &.{ "sh", "-ec", setup }, .{ .cwd = path });
    if (!made.ok()) return error.SkipZigTest;

    const repository = try stdx.vcs.Repository.open(a, io, path);
    const commits = try repository.log(a, io, 20);
    try std.testing.expectEqualStrings("second", commits[0].subject);

    const old = try repository.resolve(a, io, switch (repository.kind) {
        .git => "HEAD~1",
        .jj => "@-",
    });
    const destination = try std.fmt.allocPrint(a, "{s}/old", .{root});
    try repository.copyFiles(a, io, old.id, destination);

    var buffer: [16]u8 = undefined;
    const text = try tmp.dir.readFile(io, "old/notes.txt", &buffer);
    try std.testing.expectEqualStrings("one\n", text);
}
```
