//! Records when parts of a program start and end, on each thread, and writes a
//! file that Perfetto (https://ui.perfetto.dev) opens.
//!
//! The overview of the module is in `docs/trace.md`, beside this file. The build
//! option `-Dtrace=true` turns tracing on. Without it, each call does nothing.
//!
//! ```zig
//! const trace = @import("stdx").trace;
//!
//! // The program panics or has a segmentation fault: write the last events.
//! pub const panic = std.debug.FullPanic(trace.onPanic);
//! pub const debug = struct {
//!     pub const handleSegfault = trace.onSegfault;
//! };
//!
//! pub fn main(init: std.process.Init) !void {
//!     trace.start(init.io, .{});
//!     defer trace.writeFile(init.io, "trace.json") catch {}; // the trace is extra
//!
//!     const span = trace.begin(@src(), "load index");
//!     defer span.end();
//!     trace.counter("files", 42);
//!     trace.instant("cache miss");
//! }
//! ```

const std = @import("std");
const assert = std.debug.assert;
const root = @import("root");
const recording = @import("recorder.zig");

const Io = std.Io;

// docs:context const trace = stdx.trace;
// docs:context var queue: []const u8 = undefined;
// docs:context var queued: stdx.trace.Counter = undefined;
// docs:context var out: std.Io.Writer.Allocating = undefined;
const Site = recording.Site;

/// True when the build option `trace` is on.
pub const enabled: bool = @import("build_options").trace;

/// The size of the static memory for events.
///
/// The root file of a program can change it:
///
/// ```zig
/// pub const stdx_trace_options: stdx.trace.Options = .{ .events_per_thread = 4096 };
/// ```
///
/// With the defaults, the rings take 64 MiB of address space. The system gives a
/// page of memory only when a thread writes to it, so one busy thread uses 2 MiB.
pub const Options = struct {
    /// The number of threads that can record. The events of more threads are
    /// dropped and counted. A thread that ends keeps its ring, so that its
    /// events stay. At least 1.
    threads_max: usize = 32,
    /// The number of events that one thread keeps. A newer event then takes the
    /// place of the oldest. At least 1.
    events_per_thread: usize = 64 * 1024,
};

/// The options of this program.
const options: Options = if (@hasDecl(root, "stdx_trace_options"))
    root.stdx_trace_options
else
    .{};

/// The one recorder of the program.
const Recorder = recording.Recorder(options.threads_max, options.events_per_thread);

/// The longest path of a crash dump, in bytes.
pub const crash_path_max = 1024;

/// The path of the crash dump.
var crash_path_buffer: [crash_path_max]u8 = undefined;
/// The length of that path, in bytes. A length of 0 is no dump.
var crash_path_len: usize = 0;

/// The thread that writes the crash dump. 0 is no thread.
var dump_thread: std.atomic.Value(u64) = .init(0);
/// True when the crash dump is complete.
var dump_done: std.atomic.Value(bool) = .init(false);

/// A part of the program with a start and an end.
///
/// ```zig
/// const span = trace.begin(@src(), "parse");
/// defer span.end();
/// ```
///
/// Its size is 0 when tracing is off. End it on the thread that began it. A span
/// that ends on a different thread gives a wrong picture.
pub const Span = struct {
    /// Where the span started.
    site: if (enabled) *const Site else void,

    /// Ends the span.
    ///
    /// ```zig
    /// defer span.end();
    /// ```
    pub inline fn end(
        /// The span from `begin`.
        span: Span,
    ) void {
        if (enabled) Recorder.record(span.site, .end, 0);
    }
};

/// A counter that a value keeps, for a name that a struct must remember. Two
/// counters with different names are two graphs.
///
/// ```zig
/// const queued: trace.Counter = .named("queued jobs");
/// queued.set(queue.len);
/// ```
///
/// Use `counter` when the name is at the call. Its size is 0 when tracing is off.
pub const Counter = struct {
    /// The name, as a call site with no source line.
    site: if (enabled) *const Site else void,

    /// The counter of one name.
    ///
    /// ```zig
    /// const options: stdx.heap.StatsAllocator.Options = .{ .trace_counter = .named("heap") };
    /// ```
    ///
    /// Returns the counter. Counters and `counter` calls with the same name
    /// make one graph.
    pub inline fn named(
        /// The name that the viewer shows.
        comptime name: []const u8,
    ) Counter {
        if (!enabled) return .{ .site = {} };
        return .{ .site = siteOf(null, name) };
    }

    /// Records the new value, as `counter` does.
    ///
    /// ```zig
    /// queued.set(queue.len);
    /// ```
    pub inline fn set(
        /// The counter from `named`.
        target: Counter,
        /// The value from now.
        value: u64,
    ) void {
        if (enabled) Recorder.record(target.site, .counter, value);
    }
};

/// The settings of `start`.
///
/// ```zig
/// // A test of a server wants no crash dump.
/// trace.start(io, .{ .crash_path = null });
/// ```
pub const StartOptions = struct {
    /// Where `onPanic` and `onSegfault` write the events, or `null` for no dump.
    /// A relative path is from the directory of the program at the crash. It is
    /// copied, and it is at most `crash_path_max` bytes. In a build with safety
    /// checks, a longer path stops the program when tracing is on.
    crash_path: ?[]const u8 = "trace-crash.json",
};

/// Removes all events and starts to record.
///
/// ```zig
/// trace.start(io, .{ .crash_path = "/var/tmp/server-trace.json" });
/// ```
///
/// Call it before the program has other threads that record. It does nothing
/// when tracing is off.
pub fn start(
    /// Gives the time of each event. It must stay valid while threads record.
    io: Io,
    /// Where a crash dump goes.
    start_options: StartOptions,
) void {
    if (!enabled) return;
    const path = start_options.crash_path orelse "";
    assert(path.len <= crash_path_max);

    @memcpy(crash_path_buffer[0..path.len], path);
    crash_path_len = path.len;
    dump_thread.store(0, .monotonic);
    dump_done.store(false, .monotonic);
    Recorder.start(io);
}

/// Stops the recording. The events stay, to write them later.
///
/// ```zig
/// trace.stop();
/// ```
pub fn stop() void {
    if (enabled) Recorder.stop();
}

/// Starts a span on this thread.
///
/// ```zig
/// const span = trace.begin(@src(), "load index");
/// defer span.end();
/// ```
///
/// Returns the span, which `end` closes.
pub inline fn begin(
    /// Pass `@src()`. The file and the line are then in the trace.
    comptime source: std.builtin.SourceLocation,
    /// The name that the viewer shows.
    comptime name: []const u8,
) Span {
    if (!enabled) return .{ .site = {} };
    const site = siteOf(source, name);
    Recorder.record(site, .begin, 0);
    return .{ .site = site };
}

/// Records one point in time on this thread.
///
/// ```zig
/// trace.instant("cache miss");
/// ```
pub inline fn instant(
    /// The name that the viewer shows.
    comptime name: []const u8,
) void {
    if (enabled) Recorder.record(siteOf(null, name), .instant, 0);
}

/// Records the new value of a counter. The viewer shows the values as a graph.
///
/// ```zig
/// trace.counter("queued jobs", queue.len);
/// ```
pub inline fn counter(
    /// The name of the counter. Calls with the same name make one graph.
    comptime name: []const u8,
    /// The value from now.
    value: u64,
) void {
    if (enabled) Recorder.record(siteOf(null, name), .counter, value);
}

/// The events that are lost because all rings were taken. It is 0 when tracing
/// is off.
///
/// ```zig
/// if (trace.droppedCount() > 0) std.log.warn("raise threads_max", .{});
/// ```
pub fn droppedCount() u64 {
    return if (enabled) Recorder.droppedCount() else 0;
}

/// The events that are lost because a newer event took their place. It is 0
/// when tracing is off.
///
/// ```zig
/// const old = trace.overwrittenCount();
/// ```
pub fn overwrittenCount() u64 {
    return if (enabled) Recorder.overwrittenCount() else 0;
}

/// Writes the events as Chrome Trace Event Format JSON. It writes nothing when
/// tracing is off.
///
/// ```zig
/// try trace.write(&out.writer);
/// ```
///
/// The recording stops during the call, and events from then are lost. A span
/// that is still open gets an end in the output. It does not allocate and does
/// not flush the writer.
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn write(
    /// Gets the JSON.
    writer: *Io.Writer,
) Io.Writer.Error!void {
    if (enabled) try Recorder.write(writer);
}

/// Why `writeFile` failed.
pub const WriteFileError = Io.File.OpenError || Io.File.Writer.Error;

/// Writes the events to a file, as `write` does. It makes no file when tracing
/// is off.
///
/// ```zig
/// try trace.writeFile(io, "trace.json");
/// ```
///
/// It replaces a file that exists. It blocks until the file is written. It does
/// not wait for the disk.
///
/// Errors: those of `std.Io.Dir.createFile` and of a write to the file.
pub fn writeFile(
    /// Writes the file.
    io: Io,
    /// The path, from the directory of the program.
    path: []const u8,
) WriteFileError!void {
    if (!enabled) return;
    const file = try Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);

    var buffer: [4096]u8 = undefined;
    var file_writer = file.writerStreaming(io, &buffer);
    // A writer keeps the cause of `error.WriteFailed` in `err`.
    Recorder.write(&file_writer.interface) catch return file_writer.err.?;
    file_writer.interface.flush() catch return file_writer.err.?;
}

/// A panic handler that writes the events to the crash dump, and then does what
/// `std.debug.defaultPanic` does.
///
/// The root file of the program installs it. A library cannot.
///
/// ```zig
/// pub const panic = std.debug.FullPanic(stdx.trace.onPanic);
/// ```
///
/// A failed `std.debug.assert` is a panic in safe builds, so it also dumps.
/// With tracing off, it is `std.debug.defaultPanic`. There is a dump only after
/// `start` with a `crash_path`.
pub fn onPanic(
    /// The message of the panic.
    message: []const u8,
    /// Where the stack trace starts.
    first_trace_address: ?usize,
) noreturn {
    @branchHint(.cold);
    const address = first_trace_address orelse @returnAddress();
    dumpOnce();
    std.debug.defaultPanic(message, address);
}

/// A segmentation fault handler that writes the events to the crash dump, and
/// then does what `std.debug.defaultHandleSegfault` does.
///
/// ```zig
/// pub const debug = struct {
///     pub const handleSegfault = stdx.trace.onSegfault;
/// };
/// ```
///
/// It also gets a bus error, an illegal instruction and an arithmetic
/// exception. `std` calls it only when its handler is on. That is the default
/// in builds with safety checks. For `ReleaseFast` and `ReleaseSmall`, set
/// `std_options.enable_segfault_handler`.
pub fn onSegfault(
    /// The address of the fault, if the system gives it.
    address: ?usize,
    /// The name of the signal.
    name: []const u8,
    /// The registers at the fault.
    context: ?std.debug.CpuContextPtr,
) noreturn {
    @branchHint(.cold);
    dumpOnce();
    std.debug.defaultHandleSegfault(address, name, context);
}

/// Writes the crash dump one time. A second thread that crashes waits, so that
/// it does not stop the process before the file is complete. The thread of the
/// dump does not wait, when it crashes again during the dump.
fn dumpOnce() void {
    if (!enabled) return;
    const thread_id: u64 = std.Thread.getCurrentId();
    if (dump_thread.cmpxchgStrong(0, thread_id, .seq_cst, .seq_cst)) |owner| {
        if (owner == thread_id) return;
        // A yield that fails is only a busier wait.
        while (!dump_done.load(.acquire)) std.Thread.yield() catch {};
        return;
    }
    defer dump_done.store(true, .release);

    Recorder.halt();
    if (crash_path_len == 0) return;
    // `debug_io` does not allocate, and this call makes it safe to use in a crash.
    const io = std.Options.debug_io;
    io.vtable.crashHandler(io.userdata);
    const path = crash_path_buffer[0..crash_path_len];
    writeFile(io, path) catch |err| {
        const logger = std.log.scoped(.trace);
        logger.err("cannot write the crash dump to {s}: {t}", .{ path, err });
    };
}

/// The static data of a call site. Each pair of arguments gives one `Site`.
///
/// Returns a pointer that stays valid for the whole program.
inline fn siteOf(
    /// Where the call is, or `null` to leave it out of the trace.
    comptime source: ?std.builtin.SourceLocation,
    /// The name that the viewer shows.
    comptime name: []const u8,
) *const Site {
    return &struct {
        /// The one `Site` of this `source` and `name`.
        const site: Site = .{ .name = name, .source = source };
    }.site;
}
