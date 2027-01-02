//! Puts the terminal back when a signal ends the program, such as `kill` or a
//! closed window. `defer` does not run then.
//!
//! ```zig
//! const raw = try stdx.Io.Terminal.RawMode.enable(io, .stdin(), .{});
//! defer raw.disable(io);
//!
//! const guard = try stdx.os.TerminalGuard.install(.{ .raw = raw, .output = .stdout() });
//! defer guard.uninstall();
//! ```

const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;
const RawMode = @import("../Io/Terminal/input/RawMode.zig");
const windows_console = @import("windows_console.zig");

// docs:context var raw: stdx.Io.Terminal.RawMode = undefined;
// docs:context var guard: stdx.os.TerminalGuard = undefined;

/// This file as a type. Its value proves that `install` was called.
const TerminalGuard = @This();

/// The escape codes that undo each change that `stdx.Io.Terminal` can make: a
/// frame that is not complete, the styles, the extended keys, the mouse and its
/// pointer shape, the paste marks, the reports, the hidden cursor and the
/// alternate screen. The extended keys come before the alternate screen, because
/// each screen has its own.
pub const reset_all = "\x1b[?2026l\x1b]8;;\x1b\\\x1b[23;2t\x1b[0m\x1b[<u\x1b[?1006l\x1b[?1003l\x1b[?1002l\x1b]22;default\x1b\\\x1b[?2004l\x1b[?1004l\x1b[?2031l\x1b[?2048l\x1b[?2027l\x1b[?25h\x1b[?1049l";

/// What to put back.
///
/// ```zig
/// // Leave raw mode and reset the screen when a signal ends the program.
/// const options: stdx.os.TerminalGuard.Options = .{ .raw = raw, .output = .stdout() };
/// const guard = try stdx.os.TerminalGuard.install(options);
/// defer guard.uninstall();
/// ```
pub const Options = struct {
    /// The result of `RawMode.enable`, or `null` when there is no raw mode.
    raw: ?RawMode = null,
    /// Gets `reset`. Usually the file of your terminal writer.
    output: Io.File,
    /// The escape codes to write. It must stay valid until `uninstall`. Text that
    /// is still in a writer buffer does not come first, so it can be lost.
    reset: []const u8 = reset_all,
};

/// The errors of `install`.
pub const InstallError = error{
    /// There is a guard already. A process has only one.
    AlreadyInstalled,
    /// The system has no signals or console events.
    Unsupported,
};

/// A handler has no parameters of its own, so it reads this.
var active: ?Options = null;

/// Tells if the system has POSIX signals.
const is_posix = builtin.os.tag != .windows and builtin.os.tag != .wasi;

/// The signals that end a program, and that a person or the system sends.
const signals = if (is_posix) [_]std.posix.SIG{ .INT, .TERM, .HUP, .QUIT } else [_]void{};

/// The signals of a crash. A panic ends with `ABRT`.
const fault_signals = if (is_posix) [_]std.posix.SIG{ .SEGV, .BUS, .ILL, .FPE } else [_]void{};
/// Each signal that the guard handles.
const all_signals = if (is_posix) signals ++ fault_signals ++ [_]std.posix.SIG{.ABRT} else [_]void{};

/// What each signal did before.
var previous: if (is_posix) [all_signals.len]std.posix.Sigaction else void = undefined;

/// A panic handler that puts the terminal back, and then panics as usual. Without
/// it, the message of a panic goes to the alternate screen and is lost. Declare it
/// in the root file of the program.
///
/// ```zig
/// pub const panic = stdx.os.TerminalGuard.panic;
/// ```
pub const panic = std.debug.FullPanic(onPanic);

/// Puts the terminal back, then gives the panic to `std.debug.defaultPanic`.
fn onPanic(
    /// The text of the panic.
    message: []const u8,
    /// The first address of the stack trace, or `null` for the caller.
    first_trace_address: ?usize,
) noreturn {
    @branchHint(.cold);
    restore();
    std.debug.defaultPanic(message, first_trace_address orelse @returnAddress());
}

/// Puts the terminal back now, if there is a guard. It does this only one time, and
/// it is safe in a signal handler. Call it from a panic handler of your own.
///
/// The guard stays installed. Call `uninstall` before you call `install` again.
/// Without it, `SIGTERM` or a different guarded signal then does not end the
/// program, because the handler runs again and again.
///
/// ```zig
/// stdx.os.TerminalGuard.restore();
/// ```
pub fn restore() void {
    const options = active orelse return;
    // A second reset would move the cursor back over the text that came after.
    active = null;
    // Each result is ignored: the program ends, and nothing can repair it.
    if (builtin.os.tag == .windows) {
        windows_console.write(options.output.handle, options.reset);
        if (options.raw) |raw| {
            windows_console.restore(raw.file.handle, raw.saved.mode, raw.saved.output_code_page);
        }
    } else if (is_posix) {
        _ = std.posix.system.write(options.output.handle, options.reset.ptr, options.reset.len);
        if (options.raw) |raw| _ = std.posix.system.tcsetattr(raw.file.handle, .NOW, &raw.saved);
    }
}

/// Starts the guard for the whole process. Call it from one thread.
///
/// After the terminal is back, `SIGINT`, `SIGTERM`, `SIGHUP`, `SIGQUIT` and
/// `SIGABRT` have their usual effect, so the program still ends. A signal that the program ignores stays ignored. A crash, such as a
/// segmentation fault, also puts the terminal back, before its stack trace. A panic
/// needs `panic` in the root file to keep its message.
///
/// A different program can send `SIGSEGV`, `SIGBUS`, `SIGILL` or `SIGFPE`. The
/// guard then puts the terminal back, but that one signal does not end the
/// program.
///
/// ```zig
/// const guard = try stdx.os.TerminalGuard.install(.{ .output = .stdout() });
/// defer guard.uninstall();
/// ```
///
/// Returns the guard. Call `uninstall` on it.
///
/// Errors:
/// - `error.AlreadyInstalled`: a guard is there already.
/// - `error.Unsupported`: the system cannot do this.
pub fn install(
    /// What to put back.
    options: Options,
) InstallError!TerminalGuard {
    if (active != null) return error.AlreadyInstalled;
    active = options;
    errdefer active = null;

    switch (builtin.os.tag) {
        .windows => try windows_console.setControlHandler(&onConsoleEvent, .add),
        .wasi => return error.Unsupported,
        // lint:allow switch_else: each other system is a POSIX system.
        else => installSignals(),
    }

    return .{};
}

/// Removes the guard. It does not change the terminal.
///
/// ```zig
/// defer guard.uninstall();
/// ```
pub fn uninstall(
    /// The result of `install`.
    guard: TerminalGuard,
) void {
    _ = guard;
    switch (builtin.os.tag) {
        // The handler is there, so the removal cannot fail.
        .windows => windows_console.setControlHandler(&onConsoleEvent, .remove) catch {},
        .wasi => {},
        // lint:allow switch_else: each other system is a POSIX system.
        else => for (all_signals, &previous) |signal, *action| {
            std.posix.sigaction(signal, action, null);
        },
    }
    active = null;
}

/// Saves what each signal did before, and installs the handlers. It does not
/// change a signal that the program ignores.
fn installSignals() void {
    for (all_signals, &previous) |signal, *old| {
        const is_fault = std.mem.findScalar(std.posix.SIG, &fault_signals, signal) != null;
        const action: std.posix.Sigaction = .{
            .handler = .{ .handler = if (is_fault) onFault else onSignal },
            .mask = std.posix.sigemptyset(),
            .flags = 0,
        };
        std.posix.sigaction(signal, null, old);
        if (old.handler.handler != std.posix.SIG.IGN) std.posix.sigaction(signal, &action, null);
    }
}

/// Gives one signal its earlier action again.
fn putBack(
    /// A signal of `all_signals`.
    signal: std.posix.SIG,
) void {
    for (all_signals, &previous) |other, *action| {
        if (other == signal) std.posix.sigaction(signal, action, null);
    }
}

/// Runs in a signal handler, so it calls only functions that are safe there.
fn onSignal(
    /// The signal that came.
    signal: std.posix.SIG,
) callconv(.c) void {
    restore();
    putBack(signal);
    // The signal waits until this handler returns, and then has its old effect.
    std.posix.raise(signal) catch {};
}

/// A fault happens again when its handler returns. The old handler then gets it,
/// with the address and the stack of the fault.
fn onFault(
    /// The signal of the fault.
    signal: std.posix.SIG,
) callconv(.c) void {
    restore();
    putBack(signal);
}

/// Puts the terminal back at a console event, such as Ctrl-C. Windows runs this
/// on a thread of its own.
///
/// Returns 0, which means that it did not handle the event.
fn onConsoleEvent(
    /// The kind of console event. Each kind has the same effect.
    event: u32,
) callconv(.winapi) c_int {
    _ = event;
    restore();

    // Not handled, so the next handler ends the process.
    return 0;
}
