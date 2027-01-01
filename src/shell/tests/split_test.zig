const std = @import("std");
const shell = @import("../shell.zig");

const testing = std.testing;
const Dialect = shell.Dialect;

fn expectWords(dialect: Dialect, text: []const u8, expected: []const []const u8) !void {
    var words = try shell.split(testing.allocator, dialect, text);
    defer words.deinit(testing.allocator);

    try testing.expectEqual(expected.len, words.items.len);
    for (expected, words.items) |want, got| try testing.expectEqualStrings(want, got);
}

test "split reads spaces, quotes and escapes" {
    try expectWords(.posix, "", &.{});
    try expectWords(.posix, "  a  b\t c\n", &.{ "a", "b", "c" });
    try expectWords(.posix, "'a b' \"c \\\" \\$ \\d\" e\\ f ''", &.{ "a b", "c \" $ \\d", "e f", "" });
    try expectWords(.posix, "a\\\nb $'x' $HOME *", &.{ "ab", "$x", "$HOME", "*" });
    try expectWords(.bash, "$'a\\tb\\x41\\'\\q'", &.{"a\tbA'\\q"});
    try expectWords(.fish, "'a\\'b\\\\' x\\ty \\X41", &.{ "a'b\\", "x\ty", "A" });
}

test "split finds a quote or an escape with no end" {
    for ([_][]const u8{ "'a", "\"a", "a\\", "\"a\\" }) |text| {
        const result = shell.split(testing.allocator, .posix, text);
        try testing.expectError(error.Unterminated, result);
    }
}

test "split gives back what quote wrote, for random bytes" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();

    for (0..2000) |_| {
        var bytes: [24]u8 = undefined;
        const len = random.uintAtMost(usize, bytes.len);
        for (bytes[0..len]) |*byte| byte.* = random.intRangeAtMost(u8, 1, 255);

        inline for (.{ Dialect.posix, Dialect.bash, Dialect.fish }) |dialect| {
            var buffer: [512]u8 = undefined;
            var out: std.Io.Writer = .fixed(&buffer);
            try shell.quote(dialect, &out, bytes[0..len]);
            try expectWords(dialect, out.buffered(), &.{bytes[0..len]});
        }
    }
}

test "the real shells read back what quote wrote" {
    const value = "a b'c\"d\\e\tf\ng $HOME `x` * ; | & ~ =ls #\x01\x7f é";
    const shells = [_]struct { argv: []const []const u8, dialect: Dialect }{
        .{ .argv = &.{ "sh", "-c" }, .dialect = .posix },
        .{ .argv = &.{ "bash", "-c" }, .dialect = .bash },
        .{ .argv = &.{ "zsh", "-f", "-c" }, .dialect = .bash },
        .{ .argv = &.{ "fish", "--no-config", "-c" }, .dialect = .fish },
    };

    for (shells) |each| {
        var script: std.Io.Writer.Allocating = .init(testing.allocator);
        defer script.deinit();
        try script.writer.writeAll("printf %s ");
        try shell.quote(each.dialect, &script.writer, value);

        var argv: [4][]const u8 = undefined;
        @memcpy(argv[0..each.argv.len], each.argv);
        argv[each.argv.len] = script.written();
        const result = std.process.run(testing.allocator, testing.io, .{
            .argv = argv[0 .. each.argv.len + 1],
        }) catch |err| switch (err) {
            // A computer without this shell.
            error.FileNotFound => continue,
            // lint:allow switch_else: every other error fails the test
            else => return err,
        };
        defer testing.allocator.free(result.stdout);
        defer testing.allocator.free(result.stderr);

        try testing.expectEqualStrings(value, result.stdout);
    }
}

fn lookup(_: void, name: []const u8) ?[]const u8 {
    return if (std.mem.eql(u8, name, "A")) "1" else null;
}

test "expand changes known names only" {
    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try shell.expand(&out, "$A ${A}x $B ${B} $1 $ ${A $", {}, lookup);

    try testing.expectEqualStrings("1 1x $B ${B} $1 $ ${A $", out.buffered());
}

test "a command, an export line and the dialect of a path" {
    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try shell.writeCommand(.posix, &out, &.{ "rm", "my notes" });
    try out.writeByte('\n');
    try shell.writeExport(.posix, &out, "A_1", "x y");
    try shell.writeExport(.fish, &out, "B", "z");
    try testing.expectEqualStrings("rm 'my notes'\nexport A_1='x y'\nset -gx B 'z'\n", out.buffered());

    try testing.expectError(error.InvalidName, shell.writeExport(.posix, &out, "a;b", ""));
    try testing.expectError(error.InvalidName, shell.writeExport(.posix, &out, "1a", ""));
    try testing.expectEqual(.fish, Dialect.fromPath("/opt/homebrew/bin/fish"));
    try testing.expectEqual(.bash, Dialect.fromPath("zsh"));
    try testing.expectEqual(null, Dialect.fromPath("/bin/nu"));
    try testing.expect(shell.needsQuotes(.posix, ""));
    try testing.expect(!shell.needsQuotes(.posix, "a.txt"));
}

/// The output of a script in a shell, or null when the computer has no such shell.
fn runShell(argv: []const []const u8) !?[]u8 {
    const result = std.process.run(testing.allocator, testing.io, .{ .argv = argv }) catch |err|
        switch (err) {
            error.FileNotFound => return null,
            // lint:allow switch_else: every other error fails the test
            else => return err,
        };
    testing.allocator.free(result.stderr);
    return result.stdout;
}

test "split reads the number and control escapes as fish does" {
    const escapes = [_][]const u8{
        "\\u00e9", "\\u41", "\\U0001F600", "\\u20acz",
        "\\101",   "\\7x",  "\\x41",       "\\X4",
        "a\\cib",  "\\e",
    };
    for (escapes) |text| {
        var words = try shell.split(testing.allocator, .fish, text);
        defer words.deinit(testing.allocator);

        var script_buffer: [64]u8 = undefined;
        const script = try std.fmt.bufPrint(&script_buffer, "printf %s {s}", .{text});
        const output = try runShell(&.{ "fish", "--no-config", "-c", script }) orelse return;
        defer testing.allocator.free(output);

        try testing.expectEqualStrings(output, words.items[0]);
    }
}

test "split reads the number escapes of bash" {
    try expectWords(.bash, "$'\\101\\x42\\u00e9\\ci'", &.{"AB\xc3\xa9\t"});
    // With no correct value, the escape stays as text.
    try expectWords(.bash, "$'\\uzz\\c1'", &.{"\\uzz\\c1"});
    try expectWords(.fish, "\\ud800", &.{"ud800"});
}

test "word prints with a format string" {
    var buffer: [64]u8 = undefined;
    const text = try std.fmt.bufPrint(&buffer, "cd {f}", .{shell.word(.posix, "a b")});

    try testing.expectEqualStrings("cd 'a b'", text);
}

test "the real shells read the list and unset lines" {
    const shells = [_]struct { argv: []const []const u8, dialect: Dialect }{
        .{ .argv = &.{ "sh", "-c" }, .dialect = .posix },
        .{ .argv = &.{ "bash", "-c" }, .dialect = .bash },
        .{ .argv = &.{ "fish", "--no-config", "-c" }, .dialect = .fish },
    };

    for (shells) |each| {
        var script: std.Io.Writer.Allocating = .init(testing.allocator);
        defer script.deinit();
        const out = &script.writer;
        try shell.writeExport(each.dialect, out, "GONE", "x");
        try shell.writeUnset(each.dialect, out, "GONE");
        try shell.writeList(each.dialect, out, "ITEMS", &.{ "a b", "c'd" });
        try out.writeAll("env | grep -E '^(GONE|ITEMS)='");

        var argv: [4][]const u8 = undefined;
        @memcpy(argv[0..each.argv.len], each.argv);
        argv[each.argv.len] = script.written();
        const output = try runShell(argv[0 .. each.argv.len + 1]) orelse continue;
        defer testing.allocator.free(output);

        try testing.expectEqualStrings("ITEMS=a b:c'd\n", output);
    }
}

test "a list and an unset line refuse bad input" {
    var buffer: [64]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);

    try testing.expectError(error.InvalidItem, shell.writeList(.posix, &out, "A", &.{"a:b"}));
    try testing.expectError(error.InvalidName, shell.writeList(.fish, &out, "a b", &.{}));
    try testing.expectError(error.InvalidName, shell.writeUnset(.posix, &out, "a;b"));
    try testing.expectEqualStrings("", out.buffered());
}
