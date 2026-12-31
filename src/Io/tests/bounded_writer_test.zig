const std = @import("std");
const stdx_io = @import("../io.zig");
const BoundedWriter = stdx_io.BoundedWriter;

const testing = std.testing;

test BoundedWriter {
    var out: BoundedWriter = .init(testing.allocator, try .of(1, .kib));
    defer out.deinit();

    try out.print("{d} items", .{3});
    try out.writeByte(',');
    try out.writeAll(" ok");

    try testing.expectEqualStrings("3 items, ok", out.written());
}

test "init allocates nothing" {
    var out: BoundedWriter = .init(testing.failing_allocator, .{ .bytes = 16 });
    defer out.deinit();

    try testing.expectEqualStrings("", out.written());
}

test "the limit is permitted, and one byte more is not" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 4 });
    defer out.deinit();

    try out.writer.writeAll("abcd");
    try testing.expectError(error.WriteFailed, out.writer.writeByte('e'));
    try testing.expectError(error.WriteFailed, out.writer.writeAll("e"));

    try testing.expectEqualStrings("abcd", out.written());
    try testing.expectEqual(@as(?BoundedWriter.Error, error.LimitExceeded), out.err);
    try testing.expectError(error.LimitExceeded, out.writeByte('e'));
    try testing.expectError(error.LimitExceeded, out.writeAll("e"));
    try testing.expectError(error.LimitExceeded, out.print("{c}", .{'e'}));
}

/// Writes a part, and then fails for a reason of its own.
const Broken = struct {
    pub fn format(_: Broken, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.writeAll("part");

        return error.WriteFailed;
    }
};

test "a failed print adds nothing" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 8 });
    defer out.deinit();
    try out.writeAll("abc");

    // The first parts fit, and the last one does not.
    try testing.expectError(error.LimitExceeded, out.print("{s}-{s}", .{ "de", "fghij" }));
    try testing.expectEqualStrings("abc", out.written());
    try testing.expectError(error.WriteFailed, out.print("{f}", .{Broken{}}));
    try testing.expectEqualStrings("abc", out.written());
}

test "a write that does not fit adds nothing" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 8 });
    defer out.deinit();

    try out.writer.writeAll("abc");
    try testing.expectError(error.WriteFailed, out.writer.writeAll("defghi"));

    try testing.expectEqualStrings("abc", out.written());
}

test "a limit of 0" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 0 });
    defer out.deinit();

    try out.writer.writeAll("");
    try testing.expectError(error.WriteFailed, out.writer.writeByte('a'));
}

test "splat writes" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 8 });
    defer out.deinit();

    try out.writer.splatByteAll('-', 3);
    try out.writer.splatBytesAll("ab", 2);
    try testing.expectError(error.WriteFailed, out.writer.splatByteAll('-', 2));
    try testing.expectError(error.WriteFailed, out.writer.splatByteAll('-', 1 << 40));

    try testing.expectEqualStrings("---abab", out.written());
}

test "a reader streams into it" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 8 });
    defer out.deinit();
    var reader: std.Io.Reader = .fixed("12345678");

    const count = try reader.streamRemaining(&out.writer);

    try testing.expectEqual(8, count);
    try testing.expectEqualStrings("12345678", out.written());
}

test "toOwnedSlice" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 64 });
    defer out.deinit();
    try out.writer.writeAll("body");

    const body = try out.toOwnedSlice();
    defer testing.allocator.free(body);

    try testing.expectEqualStrings("body", body);
    try testing.expectEqualStrings("", out.written());
    try out.writer.writeAll("next");
    try testing.expectEqualStrings("next", out.written());
}

test "clearRetainingCapacity" {
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 4 });
    defer out.deinit();
    try out.writer.writeAll("abcd");
    try testing.expectError(error.WriteFailed, out.writer.writeByte('e'));

    out.clearRetainingCapacity();

    try testing.expectEqual(null, out.err);
    try out.writer.writeAll("wxyz");
    try testing.expectEqualStrings("wxyz", out.written());
}

fn writeSome(gpa: std.mem.Allocator) !void {
    var out: BoundedWriter = .init(gpa, .{ .bytes = 4096 });
    defer out.deinit();

    for (0..64) |index| try out.print("line {d}\n", .{index});
    const bytes = try out.toOwnedSlice();
    gpa.free(bytes);
}

test "each allocation can fail" {
    try testing.checkAllAllocationFailures(testing.allocator, writeSome, .{});
}

fn fuzzWrites(context: void, smith: *testing.Smith) !void {
    _ = context;
    var out: BoundedWriter = .init(testing.allocator, .{ .bytes = 32 });
    defer out.deinit();
    var expected: [32]u8 = undefined;
    var expected_len: usize = 0;

    for (0..16) |_| {
        const count = smith.valueRangeAtMost(u8, 0, 12);
        const byte = smith.value(u8);
        const fits = count <= expected.len - expected_len;

        if (out.writer.splatByteAll(byte, count)) |_| {
            try testing.expect(fits);
            @memset(expected[expected_len..][0..count], byte);
            expected_len += count;
        } else |_| {
            try testing.expect(!fits);
            // A splat can add a part before it fails.
            expected_len = out.written().len;
            @memcpy(expected[0..expected_len], out.written());
        }
        try testing.expectEqualSlices(u8, expected[0..expected_len], out.written());
    }
}

test "fuzz: the writer stays below its limit" {
    try testing.fuzz({}, fuzzWrites, .{});
}

test "allocPrint" {
    const text = try stdx_io.allocPrint(testing.allocator, .b(8), "{d} items", .{3});
    defer testing.allocator.free(text);

    try testing.expectEqualStrings("3 items", text);
    try testing.expectError(
        error.LimitExceeded,
        stdx_io.allocPrint(testing.allocator, .b(6), "{d} items", .{3}),
    );
}

fn truncating(size_max: usize) BoundedWriter {
    return .initOptions(testing.allocator, .{
        .size_max = .{ .bytes = size_max },
        .on_full = .truncate,
    });
}

fn expectCut(size_max: usize, text: []const u8, expected: []const u8) !void {
    var out = truncating(size_max);
    defer out.deinit();

    try out.writeAll(text);

    try testing.expectEqualStrings(expected, out.written());
}

test "truncate" {
    try expectCut(8, "12345678", "12345678");
    try expectCut(8, "123456789", "12345...");
    try expectCut(3, "abcd", "...");
    try expectCut(2, "abcd", "..");
    try expectCut(0, "abcd", "");
    // The cut is in the middle of a character of 2 bytes and of 4 bytes.
    try expectCut(6, "ab\u{e9}cde", "ab...");
    try expectCut(8, "ab\u{1F600}cde", "ab...");
}

test "a truncated writer drops later writes" {
    var out = truncating(8);
    defer out.deinit();

    try out.writeAll("ab");
    try out.print("\u{e9}\u{e9}\u{e9}\u{e9}", .{});
    try testing.expect(out.truncated);
    const cut = "ab\u{e9}...";
    try testing.expectEqualStrings(cut, out.written());

    // There is a free byte below the limit, but no text can follow the marker.
    try out.writeByte('x');
    try out.writeAll("y");
    try out.print("{d} {d:>6.2}", .{ 12345, 1.5 });
    try out.writer.splatByteAll('-', 4);
    try testing.expectEqualStrings(cut, out.written());

    out.clearRetainingCapacity();
    try out.writeAll("new");
    try testing.expectEqualStrings("new", out.written());
}

test "truncate through print of numbers" {
    var out = truncating(6);
    defer out.deinit();

    try out.print("{d}{d:>9.3}", .{ 1234, 2.5 });

    try testing.expectEqualStrings("123...", out.written()[0..6]);
}

test "toOwnedSlice of a truncated writer" {
    var out = truncating(5);
    defer out.deinit();
    try out.writeAll("abcdefgh");

    const text = try out.toOwnedSlice();
    defer testing.allocator.free(text);

    try testing.expectEqualStrings("ab...", text);
    try testing.expect(!out.truncated);
}

test "writeJson and writeZon" {
    var out: BoundedWriter = .init(testing.allocator, .b(64));
    defer out.deinit();

    try out.writeJson(.{ .id = 7 });
    try out.writeByte(' ');
    try out.writeZon(.{ .port = 80 });

    try testing.expectEqualStrings("{\"id\":7} .{ .port = 80 }", out.written());
}

test "a value that does not fit is not cut" {
    var out = truncating(12);
    defer out.deinit();
    try out.writeAll("ok");

    try testing.expectError(error.LimitExceeded, out.writeJson(.{ .name = "a long name" }));
    try testing.expectError(error.LimitExceeded, out.writeZon(.{ .name = "a long name" }));

    try testing.expectEqualStrings("ok", out.written());
    try testing.expectEqual(.truncate, out.on_full);
}

test "writeAllOrFlush and printOrFlush send whole rows" {
    var sent: [64]u8 = undefined;
    var destination: std.Io.Writer = .fixed(&sent);
    var page: BoundedWriter = .init(testing.allocator, .b(10));
    defer page.deinit();

    try page.writeAllOrFlush(&destination, "aaaa\n");
    try page.writeAllOrFlush(&destination, "bbbb\n");
    try testing.expectEqualStrings("", destination.buffered());

    try page.printOrFlush(&destination, "{s}\n", .{"cccc"});
    try testing.expectEqualStrings("aaaa\nbbbb\n", destination.buffered());
    try testing.expectEqualStrings("cccc\n", page.written());

    try page.flushTo(&destination);
    try testing.expectEqualStrings("aaaa\nbbbb\ncccc\n", destination.buffered());
    try testing.expectEqualStrings("", page.written());
}

test "a row over the limit changes nothing" {
    var sent: [64]u8 = undefined;
    var destination: std.Io.Writer = .fixed(&sent);
    var page = truncating(4);
    defer page.deinit();
    try page.writeAll("ab");

    try testing.expectError(error.LimitExceeded, page.writeAllOrFlush(&destination, "abcde"));
    try testing.expectError(error.LimitExceeded, page.printOrFlush(&destination, "{d}", .{12345}));

    try testing.expectEqualStrings("ab", page.written());
    try testing.expectEqualStrings("", destination.buffered());
}

test "a destination that fails keeps the text" {
    var sent: [1]u8 = undefined;
    var destination: std.Io.Writer = .fixed(&sent);
    var page: BoundedWriter = .init(testing.allocator, .b(4));
    defer page.deinit();
    try page.writeAll("abcd");

    try testing.expectError(error.WriteFailed, page.writeAllOrFlush(&destination, "e"));

    try testing.expectEqualStrings("abcd", page.written());
}

fn fuzzTruncate(context: void, smith: *testing.Smith) !void {
    _ = context;
    const size_max = smith.valueRangeAtMost(u8, 0, 24);
    var out = truncating(size_max);
    defer out.deinit();

    for (0..16) |_| {
        try out.writer.splatByteAll(smith.value(u8), smith.valueRangeAtMost(u8, 0, 12));
        try testing.expect(out.written().len <= size_max);
    }
}

test "fuzz: a truncating writer stays below its limit" {
    try testing.fuzz({}, fuzzTruncate, .{});
}
