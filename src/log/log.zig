//! A `std.log` backend that adds what the default output does not have.
//!
//! It adds a time on each line, a level that can change at run time, escaping and
//! a copy of the log in a file.
//!
//! The overview of the module is in `docs/log.md`, beside this file.
//!
//! ```zig
//! // In the root file of a program, send `std.log` to this backend. Without
//! // `.log_level = .debug`, `std` drops records before `logFn` sees them.
//! const options: std.Options = .{ .log_level = .debug, .logFn = stdx.log.logFn };
//! std.debug.assert(options.log_level == .debug);
//! ```

const std = @import("std");
const Io = std.Io;
const ListFile = @import("../zon/zon.zig").ListFile;
const terminal_module = @import("../Io/Terminal/terminal.zig");
const Time = @import("../time/Time.zig");
const rfc3339 = @import("../time/rfc3339.zig");

pub const Throttle = @import("Throttle.zig");

/// The longest message, in bytes. A longer message is cut and ends in `...`.
pub const message_len_max = 4096;

/// The file format of an export. The build option `-Dlog_export` selects it.
///
/// ```zig
/// // Tell the user when this build cannot write a log file.
/// if (stdx.log.export_format == .none) std.debug.assert(@TypeOf(stdx.log.export_format) == stdx.log.Format);
/// ```
pub const Format = enum {
    /// No file. `exportTo` does nothing.
    none,
    /// The lines of the terminal, with the date and no colour.
    txt,
    /// One ZON list of records, which `std.zon` reads back.
    zon,
};

/// The format of this build.
pub const export_format: Format =
    @field(Format, @tagName(@import("build_options").log_export));

/// The errors of `exportTo`: those of opening the file, and one of its own.
///
/// ```zig
/// try stdx.log.exportTo(io, .cwd(), "first.log");
/// defer stdx.log.closeExport();
/// // In a build with a file format, a second export is an error.
/// const second = stdx.log.exportTo(io, .cwd(), "second.log");
/// if (stdx.log.export_format == .none) {
///     try second;
/// } else {
///     try std.testing.expectError(error.AlreadyExporting, second);
/// }
/// ```
pub const ExportError = error{
    /// There is an export already.
    AlreadyExporting,
} || ListFile.OpenError;

/// One log call. A `.zon` export holds a list of these.
const Entry = struct {
    /// Seconds since 1970, UTC.
    unix_s: u64,
    /// How much the record matters.
    level: std.log.Level,
    /// The name of the scope, or `null` for the default scope.
    scope: ?[]const u8,
    /// The message, without a newline at the end.
    message: []const u8,
};

/// Where `logFn` writes each record.
///
/// ```zig
/// // A tool whose output is its log.
/// const stream: stdx.log.Stream = .stdout;
/// stdx.log.setStream(stream);
/// ```
pub const Stream = enum(u8) {
    /// Standard error, as `std.log` does. This is the start value.
    stderr,
    /// Standard output, where the records mix with the output of the program.
    stdout,
    /// The file of the export only. A record that the file does not get goes to
    /// stdout.
    file,
};

/// The section of `config.zon` for this module. Put it in your settings type, and
/// `stdx.config.File` adds its text to a new file.
///
/// ```zig
/// const Settings = struct { log: stdx.log.Settings = .{} };
/// ```
///
/// A program cannot change these defaults. `stdx.config.File` stops the build.
pub const Settings = struct {
    /// The least important level to write.
    level: std.log.Level = .info,
    /// The file that gets the records, or `null` for stdout.
    path: ?[]const u8 = null,

    /// The lines of this section in a new config file.
    pub const template =
        \\// The least important level to log: .err, .warn, .info or .debug.
        \\// .level = .info,
        \\// The file that gets the records. null sends them to stdout.
        \\// .path = null,
        \\
    ;

    /// The errors of `apply`: those of `exportTo`, and one of its own.
    pub const ApplyError = ExportError || error{
        /// The settings have a `path`, and the build has `-Dlog_export=none`.
        ExportDisabled,
    };

    /// Sets the level. Sends the records to the file of `path`, or to stdout.
    ///
    /// ```zig
    /// const settings: stdx.log.Settings = .{ .level = .warn };
    /// try settings.apply(io, .cwd());
    /// defer stdx.log.closeExport();
    /// ```
    ///
    /// With a `path`, call `closeExport` before the program ends. An error
    /// changes nothing.
    ///
    /// Errors:
    /// - `error.ExportDisabled`: there is a `path`, and the build has no file format.
    /// - `error.AlreadyExporting`: there is a `path`, and there is an export already.
    /// - The other errors of `exportTo`.
    pub fn apply(
        /// The settings to use.
        settings: Settings,
        /// Writes the file, until `closeExport`.
        io: Io,
        /// The directory that `path` starts from.
        dir: Io.Dir,
    ) ApplyError!void {
        if (settings.path) |path| {
            if (export_format == .none) return error.ExportDisabled;
            try exportTo(io, dir, path);
        }
        setLevel(settings.level);
        setStream(if (settings.path == null) .stdout else .file);
    }
};

/// The stream that `logFn` writes to.
var stream_now: std.atomic.Value(Stream) = .init(.stderr);

/// The least important level that `logFn` writes, as a number.
var level_now: std.atomic.Value(u8) = .init(@backingInt(std.log.default_level));

/// The open export. The lock on stderr guards it, as it guards the lines.
var exported: ?struct {
    /// Writes the file.
    io: Io,
    /// The file.
    file: ExportFile(export_format),
} = null;

/// True from the start of `exportTo` until `closeExport`. It lets `exportTo`
/// refuse a second export before it waits for a file lock.
var export_claimed: std.atomic.Value(bool) = .init(false);

/// The number of records that the export could not write to its file. A program can
/// read it from any thread.
pub var dropped: std.atomic.Value(u32) = .init(0);

/// Hides the records that matter less than `level`. It works from any thread.
///
/// ```zig
/// // The user asked for a quiet run.
/// const before = stdx.log.getLevel();
/// defer stdx.log.setLevel(before);
/// stdx.log.setLevel(.err);
/// std.debug.assert(stdx.log.getLevel() == .err);
/// ```
///
/// `std.options.log_level` still removes records when the program is compiled.
pub fn setLevel(
    /// The least important level to write.
    level: std.log.Level,
) void {
    level_now.store(@backingInt(level), .monotonic);
}

/// Gives the level that `setLevel` set last.
///
/// ```zig
/// // Show more for one operation, then go back.
/// const before = stdx.log.getLevel();
/// defer stdx.log.setLevel(before);
/// ```
///
/// Returns the least important level that `logFn` writes. It starts at
/// `std.log.default_level`.
pub fn getLevel() std.log.Level {
    return @fromBackingInt(@intCast(level_now.load(.monotonic)));
}

/// Selects the stream of each later record. It works from any thread.
///
/// ```zig
/// const before = stdx.log.getStream();
/// defer stdx.log.setStream(before);
/// stdx.log.setStream(.stdout);
/// ```
pub fn setStream(
    /// The stream to write to.
    stream: Stream,
) void {
    stream_now.store(stream, .monotonic);
}

/// Gives the stream that `setStream` set last.
///
/// ```zig
/// const before = stdx.log.getStream();
/// defer stdx.log.setStream(before);
/// ```
///
/// Returns the stream of `logFn`. It starts at `.stderr`.
pub fn getStream() Stream {
    return stream_now.load(.monotonic);
}

/// Returns `true` when `logFn` writes a record of this level.
fn enabled(
    /// The level of a record.
    level: std.log.Level,
) bool {
    return @backingInt(level) <= level_now.load(.monotonic);
}

/// Writes one record to the stream of `setStream`, and to the export if there is one. Set it as
/// `std_options.logFn`, then log with `std.log` as usual.
///
/// ```zig
/// // A program calls it through `std.log`. A direct call does the same.
/// stdx.log.logFn(.warn, .net, "slow peer={s}", .{"a"});
/// ```
///
/// `args` is a tuple with one value for each placeholder of `format`. A message
/// longer than `message_len_max` is cut and ends in `...`.
///
/// It takes the lock on stderr while it writes, and blocks until the write ends.
/// It escapes control bytes other than a tab, so a message is always one line. It
/// reports no error. A failed write to the export adds 1 to `dropped`.
pub fn logFn(
    /// The level of the record.
    comptime level: std.log.Level,
    /// The scope of the record.
    comptime scope: @EnumLiteral(),
    /// The format string, as for `std.Io.Writer.print`.
    comptime format: []const u8,
    /// The values of the format string.
    args: anytype,
) void {
    if (!enabled(level)) return;

    // Formatted before the lock is taken, so that a `format` method may log.
    var buffer: [message_len_max]u8 = undefined;
    const message = formatMessage(&buffer, format, args);

    write(level, if (scope == .default) null else @tagName(scope), message);
}

/// Returns the message in `buffer`. A message that does not fit is cut.
fn formatMessage(
    /// Receives the message.
    buffer: []u8,
    /// The format string.
    comptime format: []const u8,
    /// The values of the format string.
    args: anytype,
) []const u8 {
    var out: Io.Writer = .fixed(buffer);
    out.print(format, args) catch return cut(buffer, out.end);

    return out.buffered();
}

/// Ends the text in `...`, without a split of a UTF-8 character.
fn cut(
    /// Holds the start of the message.
    buffer: []u8,
    /// The number of bytes that the format wrote.
    written_len: usize,
) []const u8 {
    const mark = "...";
    var end = @min(written_len, buffer.len -| mark.len);
    while (end > 0 and end < written_len and buffer[end] & 0xc0 == 0x80) end -= 1;

    const len = @min(end + mark.len, buffer.len);
    @memcpy(buffer[end..len], mark[0 .. len - end]);

    return buffer[0..len];
}

/// Writes a record with the lock on stderr. The message is ready before the lock,
/// so a `format` method can log.
fn write(
    /// The level of the record.
    level: std.log.Level,
    /// The name of the scope, or `null`.
    scope: ?[]const u8,
    /// The message.
    message: []const u8,
) void {
    // Before the lock, because `detectMode` takes it too.
    const forced = forcedMode();

    var buffer: [256]u8 = undefined;
    const stderr = std.debug.lockStderr(&buffer);
    defer std.debug.unlockStderr();

    const now_s = Io.Clock.real.now(std.Options.debug_io).toSeconds();
    const entry: Entry = .{
        .unix_s = std.math.cast(u64, now_s) orelse 0,
        .level = level,
        .scope = scope,
        .message = message,
    };

    // The lock on stderr also keeps the lines of stdout and of the file whole.
    switch (getStream()) {
        .stderr => {
            var terminal = stderr.terminal();
            if (forced) |mode| terminal.mode = mode;
            // A failure to write to stderr has nowhere to be reported.
            writeLine(terminal, .clock, entry) catch {};
            _ = writeExport(entry);
        },
        .stdout => {
            writeStdout(entry);
            _ = writeExport(entry);
        },
        .file => if (!writeExport(entry)) writeStdout(entry),
    }
}

/// Returns the terminal mode of stderr when the program selected a colour mode,
/// or `null` to keep the one of `std`.
fn forcedMode() ?Io.Terminal.Mode {
    if (terminal_module.getColourMode() == .auto) return null;

    const io = std.Options.debug_io;
    const previous = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(previous);

    // Cancel protection leaves no error.
    return terminal_module.detectMode(io, .stderr()) catch unreachable;
}

/// Writes a record to stdout. The caller holds the lock on stderr. A cancel
/// request cannot stop the write.
fn writeStdout(
    /// The record.
    entry: Entry,
) void {
    const io = std.Options.debug_io;
    const previous = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(previous);

    const file: Io.File = .stdout();
    // Cancel protection leaves no error.
    const mode = terminal_module.detectMode(io, file) catch unreachable;

    var buffer: [256]u8 = undefined;
    // Streaming, so that a redirected file keeps what it has.
    var out = file.writerStreaming(io, &buffer);
    // A failure to write to stdout has nowhere to be reported.
    writeLine(.{ .writer = &out.interface, .mode = mode }, .clock, entry) catch {};
    out.interface.flush() catch {};
}

/// Writes a record to the export, if there is one. The caller holds the lock on
/// stderr. A cancel request cannot stop the write.
///
/// Returns `true` when the file got the record.
fn writeExport(
    /// The record.
    entry: Entry,
) bool {
    const active = if (exported) |*it| it else return false;
    const previous = active.io.swapCancelProtection(.blocked);
    defer _ = active.io.swapCancelProtection(previous);

    active.file.write(active.io, entry) catch {
        _ = dropped.fetchAdd(1, .monotonic);

        return false;
    };

    return true;
}

/// Adds each later record to a file also, in the format of `export_format`. With
/// `.none`, it opens no file.
///
/// ```zig
/// // Keep a copy of the log until the program ends.
/// try stdx.log.exportTo(io, .cwd(), "app.log");
/// defer stdx.log.closeExport();
/// ```
///
/// The file keeps the records of earlier runs. The call takes an exclusive lock on
/// the file, so it blocks while another process exports to it.
///
/// Errors:
/// - `error.AlreadyExporting`: there is an export, or another thread starts one.
///   The call does not open the file.
/// - `error.NotAListFile`: a `.zon` export found a file in another layout.
/// - The errors of opening a file.
pub fn exportTo(
    /// Writes the file, until `closeExport`.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file. Its directory must exist.
    path: []const u8,
) ExportError!void {
    if (export_format == .none) return;

    // Claimed before the file is opened: a second lock on the same file would
    // wait for the one that this process holds.
    if (export_claimed.swap(true, .acquire)) return error.AlreadyExporting;
    errdefer export_claimed.store(false, .release);

    // Opened before the lock is taken: `open` waits for other processes.
    var file: ExportFile(export_format) = try .open(io, dir, path);
    errdefer file.close(io);

    _ = std.debug.lockStderr(&.{});
    defer std.debug.unlockStderr();

    exported = .{ .io = io, .file = file };
}

/// Closes the export and releases its lock. Without an export, it does nothing.
///
/// ```zig
/// try stdx.log.exportTo(io, .cwd(), "closed.log");
/// // Close it before the program ends.
/// defer stdx.log.closeExport();
/// ```
pub fn closeExport() void {
    _ = std.debug.lockStderr(&.{});
    defer std.debug.unlockStderr();

    const active = if (exported) |*it| it else return;
    active.file.close(active.io);
    exported = null;
    export_claimed.store(false, .release);
}

/// Writes one line, as `std.log` does, after the time. It escapes control bytes in
/// the message.
fn writeLine(
    /// Receives the line, with colour if it permits that.
    terminal: Io.Terminal,
    /// The time to write.
    time: enum {
        /// The time of day only.
        clock,
        /// The date and the time of day.
        date_and_clock,
    },
    /// The record.
    entry: Entry,
) Io.Terminal.SetColorError!void {
    try terminal.setColor(.dim);
    try writeTime(terminal.writer, time == .date_and_clock, entry.unix_s);
    try terminal.setColor(.reset);

    try terminal.setColor(switch (entry.level) {
        .err => .red,
        .warn => .yellow,
        .info => .green,
        .debug => .magenta,
    });
    try terminal.setColor(.bold);
    try terminal.writer.writeAll(switch (entry.level) {
        inline else => |level| level.asText(),
    });
    try terminal.setColor(.reset);

    try terminal.setColor(.dim);
    if (entry.scope) |scope| try terminal.writer.print("({s})", .{scope});
    try terminal.writer.writeAll(": ");
    try terminal.setColor(.reset);

    for (entry.message) |byte| try writeEscaped(terminal.writer, byte);
    try terminal.writer.writeByte('\n');
}

/// Writes a byte. A control byte other than a tab becomes text such as `\x0a`.
fn writeEscaped(
    /// Receives the text.
    out: *Io.Writer,
    /// One byte of a message.
    byte: u8,
) Io.Writer.Error!void {
    if (byte != '\t' and std.ascii.isControl(byte)) return out.print("\\x{x:0>2}", .{byte});

    try out.writeByte(byte);
}

/// Writes the time and a space. A time after year 9999 shows as the last second of
/// that year.
fn writeTime(
    /// Receives the text.
    out: *Io.Writer,
    /// True to write the date before the time of day.
    with_date: bool,
    /// Seconds since 1970, UTC.
    unix_s: u64,
) Io.Writer.Error!void {
    const unix_s_max = @divFloor(rfc3339.timestamp_max.nanoseconds, std.time.ns_per_s);
    // A clock past year 9999 shows the last second of that year.
    const seconds: i96 = @min(unix_s, unix_s_max);

    if (with_date) {
        const timestamp: Io.Timestamp = .fromNanoseconds(seconds * std.time.ns_per_s);
        rfc3339.writeRfc3339(out, timestamp, .seconds) catch |err| switch (err) {
            error.WriteFailed => return error.WriteFailed,
            // `seconds` is in range.
            error.TimestampOutOfRange => unreachable,
        };

        return out.writeByte(' ');
    }

    const day_ns: u64 = @intCast(@mod(seconds, std.time.s_per_day) * std.time.ns_per_s);
    // A remainder of a day is less than a day.
    const time = Time.fromDayNanosecond(day_ns) catch unreachable;

    try out.print("{f}Z ", .{time});
}

/// The file of an export. One process writes it at a time: `open` waits for an
/// exclusive lock. A `.none` export never opens one.
fn ExportFile(
    /// The format of the file.
    comptime format: Format,
) type {
    return struct {
        /// The type of this file object.
        const Self = @This();

        /// The open file.
        file: if (format == .zon) ListFile else Io.File,
        /// Where the next line of a text file starts, in bytes.
        end: u64 = 0,

        /// Opens the file for appends, and makes it if there is none.
        pub fn open(
            /// Opens the file.
            io: Io,
            /// The directory that `path` starts from.
            dir: Io.Dir,
            /// The path of the file.
            path: []const u8,
        ) ListFile.OpenError!Self {
            if (format == .zon) return .{ .file = try .open(io, dir, path) };

            const file = try dir.createFile(io, path, .{
                .read = true,
                .truncate = false,
                .lock = .exclusive,
            });
            errdefer file.close(io);

            return .{ .file = file, .end = try file.length(io) };
        }

        /// Adds one record and flushes it.
        pub fn write(
            /// The open file.
            self: *Self,
            /// Writes the file.
            io: Io,
            /// The record.
            entry: Entry,
        ) ListFile.AppendError!void {
            if (format == .zon) return self.file.append(io, entry);

            var buffer: [256]u8 = undefined;
            var file_writer = self.file.writer(io, &buffer);
            try file_writer.seekTo(self.end);
            const out = &file_writer.interface;
            // Without colour, only the writer can fail.
            writeLine(.{ .writer = out, .mode = .no_color }, .date_and_clock, entry) catch
                return error.WriteFailed;
            try out.flush();
            self.end = file_writer.logicalPos();
        }

        /// Closes the file and releases its lock.
        pub fn close(
            /// The file. Do not use it after this call.
            self: *Self,
            /// Closes the file.
            io: Io,
        ) void {
            self.file.close(io);
        }
    };
}

/// Private parts that `log_test.zig` tests. Do not use them in a program.
///
/// ```zig
/// // In the test of this module only: a record of level `.err` is always written.
/// std.debug.assert(stdx.log.internals.passes(.err));
/// ```
pub const internals = struct {
    /// One record.
    pub const LogEntry = Entry;
    /// The file of an export.
    pub const File = ExportFile;
    /// Writes one line.
    pub const line = writeLine;
    /// Formats a message.
    pub const message = formatMessage;
    /// Tells if a level is written.
    pub const passes = enabled;
};
