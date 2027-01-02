//! One line that the program writes again and again, for the progress of a
//! command that shows no full screen.

const std = @import("std");
const Io = std.Io;
const safe = @import("../text/safe.zig");

// docs:context var is_tty: bool = true;
// docs:context var live: stdx.Io.Terminal.draw.LiveLine = undefined;
// docs:context var name: []const u8 = "lint";
// docs:context var done: usize = 0;
// docs:context var total: usize = 1;

/// The type of this file: one line that changes in place.
const LiveLine = @This();

/// Gets the line. Use `stderr`, so that `stdout` stays clean.
terminal: Io.Terminal,
/// The cells of the window.
width: u16,
/// `false` writes nothing.
is_enabled: bool,
/// The mark of a line that is cut.
mark: []const u8,
/// `true` while a line shows.
is_shown: bool = false,

/// How `init` makes a line.
///
/// ```zig
/// const options: stdx.Io.Terminal.draw.LiveLine.Options = .{ .width = 80, .is_enabled = is_tty };
/// ```
pub const Options = struct {
    /// The cells of the window. A line takes one cell less, so it never wraps.
    width: u16,
    /// Give `false` for a pipe, a file or `TERM=dumb`.
    is_enabled: bool,
    /// The mark of a line that is cut. Use `..` for ASCII only.
    mark: []const u8 = "…",
};

/// Makes a live line. It writes nothing yet.
///
/// ```zig
/// var live: stdx.Io.Terminal.draw.LiveLine = .init(terminal, .{ .width = 80, .is_enabled = true });
/// ```
///
/// Returns the line.
pub fn init(
    /// Gets the line.
    terminal: Io.Terminal,
    /// The width, and whether it shows.
    options: Options,
) LiveLine {
    return .{
        .terminal = terminal,
        .width = options.width,
        .is_enabled = options.is_enabled,
        .mark = options.mark,
    };
}

/// Replaces the line with new text, and flushes the writer. Call `clear` before
/// any other output. You choose how often: it reads no clock.
///
/// ```zig
/// try live.set("{s}  run {d}/{d}", .{ name, done, total });
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn set(
    /// The line.
    live: *LiveLine,
    /// A format of `std.fmt`.
    comptime format: []const u8,
    /// Its values. A control character in them shows as `?`.
    args: anytype,
) Io.Writer.Error!void {
    if (!live.is_enabled) return;
    var whole: [safe.line_len_max]u8 = undefined;
    var fixed: Io.Writer = .fixed(&whole);
    // A line that is longer than the buffer is cut, as a long line is.
    fixed.print(format, args) catch {};
    var buffer: [safe.line_len_max]u8 = undefined;
    const text = safe.truncate(&buffer, fixed.buffered(), live.width -| 1, .{ .mark = live.mark });

    const out = live.terminal.writer;
    try out.writeAll("\r\x1b[2K");
    try out.writeAll(text);
    live.is_shown = true;
    try out.flush();
}

/// Removes the line, and flushes the writer. It does nothing when no line shows.
///
/// ```zig
/// try live.clear();
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn clear(
    /// The line.
    live: *LiveLine,
) Io.Writer.Error!void {
    if (!live.is_shown) return;
    try live.terminal.writer.writeAll("\r\x1b[2K");
    live.is_shown = false;
    try live.terminal.writer.flush();
}
