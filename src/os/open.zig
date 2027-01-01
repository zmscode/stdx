//! Opens a file or a URL in the program that the user selected for it.

const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;

/// The errors of `openWithDefaultApp`.
pub const OpenError = std.process.SpawnError || std.process.Child.WaitError || error{
    /// The target is empty, starts with `-`, or has an ASCII control byte.
    InvalidTarget,
    /// The system could not open the target.
    OpenFailed,
};

/// Opens `target`, as a double click does. It uses `open` on macOS, `xdg-open` on
/// Linux and the URL handler on Windows. No shell reads the target.
///
/// Do not give it a path or URL from a person that you do not trust: to open a
/// file can run a program. It waits for the helper, which on some Linux systems
/// waits for the application.
///
/// ```zig
/// try stdx.os.openWithDefaultApp(io, "https://ziglang.org/");
/// ```
///
/// Errors:
/// - `error.InvalidTarget`: `target` is empty, starts with `-`, or has an ASCII
///   control byte.
/// - `error.OpenFailed`: the helper did not exit with code 0.
/// - The errors of `std.process.spawn`, such as `error.FileNotFound` when
///   `xdg-open` is not installed.
/// - The errors of `std.process.Child.wait`, such as `error.Canceled`.
pub fn openWithDefaultApp(
    /// Starts the helper.
    io: Io,
    /// A path or a URL.
    target: []const u8,
) OpenError!void {
    if (target.len == 0 or target[0] == '-') return error.InvalidTarget;
    for (target) |byte| {
        if (std.ascii.isControl(byte)) return error.InvalidTarget;
    }

    const argv: []const []const u8 = switch (builtin.os.tag) {
        .macos => &.{ "open", target },
        .windows => &.{ "rundll32.exe", "url.dll,FileProtocolHandler", target },
        // lint:allow switch_else: each other system follows the desktop rules.
        else => &.{ "xdg-open", target },
    };
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    const term = try child.wait(io);
    if (term != .exited or term.exited != 0) return error.OpenFailed;
}
