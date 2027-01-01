//! A harness for benchmarks of functions. The overview is in `bench.md`, beside
//! this file.
//!
//! It depends only on `std`, so a tool can compile it together with `runner.zig`.
//!
//! ```zig
//! const std = @import("std");
//! const Bench = @import("bench").Bench;
//!
//! pub const sizes = [_]usize{ 1_000, 10_000 };
//!
//! pub fn benchHash(b: *Bench) !void {
//!     const bytes = try b.gpa.alloc(u8, b.size); // setup, not timed
//!     defer b.gpa.free(bytes);
//!     @memset(bytes, 'a');
//!     while (b.loop()) b.keep(std.hash.Wyhash.hash(0, bytes));
//! }
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

/// The most iterations in one sample.
const iteration_count_max = 1 << 32;

/// What a benchmark function gets: the size, an allocator and the timed loop.
///
/// `run` makes it. Do not copy it, because `gpa` points into it.
pub const Bench = struct {
    /// Allocates for the benchmark. It counts the allocations in the loop.
    gpa: Allocator,
    /// The system interface.
    io: Io,
    /// One item of `pub const sizes` of the file, or 0 when the file has none.
    size: usize,

    /// The iterations that `loop` can start before it looks at the clock.
    left: u64 = 0,
    state: State = .before,
    /// The allocator behind `gpa`.
    child: Allocator,
    /// Receives the time of each sample.
    samples: []u64,
    sample_count: usize = 0,
    iteration_count: u64 = 1,
    /// Whether the sample before this one was long enough.
    long_before: bool = false,
    sample_ns_min: u64,
    time_ns_max: u64,
    first_start: Io.Timestamp = .zero,
    sample_start: Io.Timestamp = .zero,
    /// The counts of the current sample. A benchmark can use threads.
    allocations: std.atomic.Value(usize) = .init(0),
    bytes: std.atomic.Value(usize) = .init(0),
    /// The counts of the samples that stay.
    allocation_total: u64 = 0,
    byte_total: u64 = 0,

    const State = enum { before, calibrating, sampling, done };

    /// Controls the timed loop: run the work while it returns `true`.
    ///
    /// The first call starts the timer. The harness first finds how many
    /// iterations make one sample long enough, then takes the samples. It reads
    /// the clock one time for each sample, and not for each iteration.
    ///
    /// ```zig
    /// while (b.loop()) b.keep(parse(input));
    /// ```
    ///
    /// Returns `false` when there are enough samples. The timer then stops.
    pub inline fn loop(
        /// The benchmark.
        b: *Bench,
    ) bool {
        if (b.left != 0) {
            b.left -= 1;

            return true;
        }

        return b.endSample();
    }

    /// Makes the compiler calculate a value, although nothing uses it. Without
    /// this, the compiler can remove the work of the loop.
    ///
    /// It also makes the compiler read memory again in the next iteration. The
    /// compiler can still calculate a value from constants before the loop, so
    /// give such an input to `keep` first.
    ///
    /// ```zig
    /// while (b.loop()) b.keep(std.hash.Wyhash.hash(0, bytes));
    /// ```
    pub inline fn keep(
        /// The benchmark.
        b: *Bench,
        /// The result of the work, or a pointer to it.
        value: anytype,
    ) void {
        _ = b;
        std.mem.doNotOptimizeAway(value);
        asm volatile ("" ::: .{ .memory = true });
    }

    /// Ends one sample and starts the next one. It is not inline, so that `loop`
    /// stays small.
    noinline fn endSample(b: *Bench) bool {
        const now: Io.Timestamp = .now(b.io, .awake);
        switch (b.state) {
            .before => {
                b.state = .calibrating;
                b.first_start = .now(b.io, .awake);
            },
            .calibrating => b.calibrate(elapsedNs(b.sample_start, now)),
            .sampling => b.record(elapsedNs(b.sample_start, now), elapsedNs(b.first_start, now)),
            .done => return false,
        }
        if (b.state == .done) return false;

        b.allocations.store(0, .monotonic);
        b.bytes.store(0, .monotonic);
        b.left = b.iteration_count - 1;
        b.sample_start = .now(b.io, .awake);

        return true;
    }

    fn calibrate(b: *Bench, sample_ns: u64) void {
        if (sample_ns >= b.sample_ns_min or b.iteration_count >= iteration_count_max) {
            // One slow sample can be the first use of a cache, or a pause of the
            // system. Thus the same count must be long two times.
            if (b.long_before) b.state = .sampling;
            b.long_before = true;

            return;
        }
        b.long_before = false;

        // A little more than the ratio, because a short time is not exact.
        const wanted = b.sample_ns_min +| b.sample_ns_min / 5;
        const factor = std.math.clamp(wanted / @max(sample_ns, 1), 2, 10);
        b.iteration_count = @min(b.iteration_count * factor, iteration_count_max);
    }

    fn record(b: *Bench, sample_ns: u64, total_ns: u64) void {
        b.samples[b.sample_count] = sample_ns;
        b.sample_count += 1;
        b.allocation_total += b.allocations.load(.monotonic);
        b.byte_total += b.bytes.load(.monotonic);

        // Two samples are the least that give a spread.
        const late = b.sample_count >= 2 and total_ns >= b.time_ns_max;
        if (late or b.sample_count == b.samples.len) b.state = .done;
    }

    fn counted(b: *Bench) Allocator {
        return .{
            .ptr = b,
            .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free },
        };
    }

    fn alloc(context: *anyopaque, len: usize, alignment: Alignment, ra: usize) ?[*]u8 {
        const b: *Bench = @ptrCast(@alignCast(context));
        const memory = b.child.rawAlloc(len, alignment, ra) orelse return null;
        _ = b.allocations.fetchAdd(1, .monotonic);
        _ = b.bytes.fetchAdd(len, .monotonic);

        return memory;
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ra: usize) bool {
        const b: *Bench = @ptrCast(@alignCast(context));
        if (!b.child.rawResize(memory, alignment, len, ra)) return false;
        _ = b.bytes.fetchAdd(len -| memory.len, .monotonic);

        return true;
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ra: usize) ?[*]u8 {
        const b: *Bench = @ptrCast(@alignCast(context));
        const moved = b.child.rawRemap(memory, alignment, len, ra) orelse return null;
        _ = b.bytes.fetchAdd(len -| memory.len, .monotonic);

        return moved;
    }

    fn free(context: *anyopaque, memory: []u8, alignment: Alignment, ra: usize) void {
        const b: *Bench = @ptrCast(@alignCast(context));
        b.child.rawFree(memory, alignment, ra);
    }
};

fn elapsedNs(start: Io.Timestamp, end: Io.Timestamp) u64 {
    return @intCast(@max(start.durationTo(end).nanoseconds, 0));
}

/// A benchmark function. `cases` makes one from each `pub fn bench*`.
pub const Function = *const fn (b: *Bench) anyerror!void;

/// How many samples `run` takes. Each field has a default.
pub const Options = struct {
    /// The value of `Bench.size`.
    size: usize = 0,
    /// The most samples. It must not be 0.
    sample_count: usize = 50,
    /// The shortest time of one sample. A longer time hides the cost and the
    /// coarse steps of the clock.
    sample_time_min: Io.Duration = .fromMilliseconds(10),
    /// No more samples start after this time, when there are 2 or more.
    time_max: Io.Duration = .fromSeconds(3),
};

/// The samples of one benchmark. Free it with `deinit`.
pub const Result = struct {
    /// The iterations in each sample.
    iterations: u64,
    /// The time of each sample in nanoseconds, for all its iterations.
    samples_ns: []u64,
    /// The allocations in all iterations of all samples.
    allocations: u64,
    /// The bytes that those allocations and their growth asked for.
    bytes: u64,

    /// Frees the samples.
    ///
    /// ```zig
    /// defer result.deinit(gpa);
    /// ```
    pub fn deinit(
        /// The result.
        result: *Result,
        /// The allocator that `run` got.
        gpa: Allocator,
    ) void {
        gpa.free(result.samples_ns);
        result.* = undefined;
    }
};

/// Runs one benchmark function, and times its loop.
///
/// It calls the function one time, so the setup runs one time.
///
/// ```zig
/// var result = try bench.run(gpa, io, cases[0].function, .{ .size = 1_000 });
/// defer result.deinit(gpa);
/// ```
///
/// The caller owns the result, and frees it with `deinit`.
///
/// Errors:
/// - `error.NoLoop`: the function did not call `Bench.loop`.
/// - `error.LoopNotFinished`: the function left the loop before `loop` returned
///   `false`.
/// - `error.OutOfMemory`: no memory for the samples.
/// - Each error of the function.
pub fn run(
    /// Holds the samples, and is behind `Bench.gpa`.
    gpa: Allocator,
    /// The system interface. The timer uses its `awake` clock.
    io: Io,
    /// The benchmark.
    function: Function,
    /// The size and the number of samples.
    options: Options,
) anyerror!Result {
    std.debug.assert(options.sample_count > 0);
    const samples = try gpa.alloc(u64, options.sample_count);
    defer gpa.free(samples);

    var b: Bench = .{
        .gpa = undefined,
        .io = io,
        .size = options.size,
        .child = gpa,
        .samples = samples,
        .sample_ns_min = @intCast(options.sample_time_min.nanoseconds),
        .time_ns_max = @intCast(options.time_max.nanoseconds),
    };
    b.gpa = b.counted();
    try function(&b);

    if (b.state == .before) return error.NoLoop;
    if (b.state != .done) return error.LoopNotFinished;

    return .{
        .iterations = b.iteration_count,
        .samples_ns = try gpa.dupe(u64, samples[0..b.sample_count]),
        .allocations = b.allocation_total,
        .bytes = b.byte_total,
    };
}

/// One benchmark that `cases` found.
pub const Case = struct {
    /// The name of the function, after the name of its file and a `.`.
    name: []const u8,
    /// The `sizes` of the file, or an empty list.
    sizes: []const usize,
    /// The function.
    function: Function,
};

/// Finds each benchmark of a root file, when the compiler runs.
///
/// A benchmark is a `pub fn` with a name that starts with `bench`. It is in
/// `Root`, or in a file that `Root` imports with a `pub const`. The names of a
/// file start with the name of that constant, and use its `pub const sizes`.
/// The build fails when such a function does not take only a `*Bench`.
///
/// ```zig
/// // benchmarks.zig has: pub const hash = @import("hash_bench.zig");
/// for (bench.cases(@import("benchmarks"))) |case| std.debug.print("{s}\n", .{case.name});
/// ```
///
/// Returns the benchmarks, in the order of the declarations.
pub fn cases(
    /// The root file.
    comptime Root: type,
) []const Case {
    comptime {
        @setEvalBranchQuota(100_000);
        var found: []const Case = casesOf(Root, "");
        for (@typeInfo(Root).@"struct".decl_names) |name| {
            const Declaration = @TypeOf(@field(Root, name));
            if (Declaration != type) continue;
            const File = @field(Root, name);
            if (@typeInfo(File) != .@"struct") continue;
            found = found ++ casesOf(File, name ++ ".");
        }

        return found;
    }
}

/// The benchmarks that are directly in one file.
fn casesOf(comptime File: type, comptime prefix: []const u8) []const Case {
    var found: []const Case = &.{};
    const sizes: []const usize = if (@hasDecl(File, "sizes")) &File.sizes else &.{};
    for (@typeInfo(File).@"struct".decl_names) |name| {
        if (!std.mem.startsWith(u8, name, "bench")) continue;
        const function = @field(File, name);
        if (@typeInfo(@TypeOf(function)) != .@"fn") continue;
        found = found ++ [_]Case{.{
            .name = prefix ++ name,
            .sizes = sizes,
            .function = wrap(prefix ++ name, function),
        }};
    }

    return found;
}

/// Makes a `Function` from a benchmark that returns `void` or an error union.
fn wrap(comptime name: []const u8, comptime function: anytype) Function {
    const params = @typeInfo(@TypeOf(function)).@"fn".param_types;
    if (params.len != 1 or params[0] != *Bench) {
        @compileError("bench: '" ++ name ++ "' must take one parameter, a *Bench");
    }

    return struct {
        fn call(b: *Bench) anyerror!void {
            const result = function(b);
            if (@TypeOf(result) != void) try result;
        }
    }.call;
}

/// Writes the list of benchmarks as ZON: a list of `.name` and `.sizes`.
///
/// ```zig
/// try bench.writeCases(&file_writer.interface, bench.cases(Root));
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeCases(
    /// Receives the text.
    writer: *Io.Writer,
    /// The benchmarks.
    found: []const Case,
) Io.Writer.Error!void {
    var serializer: std.zon.Serializer = .{ .writer = writer };
    var list = try serializer.beginTuple(.{});
    for (found) |case| {
        try list.field(.{ .name = case.name, .sizes = case.sizes }, .{});
    }
    try list.end();
    try writer.writeByte('\n');
}

/// Writes one result as ZON, with the name and the size of the benchmark.
///
/// ```zig
/// try bench.writeResult(&file_writer.interface, "hash.benchHash", 1_000, result);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeResult(
    /// Receives the text.
    writer: *Io.Writer,
    /// The name of the benchmark.
    name: []const u8,
    /// The size that it ran with.
    size: usize,
    /// The result of `run`.
    result: Result,
) Io.Writer.Error!void {
    try std.zon.stringify.serialize(.{
        .name = name,
        .size = size,
        .iterations = result.iterations,
        .allocations = result.allocations,
        .bytes = result.bytes,
        .samples_ns = result.samples_ns,
    }, .{}, writer);
    try writer.writeByte('\n');
}
