//! Runs a command and shows its output while it works. Run it with
//! `zig build live -- <command>`. Without a command, it runs the tests and shows
//! their summary.

const std = @import("std");
const Io = std.Io;
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;

/// A panic puts the terminal back first.
pub const panic = Terminal.panic;

/// The most output that stays on the screen, in bytes.
const log_max = 1 << 20;

/// How a command that ran to its end did.
const Ended = struct { status: stdx.os.Status, duration: Io.Duration };

/// What the task that runs the command tells the screen.
const Message = union(enum) {
    /// A part of the output. The screen frees it.
    output: []u8,
    ended: Ended,
    failed: anyerror,
};

const Job = struct {
    io: Io,
    gpa: std.mem.Allocator,
    argv: []const []const u8,
    /// The environment of the command, which asks it for colour.
    environ: *const std.process.Environ.Map,
    session: *Terminal.Session,
    buffer: [64]Message = undefined,
    queue: Io.Queue(Message) = undefined,
    task: ?Io.Future(Io.Cancelable!void) = null,
    log: Terminal.StyledText = .{},
    /// How the last run ended, or `null` while it runs.
    end: ?Message = null,

    fn start(job: *Job) !void {
        job.stop();
        job.log.clear();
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
            // A cancel also stops the programs that the command started.
            .stop_children = true,
            .environ_map = job.environ,
        }, job, send) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => |other| return job.post(.{ .failed = other }),
        };
        defer result.deinit(job.gpa);
        try job.post(.{ .ended = .{ .status = result.status, .duration = result.duration } });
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
                .ended, .failed => job.end = message,
            };
        }
    }

    fn append(job: *Job, bytes: []const u8) !void {
        try job.log.appendAnsi(job.gpa, bytes);
        const len = job.log.text().len;
        if (len > log_max) job.log.removeStart(len - log_max / 2);
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var argv: std.ArrayList([]const u8) = .empty;
    for (args[1..]) |arg| try argv.append(arena, arg);
    if (argv.items.len == 0) try argv.appendSlice(arena, &.{ "zig", "build", "test", "--summary", "all" });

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

    // A program turns its colours off when its output is captured, unless asked.
    var environ = try init.environ_map.clone(arena);
    _ = environ.swapRemove("NO_COLOR");
    try environ.put("CLICOLOR_FORCE", "1");
    var job: Job = .{
        .io = init.io,
        .gpa = init.gpa,
        .argv = argv.items,
        .environ = &environ,
        .session = session,
    };
    defer job.log.deinit(job.gpa);
    defer job.stop();
    try job.start();
    try show(&job, try std.mem.join(arena, " ", argv.items));
}

fn show(job: *Job, command: []const u8) !void {
    const session = job.session;
    var view: Terminal.TextView = .{ .follow = true };
    var theme: Terminal.Theme = .dark;
    var look: Look = .{};
    var frame: usize = 0;
    try announce(job, command, frame);
    var is_open = true;
    while (is_open) : (frame +%= 1) {
        try draw(job, command, &view, theme, look, frame);
        // The spinner moves only while the command runs.
        const limit: ?Io.Duration = if (job.end == null) .fromMilliseconds(100) else null;
        const event = try session.next(limit) orelse continue;
        switch (event) {
            .wake => {
                const was_running = job.end == null;
                try job.receive();
                if (was_running and job.end != null) try announce(job, command, frame);
            },
            .colour_scheme => |scheme| theme = .of(scheme),
            .key => |key| {
                if (key.is(.char('q')) or key.is(.ctrl('c'))) is_open = false;
                if (key.is(.char('c'))) job.stop();
                if (key.is(.char('w'))) look.wrap = !look.wrap;
                if (key.is(.char('e'))) {
                    look.error_line = lineOf(job.log.text(), "error:");
                    if (look.error_line) |line| view.show(line);
                }
                if (key.is(.char('r'))) {
                    look.error_line = null;
                    view = .{ .follow = true };
                    try job.start();
                    try announce(job, command, frame);
                }
                _ = view.handle(event);
            },
            .mouse => _ = view.handle(event),
            .text, .resize, .focus, .unknown => {},
        }
    }
}

/// Puts the state in the title of the window, and tells the system when the
/// command ended, so that the user can look at something else.
fn announce(job: *Job, command: []const u8, frame: usize) !void {
    var state_buffer: [128]u8 = undefined;
    const state = try describe(&state_buffer, job.end, frame);
    var title: [Terminal.Session.title_len_max]u8 = undefined;
    const word = if (job.end == null) "running" else state;
    try job.session.setTitle(std.fmt.bufPrint(&title, "live: {s}", .{word}) catch "live");
    if (job.end != null) try job.session.notify(command, state);
}

/// How the user looks at the output.
const Look = struct {
    wrap: bool = true,
    /// The line with the first error, after `e`.
    error_line: ?usize = null,
};

/// The number of the first line with `needle`, from 1.
fn lineOf(text: []const u8, needle: []const u8) ?usize {
    const at = std.mem.find(u8, text, needle) orelse return null;

    return std.mem.countScalar(u8, text[0..at], '\n') + 1;
}

fn draw(
    job: *Job,
    command: []const u8,
    view: *Terminal.TextView,
    theme: Terminal.Theme,
    look: Look,
    frame: usize,
) !void {
    const area = try job.session.frame();
    const header, const body, const footer = area.splitRows(.{ .{ .fixed = 1 }, .fill, .{ .fixed = 1 } });
    var buffer: [128]u8 = undefined;
    const state = try describe(&buffer, job.end, frame);

    const column = header.printAt(.{}, state, theme.accent);
    _ = header.printAt(.{ .column = column + 2 }, command, theme.header);
    try theme.box(body, "Output", true);
    // A command can succeed and print nothing, so say what happened.
    const empty = if (job.end == null) "No output yet." else "The command printed nothing.";
    const has_output = job.log.text().len > 0;
    var shown = theme.textView();
    shown.wrap = look.wrap;
    shown.line_numbers = theme.muted;
    if (has_output) shown.spans = job.log.spans.items;
    const mark: Terminal.Style = .{
        .bold = true,
        .background = .{ .indexed = 52 },
        .underline = true,
        .underline_style = .curly,
        .underline_colour = .{ .basic = .bright_red },
    };
    if (look.error_line) |line| shown.mark = .{ .line = line, .style = mark };
    view.draw(body.inset(1), if (has_output) job.log.text() else empty, shown);
    footer.print("r run again   c cancel   e first error   w wrap   q quit", theme.muted);
    try job.session.render();
}

/// The words before the command: how it runs, or how it ended.
fn describe(buffer: []u8, end: ?Message, frame: usize) ![]const u8 {
    const message = end orelse
        return std.fmt.bufPrint(buffer, "{s} running", .{Terminal.draw.Spinner.dots.frame(frame)});
    const ended = switch (message) {
        .ended => |ended| ended,
        .failed => |err| if (err == error.Canceled) return "cancelled" else return @errorName(err),
        .output => unreachable,
    };
    const code = switch (ended.status) {
        .exited => |code| code,
        .signalled, .timed_out, .memory_exceeded, .unknown => return "stopped",
    };
    const milliseconds = ended.duration.toMilliseconds();
    const seconds = @divTrunc(milliseconds, 1000);
    const tenths = @divTrunc(@rem(milliseconds, 1000), 100);
    if (code == 0) return std.fmt.bufPrint(buffer, "passed in {d}.{d} s", .{ seconds, tenths });

    return std.fmt.bufPrint(buffer, "failed with code {d} in {d}.{d} s", .{ code, seconds, tenths });
}
