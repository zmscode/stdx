const std = @import("std");
const zon = @import("../../zon/zon.zig");
const config = @import("../config.zig");
const log = @import("../../log/log.zig");
const terminal = @import("../../Io/Terminal/terminal.zig");
const flags_module = @import("../../flags/flags.zig");
const Watcher = @import("../../Io/Watcher.zig");

const testing = std.testing;

const Sectioned = struct { port: u16 = 80, log: log.Settings = .{} };
const SectionedApp = config.File(Sectioned, ".{\n    // .port = 80,\n}\n");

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

    try App.writeDefault(testing.io, dir, "a/config.zon");
    var buffer: [1024]u8 = undefined;
    try testing.expectEqualStrings(text, try dir.readFile(testing.io, "a/config.zon", &buffer));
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

test "File adds a section for a chunk" {
    try SectionedApp.expectTemplate(testing.allocator);
    try testing.expect(std.mem.indexOf(u8, SectionedApp.default_text, "    .log = .{\n") != null);
    // A text with no chunk does not change.
    try testing.expectEqualStrings(text, App.default_text);
}

test "File puts the interface section at the top" {
    const Both = struct { port: u16 = 80, log: log.Settings = .{}, interface: config.Interface = .{} };
    const BothApp = config.File(Both, "// Mine.\n.{\n    // .port = 80,\n}\n");

    try BothApp.expectTemplate(testing.allocator);
    try testing.expect(std.mem.startsWith(u8, BothApp.default_text, "// Mine.\n.{\n    .interface = .{\n"));
    const port = std.mem.indexOf(u8, BothApp.default_text, ".port").?;
    try testing.expect(std.mem.indexOf(u8, BothApp.default_text, ".log = ").? > port);
}

test "the colour flag and apply set the colour of the program" {
    const before = terminal.getColourMode();
    defer terminal.setColourMode(before);
    var settings: struct { interface: config.Interface = .{} } = .{};
    const flags: struct { colour: ?terminal.ColourMode = null } = .{ .colour = .never };

    config.override(&settings, flags);
    try config.apply(testing.io, .cwd(), settings);

    try testing.expectEqual(.never, terminal.getColourMode());
}

test "a flag named for a section changes its field" {
    var settings: Sectioned = .{};
    const flags: struct { log_level: ?std.log.Level = null, log_path: ?[]const u8 = null } =
        .{ .log_level = .warn };

    config.override(&settings, flags);

    try testing.expectEqual(.warn, settings.log.level);
    try testing.expectEqual(null, settings.log.path);
}

test "apply sets the level and the stream of stdx.log" {
    const level = log.getLevel();
    defer log.setLevel(level);
    const stream = log.getStream();
    defer log.setStream(stream);

    try config.apply(testing.io, .cwd(), Sectioned{ .log = .{ .level = .err } });

    try testing.expectEqual(.err, log.getLevel());
    try testing.expectEqual(.stdout, log.getStream());
}

test "apply opens the file of the path, or tells why it cannot" {
    const level = log.getLevel();
    defer log.setLevel(level);
    const stream = log.getStream();
    defer log.setStream(stream);
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    defer log.closeExport();

    const settings: Sectioned = .{ .log = .{ .level = .debug, .path = "app.log" } };
    const result = config.apply(testing.io, tmp_dir.dir, settings);

    if (log.export_format == .none) {
        try testing.expectError(error.ExportDisabled, result);
        // An error changes nothing.
        try testing.expectEqual(level, log.getLevel());
        try testing.expectEqual(stream, log.getStream());
    } else {
        try result;
        try testing.expectEqual(.file, log.getStream());
        // The file gets the record, so nothing goes to stdout.
        log.logFn(.warn, .default, "to the file", .{});
        var buffer: [1024]u8 = undefined;
        const written = try tmp_dir.dir.readFile(testing.io, "app.log", &buffer);
        try testing.expect(std.mem.indexOf(u8, written, "to the file") != null);
        try testing.expectError(error.AlreadyExporting, config.apply(testing.io, tmp_dir.dir, settings));
    }
}

test "show writes text that reads back as the same settings" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();

    try config.show(&out.writer, Sectioned{});
    try testing.expectEqualStrings(
        ".{\n    .port = 80,\n    .log = .{\n        .level = .info,\n        .path = null,\n    },\n}\n",
        out.written(),
    );

    out.clearRetainingCapacity();
    const settings: Settings = .{ .port = 65, .server = .{ .retries = 5 } };
    try config.show(&out.writer, settings);
    const parsed = try zon.parse(Settings, testing.allocator, out.written(), .{});
    defer parsed.deinit();
    try testing.expectEqualDeep(settings, parsed.value);
}

/// Fails when `source` has a wrong key, lacks a key or gives a value that is not
/// the default of `T`. Each field of `T` is one section.
fn expectConfigFile(comptime T: type, source: []const u8) !void {
    const parsed = try zon.parse(T, testing.allocator, source, .{});
    defer parsed.deinit();
    try testing.expectEqualDeep(T{}, parsed.value);

    var document: zon.Document = try .init(testing.allocator, source);
    defer document.deinit();
    inline for (@typeInfo(T).@"struct".field_names, @typeInfo(T).@"struct".field_types) |section, Section| {
        inline for (@typeInfo(Section).@"struct".field_names) |key| {
            try testing.expect(document.has(section ++ "." ++ key));
        }
    }
}

test "each config.zon of a module agrees with its Settings type" {
    try expectConfigFile(
        struct { interface: config.Interface = .{} },
        @embedFile("../docs/config.zon"),
    );
    try expectConfigFile(
        struct { log: log.Settings = .{} },
        @embedFile("../../log/docs/config.zon"),
    );
    try expectConfigFile(
        struct { command_line: flags_module.Settings = .{} },
        @embedFile("../../flags/docs/config.zon"),
    );
    try expectConfigFile(
        struct { watch: Watcher.Settings = .{} },
        @embedFile("../../Io/docs/config.zon"),
    );
}
