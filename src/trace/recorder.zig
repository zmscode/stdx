//! The ring buffers of `stdx.trace`, and the writer of the trace file.
//!
//! `trace.zig` is the API. This file is apart from it so that the tests can use
//! small rings, with each value of the build option `trace`.
//!
//! ```zig
//! const Small = Recorder(2, 64);
//! Small.start(io);
//! Small.record(&site, .instant, 0);
//! try Small.write(writer);
//! ```

const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;
const Writer = std.Io.Writer;

// docs:context const Small = Recorder(2, 64);
// docs:context const site: Site = .{ .name = "load index", .source = @src() };
// docs:context var file_count: u64 = undefined;

/// The static data of one call site. An event holds a pointer to it, so that no
/// string is copied when the event is recorded.
///
/// ```zig
/// const site: Site = .{ .name = "load index", .source = @src() };
/// ```
pub const Site = struct {
    /// The name that the viewer shows.
    name: []const u8,
    /// Where the call is, or `null` when the call does not tell it.
    source: ?std.builtin.SourceLocation = null,
};

/// What an event says.
///
/// ```zig
/// const kind: Kind = .instant;
/// ```
pub const Kind = enum(u8) {
    /// A span starts.
    begin,
    /// A span ends.
    end,
    /// One point in time.
    instant,
    /// A new value of a counter.
    counter,
};

/// One entry of a ring. It is 32 bytes on a 64-bit target.
///
/// ```zig
/// const event: Event = .{ .time_ns = 12, .site = &site, .value = 0, .kind = .begin };
/// ```
pub const Event = extern struct {
    /// Nanoseconds on `std.Io.Clock.awake`.
    time_ns: u64,
    /// The call site. It is static data.
    site: *const Site,
    /// The value of a counter, and 0 for the other kinds.
    value: u64,
    /// What the event says.
    kind: Kind,
};

comptime {
    assert(@sizeOf(Event) <= 32);
}

/// The most spans that can be open inside each other on one thread in the file.
/// The writer leaves out the deeper ones.
pub const depth_max = 256;

/// One recorder, with its rings in static storage.
///
/// ```zig
/// const Small = Recorder(2, 64);
/// ```
///
/// Each pair of arguments gives one recorder, with its own state. The memory of
/// the rings is not in the binary, and the system gives a page of it at the
/// first write.
pub fn Recorder(
    /// The number of rings. Each thread that records takes one, and keeps it
    /// until the next `start`. At least 1.
    comptime threads_max: usize,
    /// The number of events that a ring holds. At least 1.
    comptime events_per_thread: usize,
) type {
    comptime assert(threads_max > 0);
    comptime assert(events_per_thread > 0);

    return struct {
        /// The state of one ring. Only its thread writes to it.
        const Ring = struct {
            /// The events recorded since `start`, also the overwritten ones.
            count: std.atomic.Value(u64) align(std.atomic.cache_line) = .init(0),
            /// The id of the thread that took the ring.
            thread_id: u64 = 0,
        };

        /// The ring of a thread.
        const Claim = struct {
            /// The `start` that the claim belongs to. 0 is no claim.
            generation: u32 = 0,
            /// The index of the ring. `threads_max` or more is no ring.
            index: usize = 0,
        };

        /// One state for each ring.
        var rings: [threads_max]Ring = @splat(.{});
        /// The events of each ring. Only those below `count` are read.
        var events: [threads_max][events_per_thread]Event = undefined;
        /// The number of threads that asked for a ring.
        var rings_taken: std.atomic.Value(usize) = .init(0);
        /// Goes up at each `start`, so that each thread takes a ring again.
        var generation: std.atomic.Value(u32) = .init(1);
        /// `record` does nothing when this is false.
        var recording: std.atomic.Value(bool) = .init(false);
        /// True after `halt`, until the next `start`.
        var halted: std.atomic.Value(bool) = .init(false);
        /// The events of the threads that got no ring.
        var dropped: std.atomic.Value(u64) = .init(0);
        /// Gives the time of each event. Set by `start`.
        var clock: Io = undefined;
        /// The time of `start`, which is time 0 in the file.
        var start_ns: u64 = 0;
        /// The ring of this thread.
        threadlocal var claim: Claim = .{};

        /// Removes all events and starts to record.
        ///
        /// ```zig
        /// Small.start(io);
        /// ```
        ///
        /// Do not call it while a different thread can record or write.
        pub fn start(
            /// Gives the time. Its `now` must be safe for all threads that record.
            io: Io,
        ) void {
            recording.store(false, .seq_cst);
            for (&rings) |*ring| ring.count.store(0, .monotonic);
            rings_taken.store(0, .monotonic);
            dropped.store(0, .monotonic);
            _ = generation.fetchAdd(1, .monotonic);
            clock = io;
            start_ns = now();
            halted.store(false, .monotonic);
            recording.store(true, .release);
        }

        /// Stops the recording. The events stay.
        ///
        /// ```zig
        /// Small.stop();
        /// ```
        pub fn stop() void {
            recording.store(false, .seq_cst);
        }

        /// Stops the recording for good, because the program is about to end.
        /// Only `start` starts it again.
        ///
        /// ```zig
        /// Small.halt();
        /// ```
        pub fn halt() void {
            halted.store(true, .seq_cst);
            recording.store(false, .seq_cst);
        }

        /// Records one event in the ring of this thread, with no lock.
        ///
        /// ```zig
        /// Small.record(&site, .counter, file_count);
        /// ```
        pub fn record(
            /// The call site. It must be static data.
            site: *const Site,
            /// What the event says.
            kind: Kind,
            /// The value of a counter, and 0 for the other kinds.
            value: u64,
        ) void {
            if (!recording.load(.acquire)) return;

            const ring_index = claimRing() orelse {
                _ = dropped.fetchAdd(1, .monotonic);
                return;
            };
            const ring = &rings[ring_index];
            const count = ring.count.load(.monotonic);
            events[ring_index][@intCast(count % events_per_thread)] = .{
                .time_ns = now(),
                .site = site,
                .value = value,
                .kind = kind,
            };
            // The writer reads only below `count`, so the event is whole there.
            ring.count.store(count + 1, .release);
        }

        /// The events that are lost because all rings were taken.
        ///
        /// ```zig
        /// const lost = Small.droppedCount();
        /// ```
        pub fn droppedCount() u64 {
            return dropped.load(.monotonic);
        }

        /// The events that are lost because a newer event took their place.
        ///
        /// ```zig
        /// const old = Small.overwrittenCount();
        /// ```
        pub fn overwrittenCount() u64 {
            var total: u64 = 0;
            for (rings[0..ringCount()]) |*ring| {
                total += ring.count.load(.acquire) -| events_per_thread;
            }
            return total;
        }

        /// Writes the events as Chrome Trace Event Format JSON.
        ///
        /// ```zig
        /// try Small.write(writer);
        /// ```
        ///
        /// The recording stops during the call, and events from then are lost.
        /// Each span in the output has a start and an end. The function does not
        /// allocate. It does not flush the writer.
        ///
        /// Errors:
        /// - `error.WriteFailed`: the writer failed.
        pub fn write(
            /// Gets the JSON.
            writer: *Writer,
        ) Writer.Error!void {
            const was_recording = recording.swap(false, .seq_cst);
            defer if (was_recording and !halted.load(.seq_cst)) recording.store(true, .release);

            const ring_count = ringCount();
            var end_ns = start_ns;
            for (0..ring_count) |ring_index| {
                const count = rings[ring_index].count.load(.acquire);
                if (count == 0) continue;
                const last = events[ring_index][@intCast((count - 1) % events_per_thread)];
                end_ns = @max(end_ns, last.time_ns);
            }

            var list: EventList = .{ .writer = writer, .start_ns = start_ns };
            try writer.writeAll("{\"traceEvents\":[");
            for (0..ring_count) |ring_index| try writeRing(&list, ring_index, end_ns);
            try writer.print(
                "\n],\"otherData\":{{\"dropped_events\":{d},\"overwritten_events\":{d}}}}}\n",
                .{ droppedCount(), overwrittenCount() },
            );
        }

        /// Writes the events of one ring, from the oldest. An end with no start
        /// is left out, and a span that is still open gets an end at `end_ns`.
        fn writeRing(
            /// Receives the events.
            list: *EventList,
            /// The ring to write.
            ring_index: usize,
            /// The time of the ends that the function adds, on the clock of `start`.
            end_ns: u64,
        ) Writer.Error!void {
            const ring = &rings[ring_index];
            const count = ring.count.load(.acquire);
            const len = @min(count, events_per_thread);
            var open: OpenSpans = .{};
            var previous_ns = list.start_ns;

            for (count - len..count) |event_index| {
                var event = events[ring_index][@intCast(event_index % events_per_thread)];
                // An event that a crash cut in half can have an old time.
                event.time_ns = @max(event.time_ns, previous_ns);
                previous_ns = event.time_ns;
                switch (event.kind) {
                    .begin => if (open.push(event.site)) try list.add(ring.thread_id, event),
                    .end => {
                        var closed = open.pop(event.site);
                        while (closed > 0) : (closed -= 1) {
                            event.site = open.sites[open.len + closed - 1];
                            try list.add(ring.thread_id, event);
                        }
                    },
                    .instant, .counter => try list.add(ring.thread_id, event),
                }
            }
            while (open.len > 0) {
                open.len -= 1;
                try list.add(ring.thread_id, .{
                    .time_ns = end_ns,
                    .site = open.sites[open.len],
                    .value = 0,
                    .kind = .end,
                });
            }
        }

        /// Returns the number of rings that a thread took since `start`.
        fn ringCount() usize {
            return @min(rings_taken.load(.acquire), threads_max);
        }

        /// The ring of this thread, or `null` when all rings are taken.
        fn claimRing() ?usize {
            const current = generation.load(.monotonic);
            if (claim.generation != current) {
                @branchHint(.unlikely);
                claim = .{ .generation = current, .index = rings_taken.fetchAdd(1, .acq_rel) };
                if (claim.index < threads_max) {
                    rings[claim.index].thread_id = std.Thread.getCurrentId();
                }
            }
            return if (claim.index < threads_max) claim.index else null;
        }

        /// Returns the time on the clock of `start`, in nanoseconds.
        fn now() u64 {
            return @intCast(Io.Clock.awake.now(clock).nanoseconds);
        }
    };
}

/// The spans of one thread that have a start and no end, while a ring is written.
const OpenSpans = struct {
    /// The sites, the outermost first.
    sites: [depth_max]*const Site = undefined,
    /// The number of open spans in `sites`.
    len: usize = 0,
    /// The open spans that are too deep for `sites`.
    hidden: usize = 0,

    /// Returns false when the span is too deep to write.
    fn push(
        /// The open spans. The call changes them.
        open: *OpenSpans,
        /// The site of the span that starts.
        site: *const Site,
    ) bool {
        if (open.len == depth_max) {
            open.hidden += 1;
            return false;
        }
        open.sites[open.len] = site;
        open.len += 1;
        return true;
    }

    /// Closes the span of `site` and each span inside it. Returns how many spans
    /// to end, which are then at `sites[len..]`. It is 0 for an end with no start.
    fn pop(
        /// The open spans. The call changes them.
        open: *OpenSpans,
        /// The site of the span that ends.
        site: *const Site,
    ) usize {
        if (open.hidden > 0) {
            open.hidden -= 1;
            return 0;
        }
        const found = std.mem.findScalarLast(*const Site, open.sites[0..open.len], site) orelse
            return 0;
        const closed = open.len - found;
        open.len = found;
        return closed;
    }
};

/// The `traceEvents` array of the file.
const EventList = struct {
    /// Receives the JSON.
    writer: *Writer,
    /// Time 0 of the file.
    start_ns: u64,
    /// The events written so far.
    len: usize = 0,

    /// Writes one event as a JSON object, after a comma when it is not the first.
    fn add(
        /// The array. The call changes its count.
        list: *EventList,
        /// The id of the thread of the event.
        thread_id: u64,
        /// The event to write.
        event: Event,
    ) Writer.Error!void {
        const writer = list.writer;
        const time_ns = event.time_ns -| list.start_ns;
        const phase: u8 = switch (event.kind) {
            .begin => 'B',
            .end => 'E',
            .instant => 'i',
            .counter => 'C',
        };

        if (list.len > 0) try writer.writeByte(',');
        list.len += 1;
        try writer.print("\n{{\"ph\":\"{c}\",\"name\":", .{phase});
        try std.json.Stringify.encodeJsonString(event.site.name, .{}, writer);
        // The format counts in microseconds.
        try writer.print(",\"ts\":{d}.{d:0>3},\"pid\":1,\"tid\":{d}", .{
            time_ns / std.time.ns_per_us,
            time_ns % std.time.ns_per_us,
            thread_id,
        });
        switch (event.kind) {
            .begin, .instant => {
                if (event.kind == .instant) try writer.writeAll(",\"s\":\"t\"");
                if (event.site.source) |source| {
                    try writer.writeAll(",\"args\":{\"file\":");
                    try std.json.Stringify.encodeJsonString(source.file, .{}, writer);
                    try writer.print(",\"line\":{d}}}", .{source.line});
                }
            },
            .counter => try writer.print(",\"args\":{{\"value\":{d}}}", .{event.value}),
            .end => {},
        }
        try writer.writeByte('}');
    }
};
