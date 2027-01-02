//! Tells when the size of the terminal window changed.
//!
//! ```zig
//! var watcher = try stdx.os.ResizeWatcher.install(io, .stdout());
//! defer watcher.uninstall();
//!
//! // `Input` then gives a `.resize` event.
//! var input: stdx.Io.Terminal.Input = .init(.stdin(), &buffer);
//! input.resize = &watcher;
//! ```

const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;
const terminal = @import("../Io/Terminal/terminal.zig");

// docs:context var buffer: [256]u8 = undefined;
// docs:context var watcher: stdx.os.ResizeWatcher = undefined;
// docs:context var redraw: *const fn () anyerror!void = undefined;

/// This file as a type.
const ResizeWatcher = @This();

/// The errors of `install`.
pub const InstallError = Io.Cancelable || error{
    /// There is a watcher already. A process has only one.
    AlreadyInstalled,
};

/// The file of the terminal.
file: Io.File,
/// The size at the last look, or `null` when the file gave none. Only a system
/// with no `SIGWINCH` signal, such as Windows, updates it.
size: ?terminal.Size,

/// Tells if a watcher is installed.
var is_installed = false;
/// The signal handler sets it.
var is_changed: std.atomic.Value(bool) = .init(false);

/// Tells if the system sends `SIGWINCH`.
const has_signal = builtin.os.tag != .windows and builtin.os.tag != .wasi;
/// What `SIGWINCH` did before `install`.
var previous: if (has_signal) std.posix.Sigaction else void = undefined;

/// Starts to watch the window, for the whole process. Call it from one thread. On
/// POSIX it takes the `SIGWINCH` signal. Windows has no signal, so `changed`
/// compares the sizes.
///
/// ```zig
/// var watcher = try stdx.os.ResizeWatcher.install(io, .stdout());
/// defer watcher.uninstall();
/// ```
///
/// Returns the watcher. Call `uninstall` on it.
///
/// Errors:
/// - `error.AlreadyInstalled`: a watcher is there already.
/// - `error.Canceled`: the task was cancelled.
pub fn install(
    /// Does the requests.
    io: Io,
    /// Usually `.stdout()`.
    file: Io.File,
) InstallError!ResizeWatcher {
    if (is_installed) return error.AlreadyInstalled;
    const size = try terminal.windowSize(io, file);
    is_installed = true;
    is_changed.store(false, .monotonic);

    if (has_signal) {
        const action: std.posix.Sigaction = .{
            .handler = .{ .handler = onSignal },
            .mask = std.posix.sigemptyset(),
            .flags = std.posix.SA.RESTART,
        };
        std.posix.sigaction(.WINCH, &action, &previous);
    }

    return .{ .file = file, .size = size };
}

/// Stops the watch, and puts back what `SIGWINCH` did before.
///
/// ```zig
/// defer watcher.uninstall();
/// ```
pub fn uninstall(
    /// The watcher.
    watcher: *ResizeWatcher,
) void {
    if (has_signal) std.posix.sigaction(.WINCH, &previous, null);
    is_installed = false;
    watcher.* = undefined;
}

/// Tells if the size changed after the last call. It does not wait.
///
/// ```zig
/// if (try watcher.changed(io)) try redraw();
/// ```
///
/// Returns `true` one time for one or more changes.
///
/// Errors:
/// - `error.Canceled`: the task was cancelled.
pub fn changed(
    /// The watcher.
    watcher: *ResizeWatcher,
    /// Does the requests.
    io: Io,
) Io.Cancelable!bool {
    if (has_signal) return is_changed.swap(false, .monotonic);

    const size = try terminal.windowSize(io, watcher.file);
    defer watcher.size = size;

    return !std.meta.eql(size, watcher.size);
}

/// Records that the window changed. It runs in a signal handler.
fn onSignal(
    /// The signal, which is `SIGWINCH`.
    signal: std.posix.SIG,
) callconv(.c) void {
    _ = signal;
    is_changed.store(true, .monotonic);
}
