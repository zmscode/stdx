//! Stops the process groups of `run` when a signal interrupts this program.
//!
//! A program with a limit has its own process group, so a signal from the
//! terminal does not reach it. This guard handles the signal while such a program
//! runs. It kills each group, and then the signal has its earlier effect.
//!
//! ```zig
//! const slot = try Slot.acquire(io);
//! defer slot.release(io);
//! // Start the program in a new process group, then record it.
//! slot.started(pid);
//! ```

const std = @import("std");
const Io = std.Io;
const posix = std.posix;

// docs:context var pid: std.posix.pid_t = undefined;
// docs:context var child: std.process.Child = undefined;

/// The signals that interrupt a program, and that a person or the system sends.
const signals = [_]posix.SIG{ .INT, .TERM, .HUP, .QUIT };

/// The most programs with a limit that can run at one time.
const slot_count_max = 256;

/// The value of a slot that no `run` uses.
const slot_free: posix.pid_t = 0;
/// The value of a slot while its program starts, so its group has no number yet.
const slot_starting: posix.pid_t = -1;

/// The process group of each program. A signal handler reads it, so each item is
/// atomic.
var slots: [slot_count_max]std.atomic.Value(posix.pid_t) = @splat(.init(slot_free));
/// A signal that came while a program started, or 0.
var deferred_signal: std.atomic.Value(u32) = .init(0);
/// Protects `user_count`, `previous` and the installation of the handlers.
var mutex: Io.Mutex = .init;
/// The number of slots in use. The handlers are installed while it is not 0.
var user_count: usize = 0;
/// What each signal did before.
var previous: [signals.len]posix.Sigaction = undefined;

/// The place of one program in the guard.
///
/// ```zig
/// const slot = try Slot.acquire(io);
/// defer slot.release(io);
/// // Start the program in a new process group, then record it.
/// slot.started(pid);
/// ```
pub const Slot = struct {
    /// The index in the list of groups.
    index: usize,

    /// Takes a place, and installs the handlers if this is the first. Do this
    /// before the program starts, so that no signal comes between.
    ///
    /// ```zig
    /// const slot = try Slot.acquire(io);
    /// ```
    ///
    /// Returns the place. Call `release` on it.
    ///
    /// Errors:
    /// - `error.SystemResources`: all 256 places are in use.
    pub fn acquire(
        /// The system interface.
        io: Io,
    ) error{
        /// All 256 places are in use.
        SystemResources,
    }!Slot {
        mutex.lockUncancelable(io);
        defer mutex.unlock(io);

        const index = for (&slots, 0..) |*slot, index| {
            if (slot.load(.seq_cst) == slot_free) break index;
        } else return error.SystemResources;
        slots[index].store(slot_starting, .seq_cst);
        if (user_count == 0) install();
        user_count += 1;

        return .{ .index = index };
    }

    /// Records the process group of the program.
    ///
    /// ```zig
    /// slot.started(child.id.?);
    /// ```
    pub fn started(
        /// The place.
        slot: Slot,
        /// The process that leads the group.
        group: posix.pid_t,
    ) void {
        slots[slot.index].store(group, .seq_cst);
        raiseDeferred();
    }

    /// Gives the place back, and removes the handlers if this is the last.
    ///
    /// ```zig
    /// defer slot.release(io);
    /// ```
    pub fn release(
        /// The place.
        slot: Slot,
        /// The system interface.
        io: Io,
    ) void {
        slots[slot.index].store(slot_free, .seq_cst);
        // A program that did not start can leave a signal behind.
        raiseDeferred();

        mutex.lockUncancelable(io);
        defer mutex.unlock(io);
        user_count -= 1;
        if (user_count == 0) uninstall();
    }
};

/// Tells if a program has a place but no process group yet.
///
/// Returns `true` when there is one or more.
fn isStarting() bool {
    for (&slots) |*slot| {
        if (slot.load(.seq_cst) == slot_starting) return true;
    }

    return false;
}

/// Sends a signal again when each program has its group.
fn raiseDeferred() void {
    if (isStarting()) return;

    const number = deferred_signal.swap(0, .seq_cst);
    // The signal came once already, so a second send cannot fail.
    if (number != 0) posix.raise(@fromBackingInt(@intCast(number))) catch {};
}

/// Saves what each signal did before, and installs the handler. It does not
/// change a signal that the program ignores. The caller holds `mutex`.
fn install() void {
    const action: posix.Sigaction = .{
        .handler = .{ .sigaction = onSignal },
        .mask = posix.sigemptyset(),
        .flags = posix.SA.SIGINFO,
    };
    for (signals, &previous) |signal, *old| {
        posix.sigaction(signal, null, old);
        // A signal that the program ignores does not interrupt it.
        if (old.handler.handler != posix.SIG.IGN) posix.sigaction(signal, &action, null);
    }
}

/// Gives each signal its earlier action, unless different code replaced the
/// handler. The caller holds `mutex`.
fn uninstall() void {
    for (signals, &previous) |signal, *old| {
        var current: posix.Sigaction = undefined;
        posix.sigaction(signal, null, &current);
        // Do not remove a handler that different code installed later.
        if (current.handler.sigaction == &onSignal) posix.sigaction(signal, old, null);
    }
}

/// Runs in a signal handler, so it calls only functions that are safe there.
fn onSignal(
    /// The signal that came.
    signal: posix.SIG,
    /// The facts about the signal, for an earlier handler.
    info: *const posix.siginfo_t,
    /// The state of the processor, for an earlier handler.
    context: ?*anyopaque,
) callconv(.c) void {
    deferred_signal.store(@intCast(@backingInt(signal)), .seq_cst);
    var has_starting = false;
    for (&slots) |*slot| {
        const group = slot.load(.seq_cst);
        if (group == slot_starting) has_starting = true;
        // The negative number is the whole group. A failure means that it ended.
        if (group > 0) _ = posix.system.kill(-group, .KILL);
    }
    // The program that starts now sends the signal again, and then stops too.
    // A second look at the slots is wrong here: the program can start between the
    // two looks, and then nothing stops its group.
    if (has_starting) return;
    // A program that started since the signal came took it, and sends it again.
    if (deferred_signal.swap(0, .seq_cst) == 0) return;

    for (signals, &previous) |other, *old| {
        if (other == signal) forward(signal, old, info, context);
    }
}

/// Gives the signal the effect that it had before the guard.
fn forward(
    /// The signal that came.
    signal: posix.SIG,
    /// What the signal did before. It is not "ignore".
    old: *const posix.Sigaction,
    /// Goes to an earlier handler that takes it.
    info: *const posix.siginfo_t,
    /// Goes to an earlier handler that takes it.
    context: ?*anyopaque,
) void {
    if (old.handler.handler == posix.SIG.DFL) {
        posix.sigaction(signal, old, null);
        // The signal waits until the handler returns, and then ends the program.
        posix.raise(signal) catch {};
    } else if (old.flags & posix.SA.SIGINFO != 0) {
        old.handler.sigaction.?(signal, info, context);
    } else {
        old.handler.handler.?(signal);
    }
}
