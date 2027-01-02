//! A full screen program in one call. `start` sets up the terminal, and `stop` puts
//! it back.
//!
//! ```zig
//! const session: *stdx.Io.Terminal.Session = try .start(io, gpa, .{});
//! defer session.stop();
//!
//! var is_open = true;
//! while (is_open) {
//!     const area = try session.frame();
//!     area.print("q quits", .{});
//!     try session.render();
//!
//!     const event = try session.next(null) orelse continue;
//!     is_open = !(event == .key and event.key.is(.char('q')));
//! }
//! ```

const builtin = @import("builtin");
const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const terminal_module = @import("terminal.zig");
const RawMode = @import("input/RawMode.zig");
const Input = @import("input/Input.zig");
const Screen = @import("screen/Screen.zig");
const Region = @import("screen/Region.zig");
const input_parser = @import("input/input_parser.zig");
const Capabilities = @import("escape/Capabilities.zig");
const TerminalGuard = @import("../../os/TerminalGuard.zig");
const ResizeWatcher = @import("../../os/ResizeWatcher.zig");
const windows_console = @import("../../os/windows_console.zig");

// docs:context var init: std.process.Init = undefined;
// docs:context var field: stdx.Io.Terminal.TextField = undefined;
// docs:context var queue: std.Io.Queue([]const u8) = undefined;
// docs:context var line: []const u8 = undefined;

/// This file is the type itself.
const Session = @This();

/// What `start` sets up. Raw mode, the alternate screen and a hidden cursor are
/// always on.
///
/// ```zig
/// const session: *stdx.Io.Terminal.Session = try .start(io, gpa, .{
///     .mouse = true,
///     .environ = init.environ_map,
/// });
/// defer session.stop();
/// ```
pub const Options = struct {
    /// Reports mouse buttons, drags and the wheel. The user then cannot select text
    /// as usual.
    mouse: bool = false,
    /// Also reports the pointer while no button is down, for hover effects. It turns
    /// on `mouse` too.
    hover: bool = false,
    /// Gives pasted text as `.text`, and not as keys.
    paste: bool = true,
    /// Asks for the kitty keyboard protocol, for Super and keys that look the same.
    extended_keys: bool = false,
    /// Gives `.focus` events.
    focus: bool = false,
    /// Gives `.colour_scheme` events: one at once, and one at each change.
    colour_scheme: bool = false,
    /// Makes the terminal count a joined emoji as 2 cells, as the screen does.
    graphemes: bool = true,
    /// The environment of the program, such as `init.environ_map`. With it, a
    /// terminal with fewer colours gets the nearest ones.
    environ: ?*const std.process.Environ.Map = null,
    /// The colours of the terminal. `null` reads them from `environ`, and means
    /// all colours without it.
    colour_depth: ?terminal_module.ColourDepth = null,
    /// The longest wait at the start for the terminal to tell what it can do.
    /// Most answer at once. `null` does not ask, and uses `environ` only.
    query_timeout: ?Io.Duration = .fromMilliseconds(200),
    /// Lets other tasks end the wait of `next` with `wake`. The session then
    /// looks for news 50 times each second while no key comes.
    wake: bool = false,
    /// What Ctrl-C does. With `.bytes`, the program reads it and must end itself.
    interrupt_keys: RawMode.InterruptKeys = .bytes,
    /// Gives the keys. `null` means standard input, which has no value before the
    /// program runs on Windows.
    input: ?Io.File = null,
    /// Gets the screen. `null` means standard output.
    output: ?Io.File = null,
};

/// The errors of `start`.
pub const StartError = Allocator.Error || RawMode.EnableError || ResizeWatcher.InstallError ||
    TerminalGuard.InstallError || Screen.ResizeError || Io.Writer.Error || error{
    /// The terminal reads no escape codes.
    NotSupported,
};

/// The errors of `unpause`.
pub const UnpauseError = RawMode.EnableError || TerminalGuard.InstallError || Io.Writer.Error;

/// The errors of `runProgram`.
pub const RunProgramError = UnpauseError || std.process.SpawnError || std.process.Child.WaitError;

/// The errors of `frame`.
pub const FrameError = Screen.ResizeError || Io.Cancelable;

/// The errors of `next`.
pub const NextError = Input.NextError || error{
    /// The input ended, so no more events can come.
    EndOfStream,
};

/// Does the requests.
io: Io,
/// Owns the session and the screen.
gpa: Allocator,
/// What `start` got.
options: Options,
/// The frame. Set `screen.cursor` to show the cursor in a text field.
screen: Screen,
/// Reads the events.
input: Input,
/// Writes to the output.
writer: Io.File.Writer,
/// If the output gets colour.
mode: Io.Terminal.Mode,
/// The settings to put back.
raw: RawMode,
/// Tells when the window changed.
watcher: ResizeWatcher,
/// Puts the terminal back on a signal.
guard: TerminalGuard,
/// Holds one frame of output.
output_buffer: [1 << 16]u8,
/// Holds input.
input_buffer: [1024]u8,
/// What the terminal can do, from `environ` and its answers.
capabilities: Capabilities,
/// The title of `setTitle`.
title_buffer: [title_len_max]u8,
/// The bytes of the title. 0 keeps the title of the window.
title_len: usize,
/// Where the keys come from.
input_file: Io.File,
/// Where the screen goes.
output_file: Io.File,
/// `true` between `pause` and `unpause`.
is_paused: bool,
/// `wake` sets it.
wake_flag: std.atomic.Value(bool),

/// Puts the terminal in raw mode, changes to the alternate screen and hides the
/// cursor. A process can have only one session at a time. Call `stop` to end it.
///
/// A signal such as `kill` and a crash also put the terminal back. A panic does
/// so only when the root file declares `pub const panic = stdx.Io.Terminal.panic;`.
/// Without it, the user must type `reset`.
///
/// ```zig
/// const session: *stdx.Io.Terminal.Session = try .start(io, gpa, .{ .mouse = true });
/// defer session.stop();
/// ```
///
/// Returns the session, in memory of `gpa`. After an error, the terminal is as it
/// was before.
///
/// Errors:
/// - `error.NotATerminal`: the input or the output is not a terminal.
/// - `error.NotSupported`: the terminal reads no escape codes.
/// - `error.AlreadyInstalled`: a session, a guard or a watcher is there already.
/// - `error.OutOfMemory`, `error.TooLarge`: no memory for the screen.
/// - `error.WriteFailed`: the output failed.
/// - The other errors of `RawMode.enable` and `TerminalGuard.install`.
pub fn start(
    /// Does the requests.
    io: Io,
    /// Owns the session until `stop`.
    gpa: Allocator,
    /// What to set up.
    options: Options,
) StartError!*Session {
    const input_file = options.input orelse Io.File.stdin();
    const output_file = options.output orelse Io.File.stdout();
    if (!try output_file.isTty(io)) return error.NotATerminal;
    output_file.enableAnsiEscapeCodes(io) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        error.NotTerminalDevice, error.Unexpected => return error.NotSupported,
    };
    const session = try gpa.create(Session);
    errdefer gpa.destroy(session);

    session.io = io;
    session.gpa = gpa;
    session.options = options;
    session.input_file = input_file;
    session.output_file = output_file;
    session.mode = try terminal_module.detectMode(io, output_file);
    session.screen = try .init(gpa, try windowSize(io, output_file));
    errdefer session.screen.deinit(gpa);
    session.capabilities = if (options.environ) |environ| .fromEnvironment(environ) else .{};
    session.title_len = 0;
    try session.setUp();
    // Undo only what `setUp` did: the lines above free the screen and the session.
    errdefer {
        session.pause();
        session.watcher.uninstall();
    }
    try session.askTerminal();

    return session;
}

/// Changes the terminal. On an error it undoes what it did.
fn setUp(
    /// The session, with `io`, `options`, `mode`, `screen` and `title_len` set.
    session: *Session,
) StartError!void {
    const io = session.io;
    const options = session.options;
    session.watcher = try .install(io, session.output_file);
    errdefer session.watcher.uninstall();

    session.input = .init(session.input_file, &session.input_buffer);
    session.input.resize = &session.watcher;
    session.wake_flag = .init(false);
    session.is_paused = false;
    if (options.wake) session.input.wake_flag = &session.wake_flag;
    session.writer = session.output_file.writerStreaming(io, &session.output_buffer);
    try session.takeTerminal();
}

/// Starts raw mode and the screen, for `start` and `unpause`. On an error it
/// undoes what it did.
fn takeTerminal(
    /// The session, with `writer` set.
    session: *Session,
) (RawMode.EnableError || TerminalGuard.InstallError || Io.Writer.Error)!void {
    const keys = session.options.interrupt_keys;
    session.raw = try .enable(session.io, session.input_file, .{ .interrupt_keys = keys });
    errdefer session.raw.disable(session.io);
    session.guard = try .install(.{ .raw = session.raw, .output = session.output_file });
    errdefer session.guard.uninstall();
    errdefer session.leaveScreen();
    try session.enterScreen();
}

/// The most bytes of the title of `setTitle`.
pub const title_len_max = 128;

/// Asks the terminal what it can do, and sets the screen from it. A terminal that
/// does not answer keeps the guess.
fn askTerminal(
    /// A session after `setUp`.
    session: *Session,
) (Io.Writer.Error || Io.Cancelable)!void {
    if (session.options.query_timeout) |limit| {
        try session.writer.interface.writeAll(Capabilities.text_scale_query ++ Capabilities.query);
        try session.writer.interface.flush();
        session.input.readCapabilities(session.io, &session.capabilities, limit) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            // lint:allow switch_else: a failed read here shows again in `next`.
            else => {},
        };
    }
    session.screen.styled_underlines = session.capabilities.styled_underlines;
    session.screen.text_scaling = session.capabilities.text_scaling;
    session.screen.colour_depth = session.options.colour_depth orelse session.capabilities.colour_depth;
}

/// Writes the codes that `start` needs.
fn enterScreen(
    /// The session.
    session: *Session,
) Io.Writer.Error!void {
    // These codes are not colour, so `NO_COLOR` does not stop them.
    const control: Io.Terminal = .{ .writer = &session.writer.interface, .mode = .escape_codes };
    try terminal_module.enterAlternateScreen(control);
    try terminal_module.hideCursor(control);
    // Keeps the title of the window, for `leaveScreen`.
    try control.writer.writeAll("\x1b[22;2t");
    if (session.title_len > 0) try terminal_module.setTitle(control, session.title_buffer[0..session.title_len]);
    // The extended keys belong to a screen, so they come after the change.
    if (session.options.extended_keys) try terminal_module.enableExtendedKeys(control);
    if (session.options.mouse or session.options.hover) try terminal_module.enableMouse(control);
    if (session.options.hover) try terminal_module.enableMouseMotion(control);
    if (session.options.paste) try terminal_module.enablePaste(control);
    for (std.enums.values(Feature)) |feature| {
        if (wants(session.options, feature)) try terminal_module.enableFeature(control, feature);
    }
    try control.writer.flush();
}

const Feature = @import("escape/feature.zig").Feature;

/// Tells if a session asks the terminal for `feature`.
fn wants(
    /// The options of the session.
    options: Options,
    /// The feature.
    feature: Feature,
) bool {
    return switch (feature) {
        .focus => options.focus,
        .colour_scheme => options.colour_scheme,
        // A terminal without it loses nothing, because the signal stays.
        .resize_reports => true,
        .graphemes => options.graphemes,
    };
}

/// Undoes `enterScreen`, in the opposite order.
fn leaveScreen(
    /// The session. A write failure changes nothing.
    session: *Session,
) void {
    const control: Io.Terminal = .{ .writer = &session.writer.interface, .mode = .escape_codes };
    // A terminal that takes no more output has nothing that we can repair.
    for (std.enums.values(Feature)) |feature| {
        if (wants(session.options, feature)) terminal_module.disableFeature(control, feature) catch {};
    }
    if (session.options.paste) terminal_module.disablePaste(control) catch {};
    if (session.options.hover) terminal_module.disableMouseMotion(control) catch {};
    if (session.options.mouse or session.options.hover) terminal_module.disableMouse(control) catch {};
    if (session.screen.shown_pointer != .default) terminal_module.setPointer(control, .default) catch {};
    if (session.options.extended_keys) terminal_module.disableExtendedKeys(control) catch {};
    terminal_module.showCursor(control) catch {};
    control.writer.writeAll("\x1b[23;2t") catch {};
    terminal_module.leaveAlternateScreen(control) catch {};
    control.writer.flush() catch {};
}

/// Puts the terminal back as it was, and frees the session.
///
/// ```zig
/// defer session.stop();
/// ```
pub fn stop(
    /// The session. Do not use it after this call.
    session: *Session,
) void {
    session.pause();
    session.watcher.uninstall();
    session.screen.deinit(session.gpa);
    session.gpa.destroy(session);
}

/// Gives the terminal back for a time, such as for an editor or a pager: the usual
/// screen, with no raw mode. Call `unpause` before the next frame. It does nothing
/// when the session is paused already.
///
/// ```zig
/// session.pause();
/// defer session.unpause() catch {};
/// ```
pub fn pause(
    /// The session.
    session: *Session,
) void {
    if (session.is_paused) return;
    session.leaveScreen();
    session.screen.shown_pointer = .default;
    session.guard.uninstall();
    session.raw.disable(session.io);
    session.is_paused = true;
}

/// Takes the terminal again after `pause`. The next `render` writes all cells. It
/// does nothing when the session is not paused.
///
/// ```zig
/// try session.unpause();
/// ```
///
/// Errors: those of `RawMode.enable`, `TerminalGuard.install` and the output. The
/// session then stays paused.
pub fn unpause(
    /// The session.
    session: *Session,
) UnpauseError!void {
    if (!session.is_paused) return;
    try session.takeTerminal();
    // A part of an escape code from before has no use now.
    session.input.start = 0;
    session.input.end = 0;
    // An answer with the clipboard can still come.
    session.input.parser = .{ .clipboard_pending = session.input.parser.clipboard_pending };
    session.input.clipboard_deadline = null;
    session.screen.invalidate();
    session.is_paused = false;
}

/// Runs a program that uses the terminal, such as an editor, and comes back. While
/// it runs on a POSIX system, Ctrl-C and Ctrl-\ go to that program, and do not
/// end this one.
///
/// ```zig
/// _ = try session.runProgram(&.{ "vim", "+12", "src/main.zig" });
/// ```
///
/// Returns how the program ended.
///
/// Errors:
/// - `error.FileNotFound` and the other errors of `std.process.spawn`: the program
///   did not start. The session continues.
/// - Those of `unpause`.
pub fn runProgram(
    /// The session.
    session: *Session,
    /// The program and its arguments. The first is a name in `PATH` or a path.
    argv: []const []const u8,
) RunProgramError!std.process.Child.Term {
    const was_paused = session.is_paused;
    session.pause();
    const term = waitFor(session.io, session.input_file, session.output_file, argv);
    if (!was_paused) try session.unpause();

    return term;
}

/// Runs `argv` with the files of the session, and waits for its end.
fn waitFor(
    /// Does the requests.
    io: Io,
    /// Gives the keys of the other program.
    input_file: Io.File,
    /// Gets its screen.
    output_file: Io.File,
    /// The program and its arguments.
    argv: []const []const u8,
) RunProgramError!std.process.Child.Term {
    // The keys that interrupt reach this program also. A handler, and not "ignore",
    // because the other program would keep "ignore".
    const signals = if (has_signals) [_]std.posix.SIG{ .INT, .QUIT } else [_]void{};
    var previous: if (has_signals) [signals.len]std.posix.Sigaction else void = undefined;
    if (has_signals) {
        const action: std.posix.Sigaction = .{
            .handler = .{ .handler = onInterrupt },
            .mask = std.posix.sigemptyset(),
            .flags = std.posix.SA.RESTART,
        };
        for (signals, &previous) |signal, *old| std.posix.sigaction(signal, &action, old);
    }
    defer if (has_signals) {
        for (signals, &previous) |signal, *old| std.posix.sigaction(signal, old, null);
    };
    // A handler of this process only, so the other program keeps its own.
    if (builtin.os.tag == .windows) {
        // Without the handler, the keys end this program, as before.
        windows_console.setControlHandler(&onConsoleInterrupt, .add) catch {};
    }
    defer if (builtin.os.tag == .windows) {
        windows_console.setControlHandler(&onConsoleInterrupt, .remove) catch {};
    };
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .{ .file = input_file },
        .stdout = .{ .file = output_file },
    });
    defer child.kill(io);

    return child.wait(io);
}

/// `true` on a system with POSIX signals.
const has_signals = builtin.os.tag != .windows and builtin.os.tag != .wasi;

/// Takes Ctrl-C and Ctrl-Break while another program runs on Windows.
fn onConsoleInterrupt(
    /// The kind of console event.
    event: u32,
) callconv(.winapi) c_int {
    // 0 is Ctrl-C and 1 is Ctrl-Break. The window and system events go on.
    return @intFromBool(event <= 1);
}

/// Does nothing. A handler keeps this program alive, and the other program gets
/// the default action.
fn onInterrupt(
    /// The signal, which the handler does not use.
    _: std.posix.SIG,
) callconv(.c) void {}

/// Changes the title of the window. `stop` and `pause` put the old title back,
/// and `unpause` sets this one again. A title longer than `title_len_max` is cut.
///
/// ```zig
/// try session.setTitle("check: 2 errors");
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn setTitle(
    /// The session.
    session: *Session,
    /// The new title.
    title: []const u8,
) Io.Writer.Error!void {
    var len = @min(title.len, title_len_max);
    // The cut does not split a character.
    while (len > 0 and len < title.len and title[len] & 0xc0 == 0x80) len -= 1;
    @memcpy(session.title_buffer[0..len], title[0..len]);
    session.title_len = len;
    // The screen is not ours now. `unpause` sets the title.
    if (session.is_paused) return;
    const control: Io.Terminal = .{ .writer = &session.writer.interface, .mode = .escape_codes };
    try terminal_module.setTitle(control, session.title_buffer[0..len]);
    try control.writer.flush();
}

/// Asks the terminal to show a notification, with the code that it reads. A
/// terminal that cannot does nothing.
///
/// ```zig
/// try session.notify("check", "2 errors");
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn notify(
    /// The session.
    session: *Session,
    /// Who the notification is from, or `""`.
    title: []const u8,
    /// What it says.
    body: []const u8,
) Io.Writer.Error!void {
    const control: Io.Terminal = .{ .writer = &session.writer.interface, .mode = .escape_codes };
    try terminal_module.notify(control, session.capabilities.notifications, title, body);
    try control.writer.flush();
}

/// Asks the terminal to put `text` on the clipboard, also through SSH. It works
/// with `NO_COLOR` too, and does nothing while the session is paused.
///
/// ```zig
/// try session.copyToClipboard(field.text());
/// ```
///
/// Errors:
/// - `error.TooLong`: `text` is longer than `clipboard_size_max`.
/// - `error.WriteFailed`: the writer failed.
pub fn copyToClipboard(
    /// The session.
    session: *Session,
    /// Any bytes.
    text: []const u8,
) (Io.Writer.Error || error{TooLong})!void {
    if (session.is_paused) return;
    const control: Io.Terminal = .{ .writer = &session.writer.interface, .mode = .escape_codes };
    terminal_module.copyToClipboard(control, text) catch |err| switch (err) {
        // The mode is `escape_codes`.
        error.NotSupported => unreachable,
        error.TooLong => return error.TooLong,
        error.WriteFailed => return error.WriteFailed,
    };
    try control.writer.flush();
}

/// Asks for the text of the clipboard. It does not wait. The text comes later
/// from `next`, as `.text` events, in the same way as a paste. A terminal can
/// refuse, or ask the user first, and then no event comes. It does nothing while
/// the session is paused.
///
/// A long text comes in more than one event.
///
/// ```zig
/// try session.requestClipboard();
/// switch (try session.next(null) orelse return) {
///     .text => |text| field.insert(text),
///     else => {},
/// }
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn requestClipboard(
    /// The session.
    session: *Session,
) Io.Writer.Error!void {
    if (session.is_paused) return;
    session.input.parser.expectClipboard();
    const control: Io.Terminal = .{ .writer = &session.writer.interface, .mode = .escape_codes };
    terminal_module.requestClipboard(control) catch |err| switch (err) {
        // The mode is `escape_codes`.
        error.NotSupported => unreachable,
        error.WriteFailed => return error.WriteFailed,
    };
    try control.writer.flush();
}

/// Starts a frame. It gives the screen the size of the window, and empties it.
///
/// ```zig
/// const area = try session.frame();
/// ```
///
/// Returns the region of the whole screen, for this frame.
///
/// Errors:
/// - `error.OutOfMemory`, `error.TooLarge`: no memory for a larger window.
/// - `error.Canceled`: the task was cancelled.
pub fn frame(
    /// The session.
    session: *Session,
) FrameError!Region {
    const size = try windowSize(session.io, session.output_file);
    if (!std.meta.eql(size, session.screen.size)) try session.screen.resize(session.gpa, size);
    session.screen.clear();

    return session.screen.area();
}

/// Writes the cells that changed to the terminal.
///
/// ```zig
/// try session.render();
/// ```
///
/// The session must not be paused, which the function asserts.
///
/// Errors: those of `Screen.render`.
pub fn render(
    /// The session.
    session: *Session,
) Screen.RenderError!void {
    std.debug.assert(!session.is_paused);
    try session.screen.render(.{ .writer = &session.writer.interface, .mode = session.mode });
}

/// Waits for a key, a mouse action, pasted text or a new window size.
///
/// ```zig
/// // Wake 10 times each second, to move a spinner.
/// const event = try session.next(.fromMilliseconds(100)) orelse continue;
/// ```
///
/// Returns the event, or `null` when `limit` passed with no event. A slice in the
/// event stays valid until the next call.
///
/// Errors:
/// - `error.EndOfStream`: the input ended.
/// - `error.Canceled`: the task was cancelled.
/// - The read errors of `std.Io.File`.
pub fn next(
    /// The session.
    session: *Session,
    /// The longest wait. `null` waits for an event.
    limit: ?Io.Duration,
) NextError!?input_parser.Event {
    const event = if (limit) |duration|
        session.input.nextTimeout(session.io, duration) catch |err| switch (err) {
            error.Timeout => return null,
            // lint:allow switch_else: each other error goes to the caller.
            else => |other| return other,
        }
    else
        try session.input.next(session.io);

    return event orelse error.EndOfStream;
}

/// Makes `next` give a `.wake` event soon. Call it from another task after it
/// gave news to the program, such as a line in a `std.Io.Queue`. It is safe from
/// any thread. Many calls before `next` give one event. Asserts the `.wake`
/// option.
///
/// ```zig
/// try queue.putOne(io, line);
/// session.wake();
/// ```
pub fn wake(
    /// The session.
    session: *Session,
) void {
    std.debug.assert(session.options.wake);
    session.wake_flag.store(true, .release);
}

/// Gets the size of the window, with a size for a system that gives none.
fn windowSize(
    /// Does the request.
    io: Io,
    /// The file of the terminal.
    output: Io.File,
) Io.Cancelable!terminal_module.Size {
    return try terminal_module.windowSize(io, output) orelse .standard;
}
