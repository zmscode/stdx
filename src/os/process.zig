//! Runs a different program, and measures it: time, peak memory and limits.
//!
//! ```zig
//! var result = try stdx.os.run(gpa, io, &.{ "zig", "version" }, .{});
//! defer result.deinit(gpa);
//!
//! if (result.ok()) std.log.info("{s} in {d} ms", .{ result.stdout, result.duration.toMilliseconds() });
//! ```

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const ByteSize = @import("../mem/mem.zig").ByteSize;
const footprint = @import("footprint.zig").footprint;
const Slot = @import("signal_guard.zig").Slot;

/// The time between two looks at a program that has a limit.
const watch_interval: Io.Duration = .fromMilliseconds(5);

/// Where the text of one stream of the program goes.
pub const Output = enum {
    /// Into `RunResult`.
    capture,
    /// To the same stream of this program, as it comes.
    inherit,
    /// Nowhere. The program writes to `/dev/null`.
    ignore,
    /// Through a pipe to this program, which reads the bytes and does not keep
    /// them. There is no size limit. Some programs do less work when their
    /// output is `/dev/null`, so use this to measure a program.
    discard,
};

/// The stream that a text came from.
pub const Stream = enum { stdout, stderr };

/// How to run the program. Each field has a default.
pub const RunOptions = struct {
    /// The folder that the program starts in. Null is the folder of this program.
    cwd: ?[]const u8 = null,
    /// The environment of the program. Null is the environment of this program.
    environ_map: ?*const std.process.Environ.Map = null,
    /// The text that the program reads from its standard input. Null gives no input.
    input: ?[]const u8 = null,
    /// Where the standard output goes.
    stdout: Output = .capture,
    /// Where the standard error goes.
    stderr: Output = .capture,
    /// The most bytes to capture from each stream.
    capture_size_max: ByteSize = .mib(16),
    /// The longest time that the program can run. Null sets no limit.
    timeout: ?Io.Duration = null,
    /// The most memory that the program can use. Null sets no limit.
    memory_size_max: ?ByteSize = null,
    /// Gives the program its own process group, as a limit does, so that a cancel
    /// of `run` also stops the programs that it started.
    stop_children: bool = false,
};

/// How the program ended.
pub const Status = union(enum) {
    /// It stopped by itself, with this exit code.
    exited: u8,
    /// A signal stopped it, for example at a crash.
    signalled: std.posix.SIG,
    /// It ran longer than `timeout`, and `run` stopped it.
    timed_out,
    /// It used more than `memory_size_max`, and `run` stopped it.
    memory_exceeded,
    /// The system gave a state that has no other tag.
    unknown,
};

/// What `run` found. Free it with `deinit`.
pub const RunResult = struct {
    /// How the program ended.
    status: Status,
    /// The captured standard output. Empty unless the option is `.capture`.
    stdout: []u8,
    /// The captured standard error. Empty unless the option is `.capture`.
    stderr: []u8,
    /// The time from the start of the program to its end.
    duration: Io.Duration,
    /// The most resident memory that the system reports for the program. Null
    /// when the system gives no number.
    memory_peak: ?ByteSize,
    /// The processor time that the program used in user code. It includes the
    /// programs that it started and waited for. Null when the system gives no
    /// number. Threads add up, so it can be longer than `duration`.
    cpu_user: ?Io.Duration,
    /// The processor time that the system used for the program, with the same
    /// rules as `cpu_user`.
    cpu_system: ?Io.Duration,

    /// Whether the program stopped by itself with exit code 0.
    ///
    /// ```zig
    /// if (!result.ok()) std.log.err("{s}", .{result.stderr});
    /// ```
    pub fn ok(
        /// The result.
        result: RunResult,
    ) bool {
        return result.status == .exited and result.status.exited == 0;
    }

    /// Frees the captured text.
    ///
    /// ```zig
    /// defer result.deinit(gpa);
    /// ```
    pub fn deinit(
        /// The result.
        result: *RunResult,
        /// The allocator that `run` got.
        gpa: Allocator,
    ) void {
        gpa.free(result.stdout);
        gpa.free(result.stderr);
        result.* = undefined;
    }
};

/// Why a program could not run. A program that fails is not an error: read
/// `RunResult.status`.
pub const RunError = std.process.SpawnError || Io.File.MultiReader.UnendingError ||
    Io.Timeout.Error || Io.ConcurrentError || std.process.Child.WaitError || error{
    /// A stream is longer than `capture_size_max`.
    StreamTooLong,
};

/// Stops a program that passes a limit. It runs beside the reader of its output.
const Watch = struct {
    /// The process to look at. With a limit, it leads a process group.
    pid: std.posix.pid_t,
    start: Io.Timestamp,
    timeout: ?Io.Duration,
    memory_size_max: ?ByteSize,
    /// Why the watch stopped the program, or null.
    stopped: ?Status = null,

    fn run(watch: *Watch, io: Io) Io.Cancelable!void {
        // The caller cancels this task when the program ends.
        while (watch.stopped == null) {
            try io.sleep(watch_interval, .awake);
            const elapsed = watch.start.durationTo(.now(io, .awake));
            if (watch.timeout) |limit| {
                if (elapsed.nanoseconds >= limit.nanoseconds) watch.stopped = .timed_out;
            }
            if (watch.memory_size_max) |limit| {
                if (footprint(io, watch.pid) > limit.bytes) watch.stopped = .memory_exceeded;
            }
        }
        // The negative number is the whole group, so the children of the program
        // stop too. A failure means that they ended already.
        std.posix.kill(-watch.pid, .KILL) catch {};
    }
};

/// Starts the task that writes the input of `child`.
fn startInput(
    io: Io,
    child: *std.process.Child,
    text: []const u8,
) Io.ConcurrentError!Io.Future(void) {
    const task = try io.concurrent(writeInput, .{ io, child.stdin.?, text });
    // The task closes the pipe.
    child.stdin = null;

    return task;
}

/// Writes the input of the program, then closes the pipe.
fn writeInput(io: Io, pipe: Io.File, text: []const u8) void {
    defer pipe.close(io);
    // A program can end before it reads all of its input. That is not a failure.
    pipe.writeStreamingAll(io, text) catch {};
}

/// Runs a program to its end.
///
/// With `timeout`, `memory_size_max` or `stop_children`, the program gets its own
/// process group, so that `run` can stop it with its children. The memory limit counts the program
/// only, and not its children.
///
/// A signal from the terminal does not reach a program in its own group. Thus
/// `run` handles `SIGINT`, `SIGTERM`, `SIGHUP` and `SIGQUIT` while such a program
/// runs. It kills the group, and then the signal has the effect that it had
/// before: it ends this program, or it runs your handler. A signal that this
/// program ignores stays ignored. Do not install a handler for these signals
/// while the program runs. No handler can run for `SIGKILL`.
///
/// It works on macOS and Linux, and does not compile for other systems.
///
/// ```zig
/// var result = try stdx.os.run(gpa, io, &.{ "sort" }, .{
///     .input = "b\na\n",
///     .timeout = .fromSeconds(5),
///     .memory_size_max = .mib(256),
/// });
/// defer result.deinit(gpa);
/// ```
///
/// The caller owns the text of the result, and frees it with `deinit`.
///
/// Errors:
/// - `error.FileNotFound` and the other errors of `std.process.spawn`: the
///   program did not start.
/// - `error.StreamTooLong`: a captured stream passed `capture_size_max`.
/// - `error.ConcurrencyUnavailable`: `io` cannot run the second task that a
///   limit or an input needs.
/// - `error.SystemResources`: more than 256 programs with a limit run at one
///   time, or the system has no resources.
pub fn run(
    /// Holds the captured text.
    gpa: Allocator,
    /// The system interface.
    io: Io,
    /// The program and its arguments. The first is a name in `PATH` or a path. No
    /// shell reads them.
    argv: []const []const u8,
    options: RunOptions,
) RunError!RunResult {
    return runStreaming(gpa, io, argv, options, {}, noOutput);
}

fn noOutput(_: void, _: Stream, _: []const u8) Io.Cancelable!void {}

/// Runs a program as `run` does, and gives its output as it comes, such as to show
/// a build while it works. `on_output` gets the bytes of each stream that is
/// `.capture` or `.discard`. Use `.discard` to keep none of them. A part can end in
/// the middle of a line. `on_output` runs in the task of the caller, and the
/// program waits while it does. To stop the program, cancel the task, or return
/// `error.Canceled`. The programs that it started then continue, unless you set
/// `stop_children` or a limit.
///
/// ```zig
/// var result = try stdx.os.runStreaming(gpa, io, &.{ "zig", "build" }, .{
///     .stderr = .discard,
/// }, &log, Log.append);
/// defer result.deinit(gpa);
/// ```
///
/// The caller owns the text of the result, and frees it with `deinit`.
///
/// Errors: those of `run`, and `error.Canceled` from `on_output`.
pub fn runStreaming(
    /// Holds the captured text.
    gpa: Allocator,
    /// The system interface.
    io: Io,
    /// As for `run`.
    argv: []const []const u8,
    /// As for `run`.
    options: RunOptions,
    /// Goes to each call of `on_output`.
    context: anytype,
    /// Gets each part of the output. The bytes stay valid until it returns.
    comptime on_output: fn (@TypeOf(context), Stream, []const u8) Io.Cancelable!void,
) RunError!RunResult {
    if (comptime !(builtin.os.tag == .linux or builtin.os.tag.isDarwin())) {
        @compileError("stdx.os.run supports macOS and Linux only");
    }

    const has_group = hasGroup(options);
    const start: Io.Timestamp = .now(io, .awake);
    const slot: ?Slot = if (has_group) try .acquire(io) else null;
    defer if (slot) |taken| taken.release(io);
    var child = try std.process.spawn(io, spawnOptions(argv, options));
    defer child.kill(io);
    const group = child.id.?;
    if (slot) |taken| taken.started(group);
    // `kill` stops only the program. An error, such as a cancel, must also stop
    // the programs that it started. A failure means that they ended already.
    errdefer if (has_group) std.posix.kill(-group, .KILL) catch {};

    var input_task: ?Io.Future(void) = null;
    defer if (input_task) |*task| task.cancel(io);
    if (options.input) |text| input_task = try startInput(io, &child, text);

    var watch: Watch = .{
        .pid = group,
        .start = start,
        .timeout = options.timeout,
        .memory_size_max = options.memory_size_max,
    };
    var watch_task: ?Io.Future(Io.Cancelable!void) = null;
    // A cancelled watch has nothing to report.
    defer if (watch_task) |*task| task.cancel(io) catch {};
    if (options.timeout != null or options.memory_size_max != null) watch_task = try io.concurrent(Watch.run, .{ &watch, io });

    const captured = try capture(gpa, io, &child, options, context, on_output);
    errdefer for (captured) |text| gpa.free(text);

    const term = try child.wait(io);
    const duration = start.durationTo(.now(io, .awake));
    if (watch_task) |*task| task.cancel(io) catch {};

    return resultOf(child, watch.stopped orelse statusOf(term), captured, duration);
}

fn resultOf(child: std.process.Child, status: Status, captured: [2][]u8, duration: Io.Duration) RunResult {
    const usage = child.resource_usage_statistics.rusage;

    return .{
        .status = status,
        .stdout = captured[0],
        .stderr = captured[1],
        .duration = duration,
        .memory_peak = peakOf(child),
        .cpu_user = if (usage) |times| durationOf(times.utime) else null,
        .cpu_system = if (usage) |times| durationOf(times.stime) else null,
    };
}

/// Whether `run` can stop the program with its children, which then needs its own
/// process group.
fn hasGroup(options: RunOptions) bool {
    return options.stop_children or options.timeout != null or options.memory_size_max != null;
}

fn spawnOptions(argv: []const []const u8, options: RunOptions) std.process.SpawnOptions {
    return .{
        .argv = argv,
        .cwd = if (options.cwd) |path| .{ .path = path } else .inherit,
        .environ_map = options.environ_map,
        .stdin = if (options.input == null) .ignore else .pipe,
        .stdout = stream(options.stdout),
        .stderr = stream(options.stderr),
        .pgid = if (hasGroup(options)) 0 else null,
        .request_resource_usage_statistics = true,
    };
}

fn stream(output: Output) std.process.SpawnOptions.StdIo {
    return switch (output) {
        .capture, .discard => .pipe,
        .inherit => .inherit,
        .ignore => .ignore,
    };
}

fn peakOf(child: std.process.Child) ?ByteSize {
    const bytes = child.resource_usage_statistics.getMaxRss() orelse return null;

    return .{ .bytes = bytes };
}

/// Changes a time of `rusage` into a duration.
///
/// Returns the duration.
fn durationOf(
    /// Seconds and microseconds.
    time: std.posix.timeval,
) Io.Duration {
    const seconds: i96 = time.sec;
    const microseconds: i96 = time.usec;

    return .fromNanoseconds(seconds * std.time.ns_per_s + microseconds * std.time.ns_per_us);
}

fn statusOf(term: std.process.Child.Term) Status {
    return switch (term) {
        .exited => |code| .{ .exited = code },
        .signal => |signal| .{ .signalled = signal },
        .stopped, .unknown => .unknown,
    };
}

/// The room for each read of a stream that `.discard` drops. A small room makes a
/// program that writes much wait for this one.
const discard_read_size = 64 * 1024;

/// Reads the pipes of `child` to their ends, and gives each new part to
/// `on_output`. A stream with no pipe, or with `.discard`, gives no text.
fn capture(
    gpa: Allocator,
    io: Io,
    child: *std.process.Child,
    options: RunOptions,
    context: anytype,
    comptime on_output: fn (@TypeOf(context), Stream, []const u8) Io.Cancelable!void,
) RunError![2][]u8 {
    const outputs = [2]Output{ options.stdout, options.stderr };
    const discards = options.stdout == .discard or options.stderr == .discard;
    const read_size: usize = if (discards) discard_read_size else 64;
    var files: [2]Io.File = undefined;
    var slots: [2]usize = undefined;
    var count: usize = 0;
    for ([_]?Io.File{ child.stdout, child.stderr }, 0..) |pipe, slot| {
        files[count] = pipe orelse continue;
        slots[count] = slot;
        count += 1;
    }

    var result: [2][]u8 = .{ &.{}, &.{} };
    if (count == 0) return result;

    var buffer: Io.File.MultiReader.Buffer(2) = undefined;
    var reader: Io.File.MultiReader = undefined;
    const streams = buffer.toStreams();
    streams.len = @intCast(count);
    reader.init(gpa, io, streams, files[0..count]);
    defer reader.deinit();

    // The bytes of each captured stream that `on_output` got.
    var given: [2]usize = @splat(0);
    // Each turn reads more bytes, and the size limit ends a long captured stream.
    while (reader.fill(read_size, .none)) |_| {
        for (slots[0..count], 0..) |slot, index| {
            const stream_reader = reader.reader(index);
            const fresh = stream_reader.buffered()[given[index]..];
            if (fresh.len > 0) try on_output(context, @fromBackingInt(@as(u1, @intCast(slot))), fresh);
            if (outputs[slot] == .discard) {
                stream_reader.tossBuffered();
            } else if (stream_reader.buffered().len > options.capture_size_max.bytes) {
                return error.StreamTooLong;
            }
            given[index] = stream_reader.buffered().len;
        }
    } else |err| switch (err) {
        error.EndOfStream => {},
        // lint:allow switch_else: every other error goes to the caller
        else => |other| return other,
    }
    try reader.checkAnyError();

    errdefer for (result) |text| gpa.free(text);
    for (slots[0..count], 0..) |slot, index| {
        if (outputs[slot] == .capture) result[slot] = try reader.toOwnedSlice(index);
    }

    return result;
}
