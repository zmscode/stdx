const std = @import("std");
const builtin = @import("builtin");
const process = @import("../process.zig");

const testing = std.testing;
const io = testing.io;
const is_supported = builtin.os.tag == .linux or builtin.os.tag.isDarwin();

fn runScript(script: []const u8, options: process.RunOptions) !process.RunResult {
    return process.run(testing.allocator, io, &.{ "sh", "-c", script }, options);
}

test "it captures both streams and the exit code" {
    if (comptime !is_supported) return error.SkipZigTest;

    var result = try runScript("echo out; echo err >&2; exit 3", .{});
    defer result.deinit(testing.allocator);

    try testing.expect(!result.ok());
    try testing.expectEqual(3, result.status.exited);
    try testing.expectEqualStrings("out\n", result.stdout);
    try testing.expectEqualStrings("err\n", result.stderr);
    try testing.expect(result.duration.nanoseconds > 0);
    try testing.expect(result.memory_peak.?.bytes > 0);
}

test "it gives input, and takes the folder and one stream only" {
    if (comptime !is_supported) return error.SkipZigTest;

    var result = try runScript("pwd; cat", .{ .input = "text", .cwd = "/", .stderr = .ignore });
    defer result.deinit(testing.allocator);

    try testing.expect(result.ok());
    try testing.expectEqualStrings("/\ntext", result.stdout);
    try testing.expectEqualStrings("", result.stderr);
}

test "a program that does not read its input still ends" {
    if (comptime !is_supported) return error.SkipZigTest;

    const input: [1 << 20]u8 = @splat('x');
    var result = try runScript("exit 0", .{ .input = &input });
    defer result.deinit(testing.allocator);

    try testing.expect(result.ok());
}

test "the timeout stops the program and its children" {
    if (comptime !is_supported) return error.SkipZigTest;

    var result = try runScript("sleep 30; echo late", .{ .timeout = .fromMilliseconds(100) });
    defer result.deinit(testing.allocator);

    try testing.expectEqual(.timed_out, result.status);
    try testing.expect(result.duration.toSeconds() < 10);
    try testing.expectEqualStrings("", result.stdout);
}

test "the memory limit stops the program" {
    if (comptime !is_supported) return error.SkipZigTest;

    var result = try runScript("sleep 30", .{
        .memory_size_max = .b(1),
        .timeout = .fromSeconds(20),
    });
    defer result.deinit(testing.allocator);

    try testing.expectEqual(.memory_exceeded, result.status);
}

test "a signal, a long stream and a missing program" {
    if (comptime !is_supported) return error.SkipZigTest;

    var result = try runScript("kill -KILL $$", .{});
    defer result.deinit(testing.allocator);
    try testing.expectEqual(.KILL, result.status.signalled);

    const long = runScript("echo 123456789", .{ .capture_size_max = .b(4) });
    try testing.expectError(error.StreamTooLong, long);

    const missing = process.run(testing.allocator, io, &.{"stdx-no-such-program"}, .{});
    try testing.expectError(error.FileNotFound, missing);
}

test "it reports the processor time" {
    if (comptime !is_supported) return error.SkipZigTest;

    // The loop needs much more processor time than one tick of the system.
    var result = try runScript("i=0; while [ $i -lt 200000 ]; do i=$((i+1)); done", .{});
    defer result.deinit(testing.allocator);

    try testing.expect(result.ok());
    const user = result.cpu_user.?.nanoseconds;
    const system = result.cpu_system.?.nanoseconds;
    try testing.expect(user > 0);
    try testing.expect(system >= 0);
    // One thread cannot use more processor time than the time that passed.
    try testing.expect(user + system <= result.duration.nanoseconds + std.time.ns_per_s / 10);
}

test "discard reads a stream of any length, and gives the program a pipe" {
    if (comptime !is_supported) return error.SkipZigTest;

    // 4 MiB is far more than the limit of a capture, and than a pipe holds.
    var result = try runScript(
        \\dd if=/dev/zero bs=65536 count=64 2>/dev/null
        \\dd if=/dev/zero bs=65536 count=64 >&2 2>/dev/null
        \\[ -p /dev/stdout ] && echo pipe >&2
    , .{ .stdout = .discard, .capture_size_max = .mib(8) });
    defer result.deinit(testing.allocator);

    try testing.expect(result.ok());
    try testing.expectEqualStrings("", result.stdout);
    try testing.expect(std.mem.endsWith(u8, result.stderr, "pipe\n"));

    var both = try runScript("echo 123456789; echo 123456789 >&2", .{
        .stdout = .discard,
        .stderr = .discard,
        .capture_size_max = .b(1),
    });
    defer both.deinit(testing.allocator);
    try testing.expect(both.ok());
    try testing.expectEqualStrings("", both.stderr);
}
