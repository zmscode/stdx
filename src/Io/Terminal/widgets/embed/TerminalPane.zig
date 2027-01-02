//! A program in a panel: a `stdx.os.Pty`, an `Emulator` and a `TerminalView` in
//! one part. A task of its own reads the output of the program, so the screen
//! stays quick.
//!
//! ```zig
//! const session: *stdx.Io.Terminal.Session = try .start(io, gpa, .{ .wake = true, .mouse = true });
//! defer session.stop();
//!
//! const pane: *stdx.Io.Terminal.TerminalPane = try .start(io, gpa, .{
//!     .argv = &.{"zsh"},
//!     .environ = init.environ_map,
//!     .session = session,
//! });
//! defer pane.stop();
//!
//! while (pane.status() == null) {
//!     try pane.update();
//!     const area = try session.frame();
//!     pane.draw(area, .{});
//!     try session.render();
//!     const event = try session.next(null) orelse continue;
//!     _ = try pane.handle(area, event);
//! }
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control = @import("../controls/control.zig");
const Session = @import("../../Session.zig");
const Pty = @import("../../../../os/Pty.zig");
const Emulator = @import("Emulator.zig");
const TerminalView = @import("TerminalView.zig");

const Size = terminal_module.Size;

// docs:context var init: std.process.Init = undefined;
// docs:context var session: *stdx.Io.Terminal.Session = undefined;
// docs:context var pane: *stdx.Io.Terminal.TerminalPane = undefined;
// docs:context var options: stdx.Io.Terminal.TerminalPane.Options = undefined;
// docs:context var area: @import("../../screen/Region.zig") = undefined;
// docs:context var frame: @import("../../screen/Region.zig") = undefined;
// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var focus: usize = undefined;

/// This file is the type itself.
const TerminalPane = @This();

/// The bytes of one part of the output.
const chunk_len = 4096;
/// The parts that can wait for `update`. Then the program must wait.
const chunks_max = 32;
/// The most bytes of input that can wait for a program that does not read.
const input_max = 1 << 20;

/// One part of the output.
const Chunk = struct {
    /// The bytes.
    data: [chunk_len]u8,
    /// The number of bytes.
    len: u16,
};

/// What `start` runs.
///
/// ```zig
/// const options: stdx.Io.Terminal.TerminalPane.Options = .{
///     .argv = &.{ "zig", "build", "test" },
///     .environ = init.environ_map,
///     .session = session,
/// };
/// ```
pub const Options = struct {
    /// The program and its arguments.
    argv: []const []const u8,
    /// The environment of the program. See `stdx.os.Pty.Options`.
    environ: *const std.process.Environ.Map,
    /// The folder of the program. `null` is the folder of this one.
    cwd: ?[]const u8 = null,
    /// The size before the first `draw`.
    size: Size = .standard,
    /// The most rows of history.
    scrollback_max: u32 = 2000,
    /// Its `wake` ends the wait of `next` when output comes. Start it with
    /// `.wake = true`. It must live longer than the pane. With `null`, call
    /// `update` often.
    session: ?*Session = null,
};

/// The errors of `start`.
pub const StartError = Pty.SpawnError || Emulator.ResizeError || Io.ConcurrentError;

/// Does the reads.
io: Io,
/// Owns the pane.
gpa: Allocator,
/// The program.
pty: Pty,
/// The screen of the program.
emulator: Emulator,
/// The place in the history.
view: TerminalView,
/// The news comes to it.
session: ?*Session,
/// The output that waits.
queue: Io.Queue(Chunk),
/// Holds the queue.
chunks: [chunks_max]Chunk,
/// The input that the program did not take yet.
input: std.ArrayList(u8),
/// The number of bytes of `input`, for the reading task.
input_len: std.atomic.Value(usize),
/// `true` after the program ended and the task read all output.
done: std.atomic.Value(bool),
/// Reads the output.
reader: Io.Future(void),

/// Starts a program, and a task that reads its output.
///
/// ```zig
/// const pane: *stdx.Io.Terminal.TerminalPane = try .start(io, gpa, options);
/// defer pane.stop();
/// ```
///
/// Returns the pane, in memory of `gpa`.
///
/// Errors:
/// - Those of `stdx.os.Pty.spawn`, such as `error.FileNotFound`.
/// - `error.ConcurrencyUnavailable`: `io` cannot run a task beside this one.
/// - `error.OutOfMemory`, `error.TooLarge`: no memory for the screen.
pub fn start(
    /// Does the reads. It must run concurrent tasks.
    io: Io,
    /// Owns the pane until `stop`.
    gpa: Allocator,
    /// What to run.
    options: Options,
) StartError!*TerminalPane {
    const pane = try gpa.create(TerminalPane);
    errdefer gpa.destroy(pane);
    pane.io = io;
    pane.gpa = gpa;
    pane.view = .{};
    pane.session = options.session;
    pane.queue = .init(&pane.chunks);
    pane.input = .empty;
    pane.input_len = .init(0);
    pane.done = .init(false);
    pane.emulator = try .init(gpa, options.size, .{ .scrollback_max = options.scrollback_max });
    errdefer pane.emulator.deinit();
    pane.pty = try .spawn(gpa, .{
        .argv = options.argv,
        .environ = options.environ,
        .cwd = options.cwd,
        .size = pane.emulator.size(),
    });
    errdefer pane.pty.deinit(io);
    pane.reader = try io.concurrent(readOutput, .{pane});

    return pane;
}

/// Ends the program when it still runs, and frees the pane.
///
/// ```zig
/// defer pane.stop();
/// ```
pub fn stop(
    /// The pane. Do not use it after this call.
    pane: *TerminalPane,
) void {
    pane.reader.cancel(pane.io);
    pane.pty.deinit(pane.io);
    pane.emulator.deinit();
    pane.input.deinit(pane.gpa);
    pane.gpa.destroy(pane);
}

/// The task that moves the output of the program to the queue.
fn readOutput(
    /// The pane. The task uses only its program, queue and flags.
    pane: *TerminalPane,
) void {
    var chunk: Chunk = undefined;
    var is_open = true;
    while (is_open) {
        const len = pane.pty.read(pane.io, &chunk.data, .fromMilliseconds(50)) catch |err| switch (err) {
            error.Canceled => return,
            error.EndOfStream, error.Unexpected => break,
        };
        if (len == 0) {
            // A child of the program can keep the terminal open after its end.
            is_open = pane.pty.tryWait() == null;
            if (pane.input_len.load(.acquire) > 0) pane.wake();
            continue;
        }
        chunk.len = @intCast(len);
        pane.queue.putOne(pane.io, chunk) catch return;
        pane.wake();
    }
    // The terminal can close a moment before the program ends.
    while (pane.pty.tryWait() == null) {
        Io.sleep(pane.io, .fromMilliseconds(10), .awake) catch return;
    }
    pane.done.store(true, .release);
    pane.wake();
}

/// Tells the session that there is news.
fn wake(
    /// The pane.
    pane: *TerminalPane,
) void {
    if (pane.session) |session| session.wake();
}

/// Takes the output that came, and sends the input that waits. Call it before
/// each frame.
///
/// ```zig
/// try pane.update();
/// ```
///
/// Errors:
/// - `error.Canceled`: the task was cancelled.
pub fn update(
    /// The pane.
    pane: *TerminalPane,
) Io.Cancelable!void {
    var one: [1]Chunk = undefined;
    // A program that writes without end must not stop the screen.
    const turns_max = chunks_max * 2;
    for (0..turns_max) |turn| {
        const count = pane.queue.get(pane.io, &one, 0) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.Closed => break,
        };
        if (count == 0) break;
        pane.emulator.feed(one[0].data[0..one[0].len]);
        pane.queueInput(pane.emulator.takeReplies());
        if (turn == turns_max - 1) pane.wake();
    }
    pane.flush();
}

/// Sends bytes to the program, such as a command and `\r`. The bytes that the
/// program cannot take now wait. More than 1 MiB of them are lost.
///
/// ```zig
/// pane.send("git status\r");
/// ```
pub fn send(
    /// The pane.
    pane: *TerminalPane,
    /// The input of the program.
    bytes: []const u8,
) void {
    pane.queueInput(bytes);
    pane.flush();
}

/// Adds bytes to the input that waits.
fn queueInput(
    /// The pane.
    pane: *TerminalPane,
    /// The bytes.
    bytes: []const u8,
) void {
    if (pane.input.items.len + bytes.len > input_max) return;
    // With no memory, the input is lost, as with a full terminal.
    pane.input.appendSlice(pane.gpa, bytes) catch return;
    pane.input_len.store(pane.input.items.len, .release);
}

/// Writes as much of the waiting input as the program takes.
fn flush(
    /// The pane.
    pane: *TerminalPane,
) void {
    if (pane.input.items.len == 0) return;
    // A program that closed its terminal takes no input.
    const taken = pane.pty.write(pane.input.items) catch pane.input.items.len;
    pane.input.replaceRangeAssumeCapacity(0, taken, &.{});
    pane.input_len.store(pane.input.items.len, .release);
}

/// Draws the program in `area`, and gives it the size of the region when that
/// changed. After the program ended, the last row tells how.
///
/// ```zig
/// pane.draw(area, .{ .focused = focus == 0 });
/// ```
pub fn draw(
    /// The pane.
    pane: *TerminalPane,
    /// Where to draw.
    area: Region,
    /// How to show it.
    options: TerminalView.DrawOptions,
) void {
    if (area.rows == 0 or area.columns == 0) return;
    pane.resize(.{ .rows = area.rows, .columns = area.columns });
    var shown = options;
    if (pane.status() != null) shown.focused = false;
    pane.view.draw(area, &pane.emulator, shown);
    const term = pane.status() orelse return;

    var buffer: [48]u8 = undefined;
    const text = switch (term) {
        .exited => |code| std.fmt.bufPrint(&buffer, " exited with {d} ", .{code}),
        .signal => |signal| std.fmt.bufPrint(&buffer, " ended by signal {d} ", .{@backingInt(signal)}),
        .stopped, .unknown => std.fmt.bufPrint(&buffer, " ended ", .{}),
    } catch return;
    area.row(area.rows - 1).print(text, .{ .reverse = true, .bold = true });
}

/// Gives the program and the emulator a new size.
fn resize(
    /// The pane.
    pane: *TerminalPane,
    /// The size of the region.
    size: Size,
) void {
    if (std.meta.eql(size, pane.emulator.size())) return;
    // With no memory for the new screen, the old one stays.
    pane.emulator.resize(size) catch return;
    // A program that ended has no use for a size.
    pane.pty.resize(pane.emulator.size()) catch {};
}

/// Takes a key, pasted text or the mouse, and sends it to the program. Give it
/// the events of the panel that has the focus, and the mouse events.
///
/// ```zig
/// if (focus == 0) _ = try pane.handle(area, event);
/// ```
///
/// Returns `.ignored` for an event that is not for the pane, `.changed` when the
/// history moved, and `.used` otherwise.
///
/// Errors:
/// - `error.OutOfMemory`: no memory for the input.
pub fn handle(
    /// The pane.
    pane: *TerminalPane,
    /// The region of `draw`.
    area: Region,
    /// The event.
    event: input_parser.Event,
) Allocator.Error!control.Result {
    var out: Io.Writer.Allocating = .init(pane.gpa);
    defer out.deinit();
    const result = pane.view.handle(area, event, &pane.emulator, &out.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
    };
    pane.send(out.written());

    return result;
}

/// Tells how the program ended.
///
/// ```zig
/// if (pane.status()) |term| {
///     // The program ended. An exit with 0 is a success.
///     if (term == .exited) std.debug.assert(term.exited == 0);
/// }
/// ```
///
/// Returns `null` while it runs, or while output is still to come.
pub fn status(
    /// The pane.
    pane: *const TerminalPane,
) ?Pty.Term {
    if (!pane.done.load(.acquire)) return null;

    return pane.pty.term;
}

/// Gives the title that the program set.
///
/// ```zig
/// frame.print(pane.title(), .{ .bold = true });
/// ```
///
/// Returns text with no control characters, or `""`.
pub fn title(
    /// The pane.
    pane: *const TerminalPane,
) []const u8 {
    return pane.emulator.title();
}
