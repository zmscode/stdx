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

const Parts = struct {
    count: usize = 0,
    out: [32]u8 = undefined,
    out_len: usize = 0,
    err_len: usize = 0,

    fn take(parts: *Parts, stream: process.Stream, bytes: []const u8) std.Io.Cancelable!void {
        parts.count += 1;
        switch (stream) {
            .stdout => {
                @memcpy(parts.out[parts.out_len..][0..bytes.len], bytes);
                parts.out_len += bytes.len;
            },
            .stderr => parts.err_len += bytes.len,
        }
    }

    fn refuse(_: *Parts, _: process.Stream, _: []const u8) std.Io.Cancelable!void {
        return error.Canceled;
    }
};

test "it gives the output in parts, as it comes" {
    if (comptime !is_supported) return error.SkipZigTest;

    var parts: Parts = .{};
    const argv: []const []const u8 = &.{ "sh", "-c", "echo one; sleep 0.2; echo two; echo err >&2" };
    var result = try process.runStreaming(testing.allocator, io, argv, .{ .stderr = .discard }, &parts, Parts.take);
    defer result.deinit(testing.allocator);

    try testing.expect(parts.count >= 2);
    try testing.expectEqualStrings("one\ntwo\n", parts.out[0..parts.out_len]);
    try testing.expectEqualStrings("one\ntwo\n", result.stdout);
    try testing.expectEqual(4, parts.err_len);
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectError(error.Canceled, process.runStreaming(testing.allocator, io, argv, .{}, &parts, Parts.refuse));
}

test "a cancel with stop_children also stops the programs of the program" {
    if (comptime !is_supported) return error.SkipZigTest;
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    var path_buffer: [128]u8 = undefined;
    const path = try std.fmt.bufPrint(&path_buffer, ".zig-cache/tmp/{s}", .{directory.sub_path});

    var parts: Parts = .{};
    const argv: []const []const u8 = &.{ "sh", "-c", "(sleep 0.5; : > late) & echo go; wait" };
    const options: process.RunOptions = .{ .cwd = path, .stop_children = true };
    try testing.expectError(error.Canceled, process.runStreaming(testing.allocator, io, argv, options, &parts, Parts.refuse));

    try io.sleep(.fromSeconds(1), .awake);
    try testing.expectError(error.FileNotFound, directory.dir.access(io, "late", .{}));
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

/// The number of signals that `onTestSignal` got.
var test_signal_count: std.atomic.Value(u32) = .init(0);

fn onTestSignal(_: std.posix.SIG) callconv(.c) void {
    _ = test_signal_count.fetchAdd(1, .seq_cst);
}

/// Sends `SIGINT` to this process from a program with a limit, while `handler`
/// handles it. Checks that `run` puts the handler back.
fn runInterrupt(handler: ?std.posix.Sigaction.handler_fn, script: []const u8) !process.RunResult {
    const action: std.posix.Sigaction = .{
        .handler = .{ .handler = handler },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    var old: std.posix.Sigaction = undefined;
    std.posix.sigaction(.INT, &action, &old);
    defer std.posix.sigaction(.INT, &old, null);

    const result = try runScript(script, .{ .timeout = .fromSeconds(20) });
    var after: std.posix.Sigaction = undefined;
    std.posix.sigaction(.INT, null, &after);
    try testing.expectEqual(handler, after.handler.handler);

    return result;
}

test "a signal to the caller stops the program, then reaches the handler" {
    if (comptime !is_supported) return error.SkipZigTest;

    test_signal_count.store(0, .seq_cst);
    var result = try runInterrupt(onTestSignal, "kill -INT $PPID; sleep 30; echo late");
    defer result.deinit(testing.allocator);

    try testing.expectEqual(.KILL, result.status.signalled);
    try testing.expectEqualStrings("", result.stdout);
    try testing.expectEqual(1, test_signal_count.load(.seq_cst));
}

test "a signal that the caller ignores does not stop the program" {
    if (comptime !is_supported) return error.SkipZigTest;

    var result = try runInterrupt(std.posix.SIG.IGN, "kill -INT $PPID; echo done");
    defer result.deinit(testing.allocator);

    try testing.expect(result.ok());
    try testing.expectEqualStrings("done\n", result.stdout);
}

test "an error stops the program and its children" {
    if (comptime !is_supported) return error.SkipZigTest;

    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    var buffer: [128]u8 = undefined;
    const path = try std.fmt.bufPrint(&buffer, ".zig-cache/tmp/{s}", .{folder.sub_path});

    // The program ignores `SIGTERM`, and its child would write a file later.
    const failed = runScript("trap '' TERM; (sleep 1; : > late) & echo 123456789; sleep 30", .{
        .cwd = path,
        .capture_size_max = .b(4),
        .timeout = .fromSeconds(20),
    });
    try testing.expectError(error.StreamTooLong, failed);

    try io.sleep(.fromSeconds(2), .awake);
    try testing.expectError(error.FileNotFound, folder.dir.access(io, "late", .{}));
}
