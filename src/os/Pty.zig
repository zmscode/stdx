//! A program on a pseudo-terminal, for macOS and Linux. The program reads and
//! writes a terminal that is this process: a shell shows its prompt, and `ls`
//! gives colour. An `stdx.Io.Terminal.Emulator` reads what it writes.
//!
//! ```zig
//! var pty: stdx.os.Pty = try .spawn(gpa, .{
//!     .argv = &.{ "ls", "--color=always" },
//!     .environ = init.environ_map,
//! });
//! defer pty.deinit(io);
//!
//! var buffer: [4096]u8 = undefined;
//! while (true) {
//!     const len = pty.read(io, &buffer, null) catch |err| switch (err) {
//!         error.EndOfStream => break,
//!         else => |other| return other,
//!     };
//!     emulator.feed(buffer[0..len]);
//! }
//! ```
//!
//! Other systems get `error.Unsupported` from `spawn`.

const builtin = @import("builtin");
const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const posix = std.posix;
const terminal_module = @import("../Io/Terminal/terminal.zig");

// docs:context var init: std.process.Init = undefined;
// docs:context var emulator: stdx.Io.Terminal.Emulator = undefined;
// docs:context var buffer: [4096]u8 = undefined;
// docs:context var report: *const fn (std.process.Child.Term) void = undefined;

const Size = terminal_module.Size;
/// This file is the type itself.
const Pty = @This();

/// `true` on the systems that this file serves.
pub const is_supported = builtin.os.tag == .macos or builtin.os.tag == .linux;

const is_linux = builtin.os.tag == .linux;
/// The system calls. Linux calls them without libc.
const sys = if (is_linux) std.os.linux else std.c;

/// How a program ended.
pub const Term = std.process.Child.Term;

/// What `spawn` runs.
///
/// ```zig
/// const options: stdx.os.Pty.Options = .{ .argv = &.{"bash"}, .environ = init.environ_map };
/// ```
pub const Options = struct {
    /// The program and its arguments. The first is a path, or a name in `PATH`.
    argv: []const []const u8,
    /// The environment of the program. The call sets `TERM` and `COLORTERM` in a
    /// copy, and removes `LINES` and `COLUMNS`.
    environ: *const std.process.Environ.Map,
    /// The folder where the program starts. `null` keeps the folder of this one.
    cwd: ?[]const u8 = null,
    /// The rows and columns of the terminal.
    size: Size = .standard,
    /// The value of `TERM`.
    term: []const u8 = "xterm-256color",
};

/// The errors of `spawn`.
pub const SpawnError = Allocator.Error || error{
    /// The system has no pseudo-terminal, or this file does not serve it.
    Unsupported,
    /// No program of that name, or no such `cwd`.
    FileNotFound,
    /// The program cannot run.
    AccessDenied,
    /// The system has no more pseudo-terminals, processes or files.
    SystemResources,
    /// The system gave an error that the call does not know.
    Unexpected,
};

/// The errors of `read`.
pub const ReadError = Io.Cancelable || error{
    /// The program closed its terminal, so no more bytes come.
    EndOfStream,
    /// The system gave an error that the call does not know.
    Unexpected,
};

/// The errors of `write`.
pub const WriteError = error{
    /// The program closed its terminal.
    BrokenPipe,
    /// The system gave an error that the call does not know.
    Unexpected,
};

/// The side of the pseudo-terminal that this process reads and writes. It does not
/// block.
master: if (is_supported) posix.fd_t else void,
/// The process of the program, which leads its own session.
pid: if (is_supported) posix.pid_t else void,
/// How the program ended, after `tryWait` found it.
term: ?Term = null,

/// How long one wait for bytes is, so that a cancel request gets a turn.
const slice_ms = 50;

/// Starts a program with a pseudo-terminal as its controlling terminal.
///
/// ```zig
/// var pty: stdx.os.Pty = try .spawn(gpa, .{ .argv = &.{"vim"}, .environ = init.environ_map });
/// defer pty.deinit(io);
/// ```
///
/// Returns the program. Call `deinit` to end it and free its terminal.
///
/// Errors:
/// - `error.Unsupported`: not macOS or Linux.
/// - `error.FileNotFound`: no such program or `cwd`.
/// - `error.AccessDenied`: the program cannot run.
/// - `error.SystemResources`, `error.OutOfMemory`, `error.Unexpected`.
pub fn spawn(
    /// Holds the arguments for the time of the call.
    gpa: Allocator,
    /// What to run.
    options: Options,
) SpawnError!Pty {
    if (!is_supported) return error.Unsupported;
    if (options.argv.len == 0) return error.FileNotFound;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var plan: Plan = try .init(arena.allocator(), options);

    const master = try openMaster();
    errdefer _ = sys.close(master);
    plan.slave = try unlockSlave(master, &plan.slave_buffer);

    return .{ .master = master, .pid = try start(master, &plan) };
}

/// All that the new process needs. It is ready before the fork, because a process
/// between fork and exec must not allocate.
const Plan = struct {
    /// The paths to try, in order.
    paths: []const [*:0]const u8,
    /// The arguments.
    argv: [:null]const ?[*:0]const u8,
    /// The environment.
    environ: [:null]const ?[*:0]const u8,
    /// The folder, or `null`.
    cwd: ?[*:0]const u8,
    /// The size of the terminal.
    size: posix.winsize,
    /// Holds the path of the slave side.
    slave_buffer: [128]u8,
    /// The path of the slave side.
    slave: [*:0]const u8,

    /// Copies `options` into memory of `arena`.
    fn init(
        /// Owns the copies.
        arena: Allocator,
        /// What to run.
        options: Options,
    ) Allocator.Error!Plan {
        const argv = try arena.allocSentinel(?[*:0]const u8, options.argv.len, null);
        for (options.argv, argv) |from, *to| to.* = try arena.dupeSentinel(u8, from, 0);
        var environ = try options.environ.clone(arena);
        try environ.put("TERM", options.term);
        try environ.put("COLORTERM", "truecolor");
        _ = environ.swapRemove("LINES");
        _ = environ.swapRemove("COLUMNS");
        const block = try environ.createPosixBlock(arena, .{});

        return .{
            .paths = try searchPaths(arena, options.argv[0], options.environ),
            .argv = argv,
            .environ = block.slice,
            .cwd = if (options.cwd) |cwd| try arena.dupeSentinel(u8, cwd, 0) else null,
            .size = winsize(options.size),
            .slave_buffer = undefined,
            .slave = undefined,
        };
    }
};

/// Gives the paths where `name` can be.
fn searchPaths(
    /// Owns the paths.
    arena: Allocator,
    /// The name or path of a program.
    name: []const u8,
    /// Gives `PATH`.
    environ: *const std.process.Environ.Map,
) Allocator.Error![]const [*:0]const u8 {
    var paths: std.ArrayList([*:0]const u8) = .empty;
    if (std.mem.findScalar(u8, name, '/') != null) {
        try paths.append(arena, try arena.dupeSentinel(u8, name, 0));
        return paths.items;
    }
    const list = environ.get("PATH") orelse "/usr/local/bin:/usr/bin:/bin";
    var folders = std.mem.splitScalar(u8, list, ':');
    while (folders.next()) |folder| {
        const dir = if (folder.len == 0) "." else folder;
        try paths.append(arena, try std.fmt.allocPrintSentinel(arena, "{s}/{s}", .{ dir, name }, 0));
    }

    return paths.items;
}

/// Gives a size in the form of the system.
fn winsize(
    /// Rows and columns.
    size: Size,
) posix.winsize {
    return .{ .row = size.rows, .col = size.columns, .xpixel = 0, .ypixel = 0 };
}

/// Opens a new pseudo-terminal.
fn openMaster() SpawnError!posix.fd_t {
    const flags: posix.O = .{ .ACCMODE = .RDWR, .NOCTTY = true, .NONBLOCK = true, .CLOEXEC = true };

    return posix.openatZ(posix.AT.FDCWD, "/dev/ptmx", flags, 0) catch |err| switch (err) {
        error.FileNotFound, error.NoDevice => error.Unsupported,
        error.AccessDenied, error.PermissionDenied => error.AccessDenied,
        error.SystemFdQuotaExceeded, error.ProcessFdQuotaExceeded => error.SystemResources,
        // lint:allow switch_else: each other error of `open` is unknown here.
        else => error.Unexpected,
    };
}

// The requests of macOS that `grantpt`, `unlockpt` and `ptsname` use.
const darwin_grant = 0x2000_7454;
const darwin_unlock = 0x2000_7452;
const darwin_name = 0x4080_7453;
const darwin_set_controlling = 0x2000_7461;
const darwin_set_size = 0x8008_7467;

/// Makes one `ioctl` call. Returns `false` for an error.
fn control(
    /// The file.
    file: posix.fd_t,
    /// The request of the system.
    request: u32,
    /// The address or number that the request takes.
    argument: usize,
) bool {
    if (is_linux) return sys.errno(sys.ioctl(file, request, argument)) == .SUCCESS;

    return sys.ioctl(file, @bitCast(request), argument) != -1;
}

/// Lets a program open the other side, and gives its path.
fn unlockSlave(
    /// The master side.
    master: posix.fd_t,
    /// Holds the path.
    buffer: *[128]u8,
) SpawnError![*:0]const u8 {
    if (is_linux) {
        var locked: c_int = 0;
        var number: c_uint = 0;
        if (!control(master, sys.T.IOCSPTLCK, @intFromPtr(&locked))) return error.Unexpected;
        if (!control(master, sys.T.IOCGPTN, @intFromPtr(&number))) return error.Unexpected;
        const path = std.fmt.bufPrintSentinel(buffer, "/dev/pts/{d}", .{number}, 0) catch unreachable; // It fits.
        return path.ptr;
    }
    if (!control(master, darwin_grant, 0) or !control(master, darwin_unlock, 0)) return error.Unexpected;
    if (!control(master, darwin_name, @intFromPtr(buffer))) return error.Unexpected;

    return @ptrCast(buffer);
}

/// Gives the error of the last system call.
fn lastError(
    /// What the call returned.
    result: anytype,
) posix.E {
    return if (is_linux) sys.errno(result) else posix.errno(result);
}

/// Makes a pipe that closes when a program starts.
fn errorPipe() SpawnError![2]posix.fd_t {
    var ends: [2]posix.fd_t = undefined;
    if (is_linux) {
        if (lastError(sys.pipe2(&ends, .{ .CLOEXEC = true })) != .SUCCESS) return error.SystemResources;
        return ends;
    }
    if (sys.pipe(&ends) != 0) return error.SystemResources;
    for (ends) |side| _ = sys.fcntl(side, posix.F.SETFD, @as(c_int, posix.FD_CLOEXEC));

    return ends;
}

/// Forks, and starts the program in the new process.
///
/// Returns its process number. The new process reports a failure on a pipe, which
/// the start of the program closes.
fn start(
    /// The master side, which the new process closes.
    master: posix.fd_t,
    /// What to run.
    plan: *const Plan,
) SpawnError!posix.pid_t {
    const ends = try errorPipe();
    defer _ = sys.close(ends[0]);
    const result = sys.fork();
    if (lastError(result) != .SUCCESS) {
        _ = sys.close(ends[1]);
        return error.SystemResources;
    }
    const pid: posix.pid_t = @intCast(if (is_linux) @as(isize, @bitCast(result)) else result);
    if (pid == 0) {
        _ = sys.close(master);
        runChild(plan, ends[1]);
    }
    _ = sys.close(ends[1]);

    var code: [1]u8 = undefined;
    const len = posix.read(ends[0], &code) catch 0;
    if (len == 0) return pid;
    _ = waitFor(pid, 0);

    return switch (@as(posix.E, @fromBackingInt(@intCast(code[0])))) {
        .NOENT, .NOTDIR => error.FileNotFound,
        .ACCES, .PERM => error.AccessDenied,
        .NOMEM, .AGAIN, .MFILE, .NFILE => error.SystemResources,
        // lint:allow switch_else: the system has many error numbers.
        else => error.Unexpected,
    };
}

/// The new process. It takes the terminal and starts the program. Only calls that
/// are safe after a fork are permitted here.
fn runChild(
    /// What to run.
    plan: *const Plan,
    /// Gets the error number when the program cannot start.
    report: posix.fd_t,
) noreturn {
    const failure = takeTerminalAndExec(plan);
    const code = [1]u8{@intCast(@min(@backingInt(failure), 255))};
    _ = sys.write(report, &code, 1);
    if (is_linux) sys.exit_group(127) else sys._exit(127);
}

/// Returns the error only when the program did not start.
fn takeTerminalAndExec(
    /// What to run.
    plan: *const Plan,
) posix.E {
    // A new session has no terminal, so the next one that opens can be its own.
    _ = sys.setsid();
    const opened = if (is_linux)
        sys.open(plan.slave, .{ .ACCMODE = .RDWR }, 0)
    else
        sys.open(plan.slave, .{ .ACCMODE = .RDWR });
    if (lastError(opened) != .SUCCESS) return lastError(opened);
    const slave: posix.fd_t = @intCast(opened);
    const controlling: u32 = if (is_linux) sys.T.IOCSCTTY else darwin_set_controlling;
    _ = control(slave, controlling, 0);
    _ = control(slave, if (is_linux) sys.T.IOCSWINSZ else darwin_set_size, @intFromPtr(&plan.size));
    for (0..3) |standard| _ = sys.dup2(slave, @intCast(standard));
    if (slave > 2) _ = sys.close(slave);
    if (plan.cwd) |cwd| {
        const changed = sys.chdir(cwd);
        if (lastError(changed) != .SUCCESS) return lastError(changed);
    }
    resetSignals();

    var failure: posix.E = .NOENT;
    for (plan.paths) |path| {
        const result = sys.execve(path, plan.argv.ptr, plan.environ.ptr);
        const now = lastError(result);
        // A file that is there but cannot run tells more than a missing one.
        if (now != .NOENT and now != .NOTDIR) failure = now;
    }

    return failure;
}

/// Gives the program the usual actions of the signals, because it would keep the
/// ignored ones of this process.
fn resetSignals() void {
    const usual: posix.Sigaction = .{
        .handler = .{ .handler = posix.SIG.DFL },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    for ([_]posix.SIG{ .INT, .QUIT, .TERM, .HUP, .PIPE, .CHLD, .TSTP, .TTIN, .TTOU }) |signal| {
        posix.sigaction(signal, &usual, null);
    }
    const empty = posix.sigemptyset();
    posix.sigprocmask(posix.SIG.SETMASK, &empty, null);
}

/// Waits for bytes of the program, and reads them.
///
/// ```zig
/// // Only the bytes that are there now.
/// const len = try pty.read(io, &buffer, .zero);
/// ```
///
/// Returns the number of bytes. 0 means that none came within `limit`. The call
/// blocks the thread while it waits, and looks for a cancel request each 50 ms.
///
/// Errors:
/// - `error.EndOfStream`: the program closed its terminal.
/// - `error.Canceled`: the task was cancelled.
/// - `error.Unexpected`: the system failed.
pub fn read(
    /// The program.
    pty: *Pty,
    /// Looks for a cancel request.
    io: Io,
    /// Gets the bytes. It must not be empty.
    buffer: []u8,
    /// The longest wait. `null` waits until bytes come.
    limit: ?Io.Duration,
) ReadError!usize {
    if (!is_supported) return error.Unexpected;
    var left_ms: ?i64 = if (limit) |duration| duration.toMilliseconds() else null;
    // The limit or a cancel request ends the wait.
    while (left_ms == null or left_ms.? >= 0) {
        try io.checkCancel();
        const wait: i32 = @intCast(@min(left_ms orelse slice_ms, slice_ms));
        var fds = [1]posix.pollfd{.{ .fd = pty.master, .events = posix.POLL.IN, .revents = 0 }};
        const ready = posix.poll(&fds, wait) catch return error.Unexpected;
        if (ready > 0) {
            const len = posix.read(pty.master, buffer) catch |err| switch (err) {
                error.WouldBlock => 0,
                // Linux gives this after the last program closed the other side.
                error.InputOutput => return error.EndOfStream,
                // lint:allow switch_else: each other read error is unknown here.
                else => return error.Unexpected,
            };
            if (len == 0 and fds[0].revents & (posix.POLL.HUP | posix.POLL.ERR) != 0) return error.EndOfStream;
            if (len > 0) return len;
        }
        if (left_ms) |*left| {
            if (left.* == 0) break;
            left.* -= wait;
        }
    }

    return 0;
}

/// Writes input for the program, as much as the terminal takes now.
///
/// ```zig
/// const taken = try pty.write("ls\r");
/// ```
///
/// Returns the number of bytes that went in, which can be less than all, or 0.
/// Keep the rest and write it later. The call does not block, so a program that
/// does not read cannot stop this one.
///
/// Errors:
/// - `error.BrokenPipe`: the program closed its terminal.
/// - `error.Unexpected`: the system failed.
pub fn write(
    /// The program.
    pty: *Pty,
    /// The bytes, such as the code of a key.
    bytes: []const u8,
) WriteError!usize {
    if (!is_supported) return error.Unexpected;
    if (bytes.len == 0) return 0;
    const result = sys.write(pty.master, bytes.ptr, bytes.len);

    return switch (lastError(result)) {
        .SUCCESS => @intCast(result),
        .AGAIN, .INTR => 0,
        .IO, .PIPE => error.BrokenPipe,
        // lint:allow switch_else: the system has many error numbers.
        else => error.Unexpected,
    };
}

/// Tells the program the new size of its terminal, with `SIGWINCH`.
///
/// ```zig
/// try pty.resize(.{ .rows = 40, .columns = 100 });
/// ```
///
/// Errors:
/// - `error.Unexpected`: the system refused the size.
pub fn resize(
    /// The program.
    pty: *Pty,
    /// The new rows and columns.
    size: Size,
) error{Unexpected}!void {
    if (!is_supported) return error.Unexpected;
    const value = winsize(size);
    const request: u32 = if (is_linux) sys.T.IOCSWINSZ else darwin_set_size;
    if (!control(pty.master, request, @intFromPtr(&value))) return error.Unexpected;
}

/// Looks whether the program ended. It does not wait.
///
/// ```zig
/// if (pty.tryWait()) |term| report(term);
/// ```
///
/// Returns how it ended, or `null` while it runs. The result stays.
pub fn tryWait(
    /// The program.
    pty: *Pty,
) ?Term {
    if (!is_supported) return null;
    if (pty.term == null) pty.term = waitFor(pty.pid, posix.W.NOHANG);

    return pty.term;
}

/// Reads the end of a process. Returns `null` while it runs.
fn waitFor(
    /// The process.
    pid: posix.pid_t,
    /// 0 to wait, or `NOHANG`.
    flags: u32,
) ?Term {
    // Only a signal makes a second turn.
    for (0..64) |_| {
        var status: c_int = 0;
        const result = sys.waitpid(pid, &status, @intCast(flags));
        switch (lastError(result)) {
            .SUCCESS => {},
            .INTR => continue,
            // This process ignores `SIGCHLD`, or another part took the result.
            // lint:allow switch_else: each other error has the same effect.
            else => return .{ .unknown = 0 },
        }
        if (result == 0) return null;

        return termOf(@bitCast(status));
    }

    return null;
}

/// Reads the status of `waitpid`.
fn termOf(
    /// The status.
    status: u32,
) Term {
    if (posix.W.IFEXITED(status)) return .{ .exited = posix.W.EXITSTATUS(status) };
    if (posix.W.IFSIGNALED(status)) return .{ .signal = posix.W.TERMSIG(status) };

    return .{ .unknown = status };
}

/// Closes the terminal, ends the program when it still runs, and collects it. The
/// program gets `SIGHUP` first, and `SIGKILL` after 300 ms.
///
/// ```zig
/// defer pty.deinit(io);
/// ```
pub fn deinit(
    /// The program. Do not use it after this call.
    pty: *Pty,
    /// Measures the time to wait.
    io: Io,
) void {
    if (is_supported) {
        _ = sys.close(pty.master);
        if (pty.tryWait() == null) pty.end(io);
    }
    pty.* = undefined;
}

/// Ends the group of processes of the program.
fn end(
    /// The program, which still runs.
    pty: *Pty,
    /// Waits between the looks.
    io: Io,
) void {
    // A group that is gone needs no signal.
    posix.kill(-pty.pid, .HUP) catch {};
    for (0..30) |_| {
        if (pty.tryWait() != null) return;
        // A cancel request must not leave the program behind.
        Io.sleep(io, .fromMilliseconds(10), .awake) catch break;
    }
    posix.kill(-pty.pid, .KILL) catch {};
    pty.term = waitFor(pty.pid, 0);
}
