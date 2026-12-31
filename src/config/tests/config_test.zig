const std = @import("std");
const zon = @import("../../zon/zon.zig");
const config = @import("../config.zig");
const log = @import("../../log/log.zig");

const testing = std.testing;
const Config = config.Config;

const Settings = struct {
    port: u16 = 80,
    name: []const u8 = "app",
    server: struct { retries: u8 = 3 } = .{},
};

const text =
    \\.{
    \\    // .port = 80,
    \\    // .name = "app",
    \\    .server = .{
    \\        // .retries = 3,
    \\    },
    \\}
    \\
;

const App = config.File(Settings, text);

test "the default text of stdx agrees with Config" {
    try config.File(Config, config.default_zon).expectTemplate(testing.allocator);
}

test "a template agrees with a type that has a nested struct" {
    try App.expectTemplate(testing.allocator);
}

test "a template that does not agree with its type fails" {
    const Missing = config.File(Settings, ".{\n    // .port = 80,\n}\n");
    try testing.expectError(error.SettingNotShown, Missing.expectTemplate(testing.allocator));

    const Unknown = config.File(Settings, ".{\n    // .host = 1,\n}\n");
    try testing.expectError(error.ParseZon, Unknown.expectTemplate(testing.allocator));
}

test "writeDefault makes a file and does not replace one" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;

    try config.writeDefault(testing.io, dir, "a/config.zon");
    var buffer: [1024]u8 = undefined;
    try testing.expectEqualStrings(config.default_zon, try dir.readFile(testing.io, "a/config.zon", &buffer));
    try testing.expectError(error.PathAlreadyExists, config.writeDefault(testing.io, dir, "a/config.zon"));
    try testing.expectError(error.PathAlreadyExists, App.writeDefault(testing.io, dir, "a/config.zon"));
}

test "load gives the defaults, then the values of the file" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;

    const none = try App.load(testing.allocator, testing.io, dir, "config.zon", .{});
    defer none.deinit();
    try testing.expectEqualDeep(Settings{}, none.value);

    try dir.writeFile(testing.io, .{ .sub_path = "config.zon", .data = ".{ .port = 9 }" });
    const found = try App.load(testing.allocator, testing.io, dir, "config.zon", .{});
    defer found.deinit();
    try testing.expectEqual(9, found.value.port);

    try dir.writeFile(testing.io, .{ .sub_path = "config.zon", .data = ".{ .prot = 9 }" });
    try testing.expectError(error.ParseZon, App.load(testing.allocator, testing.io, dir, "config.zon", .{}));
}

test "override changes only the settings that have a flag" {
    var settings: Settings = .{ .port = 1, .name = "file" };
    const flags: struct { port: ?u16 = null, name: ?[]const u8 = null, verbose: bool = true } = .{ .port = 2 };

    config.override(&settings, flags);

    try testing.expectEqual(2, settings.port);
    try testing.expectEqualStrings("file", settings.name);
}

test "apply sets the level of stdx.log" {
    const before = log.getLevel();
    defer log.setLevel(before);

    config.apply(Config{ .log_level = .err });

    try testing.expectEqual(.err, log.getLevel());
}

test "show writes text that reads back as the same settings" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();

    try config.show(&out.writer, Config{});
    try testing.expectEqualStrings(".{\n    .assignment_separator = '=',\n    .log_level = .info,\n}\n", out.written());

    out.clearRetainingCapacity();
    const settings: Settings = .{ .port = 65, .server = .{ .retries = 5 } };
    try config.show(&out.writer, settings);
    const parsed = try zon.parse(Settings, testing.allocator, out.written(), .{});
    defer parsed.deinit();
    try testing.expectEqualDeep(settings, parsed.value);
}
