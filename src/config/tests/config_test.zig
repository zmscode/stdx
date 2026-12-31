const std = @import("std");
const zon = @import("../../zon/zon.zig");
const config = @import("../config.zig");

const testing = std.testing;
const Config = config.Config;

fn expectDefaults(source: []const u8) !void {
    const parsed = try zon.parse(Config, testing.allocator, source, .{});
    defer parsed.deinit();

    try testing.expectEqualDeep(Config{}, parsed.value);
}

test "the default text changes no setting" {
    try expectDefaults(config.default_zon);
}

// The text is written by hand, so this finds a setting that is absent or out of date.
test "the default text shows each setting with its default" {
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(testing.allocator);
    var shown: usize = 0;

    var lines = std.mem.splitScalar(u8, config.default_zon, '\n');
    while (lines.next()) |line| {
        const is_setting = std.mem.startsWith(u8, line, "    // .");

        if (is_setting) shown += 1;
        try source.appendSlice(testing.allocator, if (is_setting) line["    // ".len..] else line);
        try source.append(testing.allocator, '\n');
    }

    try testing.expectEqual(@typeInfo(Config).@"struct".field_names.len, shown);
    try expectDefaults(source.items);
}

test "writeDefault makes a file and does not replace one" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;

    try config.writeDefault(testing.io, dir, "a/config.zon");
    var buffer: [1024]u8 = undefined;
    try testing.expectEqualStrings(config.default_zon, try dir.readFile(testing.io, "a/config.zon", &buffer));

    try dir.writeFile(testing.io, .{ .sub_path = "a/config.zon", .data = ".{}" });
    try testing.expectError(error.PathAlreadyExists, config.writeDefault(testing.io, dir, "a/config.zon"));
    try testing.expectEqualStrings(".{}", try dir.readFile(testing.io, "a/config.zon", &buffer));
}
