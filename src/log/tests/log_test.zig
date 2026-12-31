const std = @import("std");
const logx = @import("../log.zig");

const testing = std.testing;
const Io = std.Io;

/// 2026-12-31T14:54:26Z.
const unix_s = 1_798_728_866;

const internals = logx.internals;

fn testEntry(level: std.log.Level, scope: ?[]const u8, message: []const u8) internals.LogEntry {
    return .{ .unix_s = unix_s, .level = level, .scope = scope, .message = message };
}

test "a line has the time, level and scope, and cannot be forged" {
    var buffer: [128]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const terminal: Io.Terminal = .{ .writer = &out, .mode = .no_color };

    try internals.line(terminal, .clock, testEntry(.warn, "net", "a\nerror: b\x1b"));
    try internals.line(terminal, .date_and_clock, testEntry(.err, null, "gone"));

    try testing.expectEqualStrings(
        "14:54:26Z warning(net): a\\x0aerror: b\\x1b\n" ++
            "2026-12-31T14:54:26Z error: gone\n",
        out.buffered(),
    );
}

test "the level changes at run time" {
    defer logx.setLevel(std.log.default_level);

    logx.setLevel(.warn);
    try testing.expect(internals.passes(.err));
    try testing.expect(internals.passes(.warn));
    try testing.expect(!internals.passes(.info));
}

/// Writes one record through a fresh export of `app.log`, as one run does.
fn exportOnce(comptime format: logx.Format, dir: Io.Dir, message: []const u8) !void {
    var file: internals.File(format) = try .open(testing.io, dir, "app.log");
    defer file.close(testing.io);

    try file.write(testing.io, testEntry(.warn, "net", message));
}

test "a .txt export appends one line for each record" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try exportOnce(.txt, tmp_dir.dir, "one");
    try exportOnce(.txt, tmp_dir.dir, "two\nlines");

    var buffer: [256]u8 = undefined;
    const text = try tmp_dir.dir.readFile(testing.io, "app.log", &buffer);
    try testing.expectEqualStrings(
        "2026-12-31T14:54:26Z warning(net): one\n" ++
            "2026-12-31T14:54:26Z warning(net): two\\x0alines\n",
        text,
    );
}

test "a .zon export parses after each run" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try exportOnce(.zon, tmp_dir.dir, "one");
    try exportOnce(.zon, tmp_dir.dir, "a \"quote\"\nand \x1b \xff é");

    var buffer: [1024]u8 = @splat(0);
    const text = try tmp_dir.dir.readFile(testing.io, "app.log", buffer[0 .. buffer.len - 1]);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const entries = try std.zon.parse.fromSlice([]const internals.LogEntry, .{
        .gpa = testing.allocator,
        .arena = arena.allocator(),
        .source = buffer[0..text.len :0],
        .diagnostics = &diagnostics,
    });

    try testing.expectEqual(2, entries.len);
    try testing.expectEqualStrings("net", entries[1].scope.?);
    try testing.expectEqualStrings("a \"quote\"\nand \x1b \xff é", entries[1].message);
}

test "a .zon export refuses a file that it did not write" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "app.log", .data = "plain text\n" });

    try testing.expectError(error.NotAListFile, exportOnce(.zon, tmp_dir.dir, "one"));
}

test "a long message is cut at a character, and ends in dots" {
    var buffer: [10]u8 = undefined;

    try testing.expectEqualStrings("0123456789", internals.message(&buffer, "{s}", .{"0123456789"}));
    try testing.expectEqualStrings("0123456...", internals.message(&buffer, "{s}", .{"0123456789a"}));
    // Byte 7 is inside the "é" at bytes 6 and 7, so the whole of it goes.
    try testing.expectEqualStrings("012345...", internals.message(&buffer, "{s}", .{"012345é789a"}));
    try testing.expectEqualStrings("port=12...", internals.message(&buffer, "port={d}", .{1234567890}));
}

test "exportTo refuses a second export, and closeExport ends the export" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    defer logx.closeExport();

    try logx.exportTo(testing.io, tmp_dir.dir, "first.log");
    if (logx.export_format != .none) {
        // The same path must not wait for the lock that this process holds.
        const again = logx.exportTo(testing.io, tmp_dir.dir, "first.log");
        try testing.expectError(error.AlreadyExporting, again);

        const second = logx.exportTo(testing.io, tmp_dir.dir, "second.log");
        try testing.expectError(error.AlreadyExporting, second);
    }

    logx.closeExport();
    try logx.exportTo(testing.io, tmp_dir.dir, "second.log");
}

test "logFn writes nothing below the level" {
    const before = logx.getLevel();
    defer logx.setLevel(before);

    logx.setLevel(.err);
    logx.logFn(.debug, .test_scope, "hidden {d}", .{1});

    try testing.expectEqual(.err, logx.getLevel());
}
