//! Runs a command and shows its output while it works. Run it with
//! `zig build live -- <command>`. Without a command, it runs `zig build test`.

const std = @import("std");
const Io = std.Io;
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

/// A panic puts the terminal back first.
pub const panic = Terminal.panic;

/// The most output that stays on the screen, in bytes.
const log_max = 1 << 20;

/// What the task that runs the command tells the screen.
const Message = union(enum) {
    /// A part of the output. The screen frees it.
    output: []u8,
    status: stdx.os.Status,
    failed: anyerror,
};

const Job = struct {
    io: Io,
    gpa: std.mem.Allocator,
    argv: []const []const u8,
    session: *Terminal.Session,
    buffer: [64]Message = undefined,
    queue: Io.Queue(Message) = undefined,
    task: ?Io.Future(Io.Cancelable!void) = null,
    log: std.ArrayList(u8) = .empty,
    /// How the last run ended, or `null` while it runs.
    end: ?Message = null,

    fn start(job: *Job) !void {
        job.stop();
        job.log.clearRetainingCapacity();
        job.end = null;
        job.queue = .init(&job.buffer);
        job.task = try job.io.concurrent(work, .{job});
    }

    /// Ends the task, and frees what it sent.
    fn stop(job: *Job) void {
        var task = job.task orelse return;
        task.cancel(job.io) catch {};
        job.task = null;
        job.receive() catch {};
        if (job.end == null) job.end = .{ .failed = error.Canceled };
    }

    /// Runs in a task of its own.
    fn work(job: *Job) Io.Cancelable!void {
        var result = stdx.os.runStreaming(job.gpa, job.io, job.argv, .{
            .stdout = .discard,
            .stderr = .discard,
        }, job, send) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => |other| return job.post(.{ .failed = other }),
        };
        defer result.deinit(job.gpa);
        try job.post(.{ .status = result.status });
    }

    fn send(job: *Job, _: stdx.os.Stream, bytes: []const u8) Io.Cancelable!void {
        const copy = job.gpa.dupe(u8, bytes) catch return;
        errdefer job.gpa.free(copy);
        try job.post(.{ .output = copy });
    }

    fn post(job: *Job, message: Message) Io.Cancelable!void {
        job.queue.putOne(job.io, message) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            // Nothing closes the queue.
            error.Closed => unreachable,
        };
        job.session.wake();
    }

    /// Takes all messages that wait.
    fn receive(job: *Job) !void {
        var batch: [16]Message = undefined;
        for (0..job.buffer.len) |_| {
            const count = try job.queue.get(job.io, &batch, 0);
            if (count == 0) return;
            for (batch[0..count]) |message| switch (message) {
                .output => |bytes| {
                    defer job.gpa.free(bytes);
                    try job.append(bytes);
                },
                .status, .failed => job.end = message,
            };
        }
    }

    fn append(job: *Job, bytes: []const u8) !void {
        try job.log.appendSlice(job.gpa, bytes);
        if (job.log.items.len <= log_max) return;
        const extra = job.log.items.len - log_max / 2;
        job.log.replaceRangeAssumeCapacity(0, extra, "");
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var argv: std.ArrayList([]const u8) = .empty;
    for (args[1..]) |arg| try argv.append(arena, arg);
    if (argv.items.len == 0) try argv.appendSlice(arena, &.{ "zig", "build", "test" });

    const options: Terminal.Session.Options = .{
        .mouse = true,
        .wake = true,
        .colour_scheme = true,
        .environ = init.environ_map,
    };
    const session = Terminal.Session.start(init.io, init.gpa, options) catch |err| switch (err) {
        error.NotATerminal => return std.log.err("this example needs a terminal", .{}),
        else => |other| return other,
    };
    defer session.stop();

    var job: Job = .{ .io = init.io, .gpa = init.gpa, .argv = argv.items, .session = session };
    defer job.log.deinit(job.gpa);
    defer job.stop();
    try job.start();
    try show(&job, try std.mem.join(arena, " ", argv.items));
}

fn show(job: *Job, command: []const u8) !void {
    const session = job.session;
    var view: Terminal.TextView = .{ .follow = true };
    var theme: Terminal.Theme = .dark;
    var frame: usize = 0;
    while (true) : (frame +%= 1) {
        try draw(job, command, &view, theme, frame);
        // The spinner moves only while the command runs.
        const limit: ?Io.Duration = if (job.end == null) .fromMilliseconds(100) else null;
        const event = try session.next(limit) orelse continue;
        switch (event) {
            .wake => try job.receive(),
            .colour_scheme => |scheme| theme = .of(scheme),
            .key => |key| {
                if (key.is(.char('q')) or key.is(.ctrl('c'))) return;
                if (key.is(.char('c'))) job.stop();
                if (key.is(.char('r'))) {
                    view = .{ .follow = true };
                    try job.start();
                }
                _ = view.handle(event);
            },
            .mouse => _ = view.handle(event),
            .text, .resize, .focus, .unknown => {},
        }
    }
}

fn draw(job: *Job, command: []const u8, view: *Terminal.TextView, theme: Terminal.Theme, frame: usize) !void {
    const area = try job.session.frame();
    const header, const body, const footer = area.splitRows(.{ .{ .fixed = 1 }, .fill, .{ .fixed = 1 } });
    var buffer: [128]u8 = undefined;
    const state = if (job.end) |end| switch (end) {
        .status => |status| switch (status) {
            .exited => |code| try std.fmt.bufPrint(&buffer, "ended with code {d}", .{code}),
            .signalled, .timed_out, .memory_exceeded, .unknown => "stopped",
        },
        .failed => |err| if (err == error.Canceled) "cancelled" else try std.fmt.bufPrint(&buffer, "{t}", .{err}),
        .output => unreachable,
    } else try std.fmt.bufPrint(&buffer, "{s} running", .{Terminal.draw.Spinner.dots.frame(frame)});

    const column = header.printAt(.{}, state, theme.accent);
    _ = header.printAt(.{ .column = column + 2 }, command, theme.header);
    try theme.box(body, "Output", true);
    view.draw(body.inset(1), job.log.items, theme.textView());
    footer.print("r run again   c cancel   arrows and wheel scroll   q quit", theme.muted);
    try job.session.render();
}
