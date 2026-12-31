//! The config file of `mutate`, such as `mutate.zon`. It uses `std.zon` only, so
//! that `zig run tools/mutate/mutate.zig` also works.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The settings that stay the same between runs. Zero means automatic.
pub const Config = struct {
    jobs: usize = 0,
    builds: usize = 0,
    /// In MB.
    memory: u64 = 0,
    optimize: enum { debug, safe } = .debug,
    one_per_line: bool = false,
};

/// Parses the text of a config file. `diagnostics` says what is wrong with it.
/// Use an arena, which also owns the memory of `diagnostics`.
pub fn parse(
    arena: Allocator,
    source: [:0]const u8,
    diagnostics: *std.zon.parse.Diagnostics,
) error{ OutOfMemory, ParseZon }!Config {
    return std.zon.parse.fromSlice(Config, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = diagnostics,
    });
}

const testing = std.testing;

fn expectConfig(expected: Config, source: [:0]const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;

    try testing.expectEqualDeep(expected, try parse(arena.allocator(), source, &diagnostics));
}

test "a setting that the file leaves out keeps its default" {
    try expectConfig(.{ .jobs = 3, .optimize = .safe }, ".{ .jobs = 3, .optimize = .safe }");
}

test "a misspelled setting is an error" {
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .job = 3 }"));
}

// `mutate.zon` is written by hand, so this finds a setting that is absent or out of date.
test "mutate.zon changes nothing, and shows each setting with its default" {
    const text = @embedFile("mutate.zon");
    try expectConfig(.{}, text);

    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(testing.allocator);
    var shown: usize = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const is_setting = std.mem.startsWith(u8, line, "    // .") and std.mem.endsWith(u8, line, ",");
        if (is_setting) shown += 1;
        try source.appendSlice(testing.allocator, if (is_setting) line["    // ".len..] else line);
        try source.append(testing.allocator, '\n');
    }

    try testing.expectEqual(@typeInfo(Config).@"struct".field_names.len, shown);
    const uncommented = try testing.allocator.dupeSentinel(u8, source.items, 0);
    defer testing.allocator.free(uncommented);
    try expectConfig(.{}, uncommented);
}
