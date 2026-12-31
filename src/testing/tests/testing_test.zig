const std = @import("std");
const testingx = @import("../testing.zig");

const testing = std.testing;
const expectFile = testingx.expectFile;

/// With `-Dsnapshot_update`, `expectFile` writes and does not compare.
const snapshot_update = @import("build_options").snapshot_update;

test "a file with the same text passes" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "a.txt", .data = "one\ntwo\n" });

    try expectFile(testing.io, tmp_dir.dir, "a.txt", "one\ntwo\n");
}

test "a missing file is written only with the update option" {
    if (!snapshot_update) return error.SkipZigTest;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try expectFile(testing.io, tmp_dir.dir, "new/a.txt", "text\n");

    var buffer: [16]u8 = undefined;
    const written = try tmp_dir.dir.readFile(testing.io, "new/a.txt", &buffer);
    try testing.expectEqualStrings("text\n", written);
}
