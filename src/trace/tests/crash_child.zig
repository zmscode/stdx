//! A program that records events and then crashes in the way that its first
//! argument names. `crash_test.zig` runs it.

const std = @import("std");
const stdx = @import("stdx");
const trace = stdx.trace;

pub const panic = std.debug.FullPanic(trace.onPanic);

pub const debug = struct {
    pub const handleSegfault = trace.onSegfault;
};

// `ReleaseFast` has no segfault handler unless the program asks for it.
pub const std_options: std.Options = .{ .enable_segfault_handler = true };

/// The `Io` of the crash handlers, so that a test can make the dump panic.
pub const std_options_debug_io: std.Io = .{
    .userdata = std.Io.Threaded.global_single_threaded.io().userdata,
    .vtable = &debug_vtable,
};

const debug_vtable: std.Io.VTable = table: {
    var table = std.Io.Threaded.global_single_threaded.io().vtable.*;
    table.dirCreateFile = createFile;
    break :table table;
};

/// True when the creation of the dump file must panic.
var panic_in_dump = false;

/// The threads of the `threads` mode that are ready to panic.
var ready: std.atomic.Value(usize) = .init(0);
const panicking_threads = 4;

fn createFile(
    userdata: ?*anyopaque,
    dir: std.Io.Dir,
    path: []const u8,
    flags: std.Io.Dir.CreateFileOptions,
) std.Io.File.OpenError!std.Io.File {
    if (panic_in_dump) {
        std.log.warn("the dump starts", .{});
        @panic("a panic during the dump");
    }
    const base = std.Io.Threaded.global_single_threaded.io().vtable;
    return base.dirCreateFile(userdata, dir, path, flags);
}

const Mode = enum { panic, assert, segfault, thread_segfault, threads, dump_panic, no_path };

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const mode = std.meta.stringToEnum(Mode, arguments[1]) orelse return error.UnknownMode;
    const path = arguments[2];
    trace.start(init.io, .{ .crash_path = if (mode == .no_path) null else path });

    const span = trace.begin(@src(), "outer");
    defer span.end();
    trace.instant("before the crash");

    switch (mode) {
        .panic, .no_path => @panic("boom"),
        .assert => std.debug.assert(arguments.len == 0),
        .segfault => segfault(),
        .thread_segfault => {
            const thread = try std.Thread.spawn(.{}, segfaultInSpan, .{});
            thread.join();
        },
        .threads => {
            var threads: [panicking_threads]std.Thread = undefined;
            for (&threads) |*thread| thread.* = try std.Thread.spawn(.{}, panicTogether, .{});
            for (threads) |thread| thread.join();
        },
        .dump_panic => {
            panic_in_dump = true;
            @panic("boom");
        },
    }
}

fn segfault() void {
    var address: usize = 8;
    _ = &address;
    const pointer: *volatile u32 = @ptrFromInt(address);
    pointer.* = 1;
}

fn segfaultInSpan() void {
    const span = trace.begin(@src(), "worker");
    defer span.end();
    segfault();
}

fn panicTogether() void {
    const span = trace.begin(@src(), "worker");
    defer span.end();
    _ = ready.fetchAdd(1, .seq_cst);
    while (ready.load(.seq_cst) < panicking_threads) std.atomic.spinLoopHint();
    @panic("boom");
}
