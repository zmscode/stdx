const std = @import("std");
const BoundedWriter = @import("../BoundedWriter.zig");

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
