//! Crashes a child process, and reads the events that it wrote.

const std = @import("std");
const builtin = @import("builtin");
const child_options = @import("child_options");
const stdx = @import("stdx");
const testing = std.testing;

const io = testing.io;
const dump_name = "dump.json";

/// What a child left behind.
const Crash = struct {
    arena: std.heap.ArenaAllocator,
    term: std.process.Child.Term,
    stderr: []const u8,
    /// The dump file, or `null` when the child made none.
    dump: ?[]const u8,

    fn deinit(crash: *Crash) void {
        crash.arena.deinit();
    }
};

fn run(mode: []const u8) !Crash {
    // The child uses POSIX signals.
    if (builtin.os.tag == .windows) return error.SkipZigTest;

    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    errdefer arena.deinit();
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();

    const child = try std.Io.Dir.cwd().realPathFileAlloc(io, child_options.crash_child, arena.allocator());
    const result = try std.process.run(arena.allocator(), io, .{
        .argv = &.{ child, mode, dump_name },
        .cwd = .{ .dir = directory.dir },
    });
    const dump = directory.dir.readFileAlloc(io, dump_name, arena.allocator(), .unlimited) catch |err| switch (err) {
        error.FileNotFound => null,
        else => |other| return other,
    };
    return .{ .arena = arena, .term = result.term, .stderr = result.stderr, .dump = dump };
}

/// One event of the dump.
const Event = struct { ph: []const u8, name: []const u8, ts: f64, tid: u64 };

/// The number of events in `dump` with this phase and name.
fn count(crash: *Crash, phase: []const u8, name: []const u8) !usize {
    const parsed = try stdx.json.parse(
        struct { traceEvents: []const Event },
        crash.arena.allocator(),
        crash.dump orelse return error.NoDump,
        .{ .ignore_unknown_fields = true },
    );
    var total: usize = 0;
    for (parsed.traceEvents) |event| {
        if (std.mem.eql(u8, event.ph, phase) and std.mem.eql(u8, event.name, name)) total += 1;
    }
    return total;
}

/// Checks that the std handler still ran, and then the dump.
fn expectDump(crash: *Crash, message: []const u8) !void {
    try testing.expect(crash.term != .exited);
    try testing.expect(std.mem.find(u8, crash.stderr, message) != null);
    if (!child_options.trace) return testing.expectEqual(null, crash.dump);

    try testing.expectEqual(1, try count(crash, "B", "outer"));
    try testing.expectEqual(1, try count(crash, "E", "outer"));
    try testing.expectEqual(1, try count(crash, "i", "before the crash"));
}

test "a panic writes the dump" {
    var crash = try run("panic");
    defer crash.deinit();
    try expectDump(&crash, "panic: boom");
}

test "a failed assertion writes the dump" {
    if (builtin.mode == .fast or builtin.mode == .small) return error.SkipZigTest;
    var crash = try run("assert");
    defer crash.deinit();
    try expectDump(&crash, "reached unreachable code");
}

test "a segmentation fault writes the dump" {
    var crash = try run("segfault");
    defer crash.deinit();
    try expectDump(&crash, "at address 0x8");
}

test "a segmentation fault on a thread writes the events of both threads" {
    var crash = try run("thread_segfault");
    defer crash.deinit();
    try expectDump(&crash, "at address 0x8");
    if (child_options.trace) try testing.expectEqual(1, try count(&crash, "E", "worker"));
}

test "threads that panic together leave one whole dump" {
    var crash = try run("threads");
    defer crash.deinit();
    try expectDump(&crash, "panic: boom");
    if (child_options.trace) try testing.expectEqual(4, try count(&crash, "B", "worker"));
}

test "a panic during the dump does not start a second dump" {
    var crash = try run("dump_panic");
    defer crash.deinit();
    try testing.expect(crash.term != .exited);
    if (!child_options.trace) return;

    try testing.expectEqual(1, std.mem.count(u8, crash.stderr, "the dump starts"));
    try testing.expect(std.mem.find(u8, crash.stderr, "a panic during the dump") != null);
}

test "no crash path gives no dump" {
    var crash = try run("no_path");
    defer crash.deinit();
    try testing.expectEqual(null, crash.dump);
    try testing.expect(std.mem.find(u8, crash.stderr, "panic: boom") != null);
}
