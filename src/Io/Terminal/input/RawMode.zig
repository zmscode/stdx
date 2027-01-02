//! Raw mode: the program gets each key at once, and the terminal does not show
//! it.
//!
//! ```zig
//! const raw = try stdx.Io.Terminal.RawMode.enable(io, .stdin(), .{});
//! // Puts the terminal back as it was, also when the next lines fail.
//! defer raw.disable(io);
//! ```

const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;
const windows = std.os.windows;
const windows_console = @import("../../../os/windows_console.zig");

// docs:context var raw: RawMode = undefined;

/// This file is the type itself.
const RawMode = @This();

/// What Ctrl-C and the other interrupt keys do.
///
/// ```zig
/// // Ctrl-C stops the program, as in a usual program.
/// const keys: stdx.Io.Terminal.RawMode.InterruptKeys = .signals;
/// ```
pub const InterruptKeys = enum {
    /// The program reads them as bytes, so Ctrl-C is the byte 3.
    bytes,
    /// They stop or pause the program, as usual. `disable` does not run then.
    signals,
};

/// The settings of `enable`.
///
/// ```zig
/// const raw = try stdx.Io.Terminal.RawMode.enable(io, .stdin(), .{ .interrupt_keys = .signals });
/// defer raw.disable(io);
/// ```
pub const Options = struct {
    /// What Ctrl-C does.
    interrupt_keys: InterruptKeys = .bytes,
};

/// The errors of `enable`.
pub const EnableError = Io.Cancelable || Io.UnexpectedError || error{
    /// The file is not a terminal, such as a pipe.
    NotATerminal,
    /// The program is in the background, and has no parent that controls it.
    ProcessOrphaned,
};

/// The terminal that changed.
file: Io.File,
/// Its settings before `enable`.
saved: Saved,

/// The settings of one system that `disable` puts back.
const Saved = switch (builtin.os.tag) {
    .windows => struct {
        /// The input mode of the console.
        mode: windows.DWORD,
        /// The code page of the output.
        output_code_page: u32,
    },
    .wasi => void,
    // lint:allow switch_else: each other system is a POSIX system.
    else => std.posix.termios,
};

/// Puts the terminal of `file` in raw mode. Output does not change, so `\n`
/// still starts a new line. On Windows the console also reads output as UTF-8
/// until `disable`.
///
/// A panic or `std.process.exit` does not run `defer`. The terminal then stays in
/// raw mode, and the user can type `reset` to repair it.
///
/// ```zig
/// const raw = try stdx.Io.Terminal.RawMode.enable(io, .stdin(), .{});
/// defer raw.disable(io);
/// ```
///
/// Returns the settings to restore. Give them to `disable`.
///
/// Errors:
/// - `error.NotATerminal`: `file` is not a terminal.
/// - `error.Canceled`, `error.ProcessOrphaned` and `error.Unexpected`: the system
///   refused.
pub fn enable(
    /// Does the requests on Windows.
    io: Io,
    /// The input, usually `.stdin()`.
    file: Io.File,
    /// What Ctrl-C does.
    options: Options,
) EnableError!RawMode {
    return switch (builtin.os.tag) {
        .windows => enableWindows(io, file, options),
        .wasi => error.NotATerminal,
        // lint:allow switch_else: each other system is a POSIX system.
        else => enablePosix(file, options),
    };
}

/// Puts back the settings that the terminal had before `enable`. It returns no
/// error, so that `defer` can call it, and ignores a failure of the system.
///
/// ```zig
/// defer raw.disable(io);
/// ```
pub fn disable(
    /// The result of `enable`.
    raw: RawMode,
    /// Does the requests on Windows.
    io: Io,
) void {
    switch (builtin.os.tag) {
        .windows => {
            windows_console.setOutputCodePage(raw.saved.output_code_page);
            var request = windows.CONSOLE.USER_IO.SET_MODE(raw.saved.mode);
            // Only a cancelled task fails here, and the caller cannot repair it.
            _ = request.operate(io, raw.file) catch {};
        },
        .wasi => {},
        // lint:allow switch_else: each other system is a POSIX system.
        else => {
            // The terminal is gone, so there is nothing to restore.
            std.posix.tcsetattr(raw.file.handle, .NOW, raw.saved) catch {};
        },
    }
}

/// `enable` for a POSIX system.
fn enablePosix(
    /// The input.
    file: Io.File,
    /// What Ctrl-C does.
    options: Options,
) EnableError!RawMode {
    const saved = std.posix.tcgetattr(file.handle) catch |err| switch (err) {
        error.NotATerminal => return error.NotATerminal,
        error.Unexpected => return error.Unexpected,
    };
    var raw = saved;

    // Input bytes come as they are: no new line changes, and no flow control keys.
    raw.iflag.BRKINT = false;
    raw.iflag.ICRNL = false;
    raw.iflag.INPCK = false;
    raw.iflag.ISTRIP = false;
    raw.iflag.IXON = false;
    raw.cflag.CSIZE = .CS8;
    // No echo, no wait for a full line, and no special keys.
    raw.lflag.ECHO = false;
    raw.lflag.ECHONL = false;
    raw.lflag.ICANON = false;
    raw.lflag.IEXTEN = false;
    raw.lflag.ISIG = options.interrupt_keys == .signals;
    // A read waits for one byte.
    raw.cc[@backingInt(std.posix.V.MIN)] = 1;
    raw.cc[@backingInt(std.posix.V.TIME)] = 0;

    try std.posix.tcsetattr(file.handle, .NOW, raw);

    return .{ .file = file, .saved = saved };
}

/// `enable` for the Windows console.
fn enableWindows(
    /// Does the requests.
    io: Io,
    /// The input.
    file: Io.File,
    /// What Ctrl-C does.
    options: Options,
) EnableError!RawMode {
    const processed_input: windows.DWORD = 0x0001;
    const line_input: windows.DWORD = 0x0002;
    const echo_input: windows.DWORD = 0x0004;
    // Keys such as the arrows come as the same escape codes as on other systems.
    const virtual_terminal_input: windows.DWORD = 0x0200;

    var get = windows.CONSOLE.USER_IO.GET_MODE;
    switch (try get.operate(io, file)) {
        .SUCCESS => {},
        // lint:allow switch_else: each other status means that this is no console.
        else => return error.NotATerminal,
    }

    var mode = get.Data & ~(line_input | echo_input | processed_input);
    mode |= virtual_terminal_input;
    if (options.interrupt_keys == .signals) mode |= processed_input;

    var set = windows.CONSOLE.USER_IO.SET_MODE(mode);
    switch (try set.operate(io, file)) {
        .SUCCESS => {},
        // lint:allow switch_else: each other status is a failure of the console.
        else => |status| return windows.unexpectedStatus(status),
    }

    const output_code_page = windows_console.useUtf8Output();

    return .{ .file = file, .saved = .{ .mode = get.Data, .output_code_page = output_code_page } };
}
