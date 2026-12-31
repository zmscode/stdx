//! A `std.log` backend with what the default one lacks: timestamps, a level that
//! can change at run time, escaping, and a copy of the log in a file.
//!
//! ```
//! pub const std_options: std.Options = .{
//!     .log_level = .debug, // or `std` drops records before `logFn` sees them
//!     .logFn = stdx.log.logFn,
//! };
//! ```

const std = @import("std");
const Io = std.Io;
const ListFile = @import("../zon/zon.zig").ListFile;
const Time = @import("../time/Time.zig");
const rfc3339 = @import("../time/rfc3339.zig");

pub const Throttle = @import("Throttle.zig");

/// A longer message is cut and ends in `...`.
pub const message_len_max = 4096;

/// Picked for a build with `-Dlog_export`.
pub const Format = enum { none, txt, zon };

pub const export_format: Format =
    @field(Format, @tagName(@import("build_options").log_export));

/// What `exportTo` can return.
pub const ExportError = error{AlreadyExporting} || ListFile.OpenError;

/// One log call. A `.zon` export holds a list of these.
const Entry = struct {
    /// Seconds since 1970, UTC.
    unix_s: u64,
    level: std.log.Level,
    /// Null for the default scope.
    scope: ?[]const u8,
    message: []const u8,
};

var level_now: std.atomic.Value(u8) = .init(@backingInt(std.log.default_level));

/// Guarded by the lock on stderr, as are the lines themselves.
var exported: ?struct { io: Io, file: ExportFile(export_format) } = null;

/// Records that could not be written to the file.
pub var dropped: std.atomic.Value(u32) = .init(0);

/// Hides records that matter less than `level`, from any thread.
pub fn setLevel(level: std.log.Level) void {
    level_now.store(@backingInt(level), .monotonic);
}

/// The level that `setLevel` set last.
///
/// ```zig
/// const before = stdx.log.getLevel();
/// defer stdx.log.setLevel(before);
/// ```
///
/// Returns the least important level that `logFn` writes.
pub fn getLevel() std.log.Level {
    return @fromBackingInt(@intCast(level_now.load(.monotonic)));
}

fn enabled(level: std.log.Level) bool {
    return @backingInt(level) <= level_now.load(.monotonic);
}

/// For `std_options.logFn`.
pub fn logFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    if (!enabled(level)) return;

    // Formatted before the lock is taken, so that a `format` method may log.
    var buffer: [message_len_max]u8 = undefined;
    const message = formatMessage(&buffer, format, args);

    write(level, if (scope == .default) null else @tagName(scope), message);
}

fn formatMessage(buffer: []u8, comptime format: []const u8, args: anytype) []const u8 {
    var out: Io.Writer = .fixed(buffer);
    out.print(format, args) catch return cut(buffer, out.end);

    return out.buffered();
}

/// Ends what was written in `...`, without splitting a UTF-8 character.
fn cut(buffer: []u8, written_len: usize) []const u8 {
    const mark = "...";
    var end = @min(written_len, buffer.len -| mark.len);
    while (end > 0 and end < written_len and buffer[end] & 0xc0 == 0x80) end -= 1;

    const len = @min(end + mark.len, buffer.len);
    @memcpy(buffer[end..len], mark[0 .. len - end]);

    return buffer[0..len];
}

fn write(level: std.log.Level, scope: ?[]const u8, message: []const u8) void {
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

    // A failure to write to stderr has nowhere to be reported.
    writeLine(stderr.terminal(), .clock, entry) catch {};
    writeExport(entry);
}

fn writeExport(entry: Entry) void {
    const active = if (exported) |*it| it else return;
    const previous = active.io.swapCancelProtection(.blocked);
    defer _ = active.io.swapCancelProtection(previous);

    active.file.write(active.io, entry) catch {
        _ = dropped.fetchAdd(1, .monotonic);
    };
}

/// Appends each record to a file as well, in the format of `-Dlog_export`. With
/// `none`, it opens no file. Call `closeExport` when done.
pub fn exportTo(io: Io, dir: Io.Dir, path: []const u8) ExportError!void {
    if (export_format == .none) return;

    // Opened before the lock is taken: `open` waits for other processes.
    var file: ExportFile(export_format) = try .open(io, dir, path);
    errdefer file.close(io);

    _ = std.debug.lockStderr(&.{});
    defer std.debug.unlockStderr();

    if (exported != null) return error.AlreadyExporting;
    exported = .{ .io = io, .file = file };
}

pub fn closeExport() void {
    _ = std.debug.lockStderr(&.{});
    defer std.debug.unlockStderr();

    if (exported) |*active| active.file.close(active.io);
    exported = null;
}

/// As `std.log` lays a line out, after the time. Control bytes in the message
/// are escaped, so that it stays on one line.
fn writeLine(
    terminal: Io.Terminal,
    time: enum { clock, date_and_clock },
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

fn writeEscaped(out: *Io.Writer, byte: u8) Io.Writer.Error!void {
    if (byte != '\t' and std.ascii.isControl(byte)) return out.print("\\x{x:0>2}", .{byte});

    try out.writeByte(byte);
}

fn writeTime(out: *Io.Writer, with_date: bool, unix_s: u64) Io.Writer.Error!void {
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
/// exclusive lock. `.none` never opens one.
fn ExportFile(comptime format: Format) type {
    return struct {
        const Self = @This();

        file: if (format == .zon) ListFile else Io.File,
        /// Where the next line of a text file starts.
        end: u64 = 0,

        pub fn open(io: Io, dir: Io.Dir, path: []const u8) ListFile.OpenError!Self {
            if (format == .zon) return .{ .file = try .open(io, dir, path) };

            const file = try dir.createFile(io, path, .{
                .read = true,
                .truncate = false,
                .lock = .exclusive,
            });
            errdefer file.close(io);

            return .{ .file = file, .end = try file.length(io) };
        }

        pub fn write(self: *Self, io: Io, entry: Entry) ListFile.AppendError!void {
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

        pub fn close(self: *Self, io: Io) void {
            self.file.close(io);
        }
    };
}

/// For `log_test.zig`.
pub const internals = struct {
    pub const LogEntry = Entry;
    pub const File = ExportFile;
    pub const line = writeLine;
    pub const message = formatMessage;
    pub const passes = enabled;
};
