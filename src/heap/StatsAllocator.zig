//! An allocator that records, for each call site, how much it allocates and how
//! long the memory lives.
//!
//! A call site is the place in the code that asked for memory. The allocator is
//! for investigation: it takes a lock and keeps a table entry for each live
//! block.
//!
//! With `-Dtrace=true` and `Options.trace_counter`, it also records the live bytes
//! in `stdx.trace`, so that the viewer shows memory over time.
//!
//! ```zig
//! var stats: stdx.heap.StatsAllocator = .init(gpa, std.heap.page_allocator, io, .{});
//! defer stats.deinit();
//!
//! try loadIndex(stats.allocator());
//! try stats.writeReport(&stderr.interface, .{ .sites_max = 10 });
//! ```

const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;
const tracing = @import("../trace/trace.zig");

// docs:context var loadIndex: *const fn (std.mem.Allocator) anyerror!void = undefined;
// docs:context var stats: stdx.heap.StatsAllocator = undefined;
// docs:context var stderr: std.Io.File.Writer = undefined;

/// The recorder, which is this file.
const StatsAllocator = @This();

/// The largest `Options.stack_depth`.
pub const stack_depth_max = 16;

/// The most return addresses that name one call site: the `stack_depth`, and the
/// address of the call into the allocator.
pub const frames_max = stack_depth_max + 1;

/// The settings of `init`.
///
/// ```zig
/// const options: stdx.heap.StatsAllocator.Options = .{ .stack_depth = 8 };
/// var stats: stdx.heap.StatsAllocator = .init(gpa, std.heap.page_allocator, io, options);
/// ```
pub const Options = struct {
    /// The stack frames that name a call site, from 1 to `stack_depth_max`.
    ///
    /// With 1, no stack is read, so it is almost free. The site can then be
    /// inside a container such as `std.ArrayList`. More frames show who called
    /// it, and make each allocation much slower.
    stack_depth: usize = 1,
    /// The trace counter that gets the live bytes of all sites, at each change
    /// of the total. `null` records none.
    ///
    /// Give each `StatsAllocator` its own name. Two with one name write to one
    /// graph, which then jumps between their totals.
    ///
    /// Each change is one event in the ring of the thread. A program that
    /// allocates often fills the ring, and loses its older spans. Give that
    /// program a larger `events_per_thread` in `stdx.trace.Options`.
    ///
    /// It does nothing when tracing is off.
    trace_counter: ?tracing.Counter = null,
};

/// The figures of one call site.
///
/// ```zig
/// const sites = try stats.sortedSites(gpa);
/// defer gpa.free(sites);
/// for (sites) |site| std.log.info("{d} bytes live", .{site.live_bytes});
/// ```
pub const Site = struct {
    /// The return addresses, the innermost first. Those after `frame_count` are 0.
    ///
    /// The first is the call into the allocator. It is often in `std`, but where
    /// the compiler inlined the `std` function it is the line that allocated.
    /// The next is the return address that `std` gives the allocator.
    frames: [frames_max]usize,
    /// The number of frames in `frames`.
    frame_count: usize,
    /// The number of allocations. A change of size is not one, but a `realloc`
    /// that moves the memory with a new allocation is one.
    count: u64 = 0,
    /// All bytes that the site asked for, with the growth of its blocks.
    total_bytes: u64 = 0,
    /// The bytes that are not freed.
    live_bytes: u64 = 0,
    /// The largest `live_bytes`.
    peak_bytes: u64 = 0,
    /// The number of blocks that are freed.
    freed_count: u64 = 0,
    /// The sum of the lifetimes of the freed blocks, in nanoseconds.
    lifetime_total_ns: u64 = 0,
    /// The longest lifetime of a freed block, in nanoseconds.
    lifetime_max_ns: u64 = 0,

    /// The return addresses of the site.
    ///
    /// ```zig
    /// for (site.stack()) |address| std.log.info("0x{x}", .{address});
    /// ```
    ///
    /// Returns a slice of `frames`, valid while the `Site` is.
    pub fn stack(
        /// The site.
        site: *const Site,
    ) []const usize {
        return site.frames[0..site.frame_count];
    }
};

/// The settings of `writeReport`.
///
/// ```zig
/// const options: stdx.heap.StatsAllocator.ReportOptions = .{ .sites_max = 5 };
/// try stats.writeReport(writer, options);
/// ```
pub const ReportOptions = struct {
    /// The most sites that the report shows, those with the most bytes first.
    sites_max: usize = 20,
};

/// Why `writeReport` failed.
pub const ReportError = Allocator.Error || Writer.Error;

/// One live allocation.
const Block = struct {
    /// The index of its site in `site_table`.
    site_index: usize,
    /// When it was allocated.
    start_ns: u64,
};

/// Gives and takes back the memory of the program.
child: Allocator,
/// Holds the two tables. Their memory is not in the figures.
table_gpa: Allocator,
/// Gives the time and the lock.
io: Io,
/// The frames of each site.
stack_depth: usize,
/// Guards the fields below, and the order of the calls to `child`.
mutex: Io.Mutex = .init,
/// The sites, by their frames.
site_table: std.array_hash_map.Auto([frames_max]usize, Site) = .empty,
/// The live blocks, by address.
blocks: std.AutoHashMapUnmanaged(usize, Block) = .empty,
/// Read it with `untrackedCount`.
untracked: u64 = 0,
/// `Options.trace_counter`. It takes no space when tracing is off.
trace_counter: if (tracing.enabled) ?tracing.Counter else void,
/// The live bytes of all sites, which `trace_counter` shows. It is kept only for
/// a trace counter.
traced_bytes: if (tracing.enabled) u64 else void = if (tracing.enabled) 0 else {},

/// An allocator on top of `child` that records each call site.
///
/// ```zig
/// var stats: stdx.heap.StatsAllocator = .init(gpa, std.heap.page_allocator, io, .{
///     .stack_depth = 8,
/// });
/// ```
///
/// It is as safe for threads as `table_gpa`. The lock also covers `child`. A
/// `stack_depth` outside 1 to `stack_depth_max` stops a safe build.
pub fn init(
    /// Gives and takes back the memory.
    child: Allocator,
    /// Holds the tables. Use a different allocator from `child` when you can.
    table_gpa: Allocator,
    /// Gives the time of each allocation, and the lock.
    io: Io,
    /// The stack depth.
    options: Options,
) StatsAllocator {
    assert(options.stack_depth >= 1);
    assert(options.stack_depth <= stack_depth_max);

    return .{
        .child = child,
        .table_gpa = table_gpa,
        .io = io,
        .stack_depth = options.stack_depth,
        .trace_counter = if (tracing.enabled) options.trace_counter else {},
    };
}

/// Frees the tables. It does not free the blocks that are still live.
///
/// ```zig
/// defer stats.deinit();
/// ```
pub fn deinit(
    /// The recorder.
    stats: *StatsAllocator,
) void {
    stats.site_table.deinit(stats.table_gpa);
    stats.blocks.deinit(stats.table_gpa);
    stats.* = undefined;
}

/// The `std.mem.Allocator`. Do not move the `StatsAllocator` while code has it.
///
/// ```zig
/// const recorded = stats.allocator();
/// ```
pub fn allocator(
    /// The recorder.
    stats: *StatsAllocator,
) Allocator {
    return .{
        .ptr = stats,
        .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free },
    };
}

/// The allocations that are not in the figures, because `table_gpa` had no
/// memory for them. The program still got its memory.
///
/// ```zig
/// if (stats.untrackedCount() > 0) std.log.warn("the report is not complete", .{});
/// ```
pub fn untrackedCount(
    /// The recorder.
    stats: *StatsAllocator,
) u64 {
    stats.mutex.lockUncancelable(stats.io);
    defer stats.mutex.unlock(stats.io);
    return stats.untracked;
}

/// A copy of the sites, those with the most `total_bytes` first. It blocks while
/// a different thread holds the lock.
///
/// ```zig
/// const sites = try stats.sortedSites(gpa);
/// defer gpa.free(sites);
/// ```
///
/// The caller owns the slice and frees it with `gpa`. Do not give it the
/// allocator of this recorder.
///
/// Errors:
/// - `error.OutOfMemory`: `gpa` had no memory for the copy.
pub fn sortedSites(
    /// The recorder.
    stats: *StatsAllocator,
    /// Holds the copy.
    gpa: Allocator,
) Allocator.Error![]Site {
    stats.mutex.lockUncancelable(stats.io);
    defer stats.mutex.unlock(stats.io);

    const sites = try gpa.dupe(Site, stats.site_table.values());
    std.mem.sort(Site, sites, {}, moreBytes);
    return sites;
}

/// Writes the figures and the source lines of each site, the most bytes first.
///
/// ```zig
/// try stats.writeReport(writer, .{ .sites_max = 10 });
/// ```
///
/// The lines start at the return address that `std` gave. With a `stack_depth`
/// of 1 that is often inside a container. In an optimised build, `std` does not
/// show inlined lines on each system, so use a Debug build to read the lines.
///
/// It reads the debug info of the program to find the lines, which takes time
/// and memory. A program with no debug info gets the addresses only. It does not
/// flush the writer.
///
/// Errors:
/// - `error.OutOfMemory`: `table_gpa` had no memory for the sorted copy.
/// - `error.WriteFailed`: the writer failed.
pub fn writeReport(
    /// The recorder.
    stats: *StatsAllocator,
    /// Gets the report.
    writer: *Writer,
    /// How much to show.
    options: ReportOptions,
) ReportError!void {
    const sites = try stats.sortedSites(stats.table_gpa);
    defer stats.table_gpa.free(sites);

    try writer.print("allocation sites: {d}, untracked allocations: {d}\n", .{
        sites.len,
        stats.untrackedCount(),
    });
    for (sites[0..@min(sites.len, options.sites_max)]) |*site| try writeSite(writer, site);
}

/// Writes the figures of one site, then the source lines of its stack.
fn writeSite(
    /// Gets the text.
    writer: *Writer,
    /// The site to show.
    site: *Site,
) Writer.Error!void {
    try writer.print("\n{d} bytes in {d} allocations, {d} bytes live, {d} bytes at peak\n", .{
        site.total_bytes,
        site.count,
        site.live_bytes,
        site.peak_bytes,
    });
    if (site.freed_count > 0) {
        const mean_ns = site.lifetime_total_ns / site.freed_count;
        try writer.print("{d} freed, lifetime: mean {f}, max {f}\n", .{
            site.freed_count,
            Io.Duration.fromNanoseconds(mean_ns),
            Io.Duration.fromNanoseconds(site.lifetime_max_ns),
        });
    }
    // The first address only tells sites apart. Its line is in `std`.
    try writer.print("call into the allocator at 0x{x}, from:\n", .{site.frames[0]});
    const trace: std.debug.StackTrace = .{
        .return_addresses = site.frames[1..site.frame_count],
        .skipped = .none,
    };
    try std.debug.writeStackTrace(&trace, .{ .writer = writer, .mode = .no_color });
}

/// The order of `sortedSites`: true when `first` has more `total_bytes`.
fn moreBytes(
    /// Not used.
    _: void,
    /// The site on the left.
    first: Site,
    /// The site on the right.
    second: Site,
) bool {
    return first.total_bytes > second.total_bytes;
}

/// The time of the `awake` clock, in nanoseconds.
fn now(
    /// The recorder.
    stats: *const StatsAllocator,
) u64 {
    return @intCast(Io.Clock.awake.now(stats.io).nanoseconds);
}

/// The frames of one call site.
///
/// `return_address` is the one that `std` passes on. In an optimised build, `std`
/// is often inlined into the caller, so that address is one level too high. The
/// `call_address` of the function that `std` called is exact then. The two
/// together name the site in each build mode.
fn capture(
    /// The recorder.
    stats: *const StatsAllocator,
    /// The return address in the function that `std` called.
    call_address: usize,
    /// The return address that `std` passes on.
    return_address: usize,
) Site {
    var site: Site = .{ .frames = @splat(0), .frame_count = 2 };
    site.frames[0] = call_address;
    site.frames[1] = return_address;
    if (stats.stack_depth == 1) return site;

    var buffer: [stack_depth_max]usize = undefined;
    const trace = std.debug.captureCurrentStackTrace(
        .{ .first_address = return_address },
        buffer[0..stats.stack_depth],
    );
    // A target that cannot unwind gives no frames. The two addresses stay.
    if (trace.return_addresses.len == 0) return site;
    @memcpy(site.frames[1..][0..trace.return_addresses.len], trace.return_addresses);
    site.frame_count = 1 + trace.return_addresses.len;
    return site;
}

/// Moves the traced total from a block of `old_len` bytes to one of `new_len`,
/// and records it when it changes. The caller holds the lock, which keeps the
/// times and the values of the threads in one order.
fn traceLive(
    /// The recorder.
    stats: *StatsAllocator,
    /// The bytes that are no longer live, or 0.
    old_len: usize,
    /// The bytes that are live now, or 0.
    new_len: usize,
) void {
    if (!tracing.enabled) return;
    const counter = stats.trace_counter orelse return;
    if (old_len == new_len) return;
    stats.traced_bytes = stats.traced_bytes - old_len + new_len;
    counter.set(stats.traced_bytes);
}

/// Adds a new block to its site. The caller holds the lock.
/// When the tables have no memory, it only adds 1 to `untracked`.
fn record(
    /// The recorder.
    stats: *StatsAllocator,
    /// The address of the new block.
    address: usize,
    /// The number of bytes of the block.
    len: usize,
    /// The site of the call, with zero figures. It is kept when the site is new.
    new_site: Site,
) void {
    stats.blocks.ensureUnusedCapacity(stats.table_gpa, 1) catch {
        stats.untracked += 1;
        return;
    };
    const entry = stats.site_table.getOrPut(stats.table_gpa, new_site.frames) catch {
        stats.untracked += 1;
        return;
    };
    if (!entry.found_existing) entry.value_ptr.* = new_site;

    const site = entry.value_ptr;
    site.count += 1;
    site.total_bytes += len;
    site.live_bytes += len;
    site.peak_bytes = @max(site.peak_bytes, site.live_bytes);
    stats.blocks.putAssumeCapacity(address, .{ .site_index = entry.index, .start_ns = stats.now() });
    stats.traceLive(0, len);
}

/// Counts a change of size, and the new address of a block that moved. The
/// caller holds the lock.
fn change(
    /// The recorder.
    stats: *StatsAllocator,
    /// The block before the change.
    old: []u8,
    /// The address after the change.
    new_address: usize,
    /// The number of bytes after the change.
    new_len: usize,
) void {
    // A block that the tables do not have is already in `untracked`.
    const removed = stats.blocks.fetchRemove(@intFromPtr(old.ptr)) orelse return;
    const site = &stats.site_table.values()[removed.value.site_index];
    site.live_bytes -= old.len;
    stats.blocks.put(stats.table_gpa, new_address, removed.value) catch {
        stats.untracked += 1;
        stats.traceLive(old.len, 0);
        return;
    };
    site.total_bytes += new_len -| old.len;
    site.live_bytes += new_len;
    site.peak_bytes = @max(site.peak_bytes, site.live_bytes);
    stats.traceLive(old.len, new_len);
}

// `noinline`, so that `@returnAddress` is the place of the call.
/// The `alloc` of the allocator. It returns null when `child` has no memory. It
/// blocks while a different thread holds the lock.
noinline fn alloc(
    /// The `StatsAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The number of bytes.
    len: usize,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) ?[*]u8 {
    const stats: *StatsAllocator = @ptrCast(@alignCast(context));
    // The stack is read before the lock, which keeps the lock short.
    const site = stats.capture(@returnAddress(), return_address);

    stats.mutex.lockUncancelable(stats.io);
    defer stats.mutex.unlock(stats.io);
    const memory = stats.child.rawAlloc(len, alignment, return_address) orelse return null;
    stats.record(@intFromPtr(memory), len, site);
    return memory;
}

// The lock stays over each call to `child`. Without it, a second thread could get
// a freed address before the tables drop it.

/// The `resize` of the allocator. It returns what `child` returns, and counts the
/// change only when that is true.
fn resize(
    /// The `StatsAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The allocation to change.
    memory: []u8,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The new number of bytes.
    new_len: usize,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) bool {
    const stats: *StatsAllocator = @ptrCast(@alignCast(context));
    stats.mutex.lockUncancelable(stats.io);
    defer stats.mutex.unlock(stats.io);
    if (!stats.child.rawResize(memory, alignment, new_len, return_address)) return false;
    stats.change(memory, @intFromPtr(memory.ptr), new_len);
    return true;
}

/// The `remap` of the allocator. It returns what `child` returns, and counts the
/// change only when that is not null.
fn remap(
    /// The `StatsAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The allocation to change.
    memory: []u8,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The new number of bytes.
    new_len: usize,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) ?[*]u8 {
    const stats: *StatsAllocator = @ptrCast(@alignCast(context));
    stats.mutex.lockUncancelable(stats.io);
    defer stats.mutex.unlock(stats.io);
    const moved = stats.child.rawRemap(memory, alignment, new_len, return_address) orelse
        return null;
    stats.change(memory, @intFromPtr(moved), new_len);
    return moved;
}

/// The `free` of the allocator. It also adds the lifetime of the block to its site.
fn free(
    /// The `StatsAllocator`, as a type-erased pointer.
    context: *anyopaque,
    /// The allocation to free.
    memory: []u8,
    /// The alignment of the memory.
    alignment: Alignment,
    /// The return address of the caller, which `std` passes on.
    return_address: usize,
) void {
    const stats: *StatsAllocator = @ptrCast(@alignCast(context));
    stats.mutex.lockUncancelable(stats.io);
    defer stats.mutex.unlock(stats.io);
    stats.child.rawFree(memory, alignment, return_address);

    const removed = stats.blocks.fetchRemove(@intFromPtr(memory.ptr)) orelse return;
    const site = &stats.site_table.values()[removed.value.site_index];
    const lifetime_ns = stats.now() -| removed.value.start_ns;
    site.live_bytes -= memory.len;
    site.freed_count += 1;
    site.lifetime_total_ns += lifetime_ns;
    site.lifetime_max_ns = @max(site.lifetime_max_ns, lifetime_ns);
    stats.traceLive(memory.len, 0);
}
