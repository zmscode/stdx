//! Keys, mouse actions and pasted text from a terminal in raw mode.
//! The overview is in `docs/input.md`.
//!
//! ```zig
//! const raw = try stdx.Io.Terminal.RawMode.enable(io, .stdin(), .{});
//! defer raw.disable(io);
//!
//! var buffer: [256]u8 = undefined;
//! var input: stdx.Io.Terminal.Input = .init(.stdin(), &buffer);
//! while (try input.next(io)) |event| switch (event) {
//!     .key => |key| if (key.is(.ctrl('c'))) break,
//!     .mouse, .text, .resize, .focus, .colour_scheme, .unknown, .wake => {},
//! };
//! ```

const std = @import("std");
const Io = std.Io;
const input_parser = @import("input_parser.zig");
const Capabilities = @import("../escape/Capabilities.zig");
const builtin = @import("builtin");
const ResizeWatcher = @import("../../../os/ResizeWatcher.zig");
const windows_console = @import("../../../os/windows_console.zig");

// docs:context var handle: *const fn (stdx.Io.Terminal.Event) void = undefined;
// docs:context var capabilities: stdx.Io.Terminal.Capabilities = undefined;

/// This file is the type itself.
const Input = @This();

/// The shortest buffer for `init`, in bytes.
pub const buffer_len_min = input_parser.sequence_len_max;

/// The errors of `next`.
pub const NextError = Io.Cancelable || Io.Operation.FileReadStreaming.UnendingError;

/// Where the bytes come from.
file: Io.File,
/// Holds the bytes that are not read yet.
buffer: []u8,
/// The index of the first such byte.
start: usize = 0,
/// The index after the last such byte.
end: usize = 0,
/// Holds the state of a paste.
parser: input_parser.Parser = .{},
/// `true` after the file ended.
at_end: bool = false,
/// How long to wait for the rest of an escape code. After this time, a lone
/// Escape byte is the Escape key. A slow connection can need more.
escape_timeout: Io.Duration = .fromMilliseconds(50),
/// Set it to get `.resize` events. `next` looks at it each 100 ms. It must
/// live as long as the reader.
resize: ?*ResizeWatcher = null,
/// Set it to get a `.wake` event after another task stores `true` in it. `next`
/// looks at it each 20 ms. It must live as long as the reader.
wake_flag: ?*std.atomic.Value(bool) = null,
/// How long an answer with the clipboard can stop. After this time it is
/// dropped, so that it cannot take the keys that the user types later.
clipboard_timeout: Io.Duration = .fromSeconds(1),
/// When the answer that now waits is dropped.
clipboard_deadline: ?Io.Timestamp = null,
/// Joins the two UTF-16 units of one character on Windows.
decoder: windows_console.Utf16Decoder = .{},

/// How often `next` looks for a new window size while no key comes.
const resize_interval: Io.Duration = .fromMilliseconds(100);

/// How often `next` looks at `wake_flag` while no key comes.
const wake_interval: Io.Duration = .fromMilliseconds(20);

/// Makes a reader of events. It does not change the terminal.
///
/// ```zig
/// var buffer: [256]u8 = undefined;
/// var input: stdx.Io.Terminal.Input = .init(.stdin(), &buffer);
/// ```
///
/// Returns the reader. It allocates no memory. A buffer that is shorter than
/// `buffer_len_min` fails an assertion.
pub fn init(
    /// The input, usually `.stdin()`, in raw mode.
    file: Io.File,
    /// Holds input. At least `buffer_len_min` bytes, and it must live as long as
    /// the reader.
    buffer: []u8,
) Input {
    std.debug.assert(buffer.len >= buffer_len_min);

    return .{ .file = file, .buffer = buffer };
}

/// Waits for the next event.
///
/// ```zig
/// while (try input.next(io)) |event| handle(event);
/// ```
///
/// Returns `null` when the file ends. A slice in the event points into the
/// buffer, and stays valid until the next call of the reader.
///
/// Errors:
/// - `error.Canceled`: the task was cancelled.
/// - The read errors of `std.Io.File`, such as `error.InputOutput`.
pub fn next(
    /// The reader.
    input: *Input,
    /// Does the reads.
    io: Io,
) NextError!?input_parser.Event {
    return input.nextUntil(io, null) catch |err| switch (err) {
        // With no deadline, there is no timeout.
        error.Timeout => unreachable,
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| other,
    };
}

/// Waits for the next event, but not much longer than `limit`. Use it to move a
/// spinner while the user presses no key.
///
/// ```zig
/// const event = input.nextTimeout(io, .fromMilliseconds(100)) catch |err| switch (err) {
///     error.Timeout => null, // Draw the next frame of the spinner.
///     else => |other| return other,
/// };
/// ```
///
/// Returns `null` when the file ends, as `next` does. An escape code that has
/// started gets its own time, `escape_timeout`. With an `Io` that cannot wait with
/// a time limit, this waits as `next` does.
///
/// Errors:
/// - `error.Timeout`: no event came in time.
/// - Those of `next`.
pub fn nextTimeout(
    /// The reader.
    input: *Input,
    /// Does the reads.
    io: Io,
    /// How long to wait. 0 reads only what is there.
    limit: Io.Duration,
) (NextError || error{
    /// No event came before the deadline.
    Timeout,
})!?input_parser.Event {
    return input.nextUntil(io, Io.Timestamp.now(io, .awake).addDuration(limit));
}

/// The most bytes of the answers to `Capabilities.query`.
const replies_len_max = 1024;

/// Reads the answers to `Capabilities.query`, which the caller wrote. It ends at
/// the last answer, after `limit`, at the end of the file, or after 1024 bytes.
/// Keys that came with them stay for `next`.
///
/// ```zig
/// try input.readCapabilities(io, &capabilities, .fromMilliseconds(200));
/// ```
///
/// The typed keys that do not fit in the buffer of the reader are lost. When the
/// terminal stops in the middle of an answer, the wait can be longer than
/// `limit` by `escape_timeout`. With an `Io` that cannot wait with a time limit,
/// the call can block until a byte comes.
///
/// Errors:
/// - `error.Canceled`: the task was cancelled.
/// - The read errors of `std.Io.File`, such as `error.InputOutput`.
pub fn readCapabilities(
    /// The reader. It must have no bytes that wait, because the call replaces
    /// them.
    input: *Input,
    /// Does the reads.
    io: Io,
    /// Gets the answers.
    capabilities: *Capabilities,
    /// The longest wait.
    limit: Io.Duration,
) NextError!void {
    var buffer: [replies_len_max]u8 = undefined;
    var replies: Input = .init(input.file, &buffer);
    const deadline = Io.Timestamp.now(io, .awake).addDuration(limit);
    while (replies.end < buffer.len and !replies.at_end) {
        const left = remaining(io, deadline);
        if (left.nanoseconds == 0) break;
        // A part of a code must not wait past the limit.
        if (left.nanoseconds < input.escape_timeout.nanoseconds) replies.escape_timeout = left;
        _ = try replies.fill(io, left);
        if (capabilities.read(buffer[0..replies.end])) break;
    }
    const len = @min(Capabilities.keepTyped(buffer[0..replies.end]), input.buffer.len);
    @memcpy(input.buffer[0..len], buffer[0..len]);
    input.start = 0;
    input.end = len;
}

/// Waits for the next event, until `deadline` if there is one. It returns `null`
/// when the file ends, and `error.Timeout` when the deadline passes.
fn nextUntil(
    /// The reader.
    input: *Input,
    /// Does the reads.
    io: Io,
    /// When to stop, on the `.awake` clock. `null` waits for an event.
    deadline: ?Io.Timestamp,
) (NextError || error{
    /// No event came before the deadline.
    Timeout,
})!?input_parser.Event {
    // Until the input ends and no byte of it waits. Each turn uses or adds bytes.
    while (!input.at_end or input.start < input.end) {
        if (input.resize) |watcher| {
            if (try watcher.changed(io)) return .resize;
        }
        const rest = input.buffer[input.start..input.end];
        if (input.parser.parse(rest)) |parsed| {
            input.start += parsed.len;
            if (parsed.event) |event| return event;
            continue;
        }
        if (rest.len == 0 and try input.woken(io)) {
            // A key that waits comes first, so that busy tasks cannot hide it.
            if (input.end > input.start) continue;
            return .wake;
        }
        if (input.at_end) return input.giveUp(rest);
        const left: ?Io.Duration = if (deadline) |end| remaining(io, end) else null;
        if (input.parser.in_clipboard and input.clipboard_deadline == null) {
            input.clipboard_deadline = Io.Timestamp.now(io, .awake).addDuration(input.clipboard_timeout);
        }
        const filled = try input.fill(io, left);
        if (filled == .read or !input.parser.in_clipboard) input.clipboard_deadline = null;
        if (input.clipboard_deadline) |end| {
            if (remaining(io, end).nanoseconds == 0) input.dropClipboard();
        }
        if (filled == .code_timeout) return input.giveUp(input.buffer[0..input.end]);
        if (filled == .idle) {
            if (deadline) |end| {
                if (remaining(io, end).nanoseconds == 0) return error.Timeout;
            }
        }
    }

    // News that came with the end of the input comes before the end.
    if (input.resize) |watcher| {
        if (try watcher.changed(io)) return .resize;
    }
    if (try input.woken(io)) return .wake;

    return null;
}

/// Tells if there is news for the program: `true` with the flag set and no bytes
/// that wait, or when it read such bytes.
fn woken(
    /// The reader.
    input: *Input,
    /// Does the reads.
    io: Io,
) NextError!bool {
    const flag = input.wake_flag orelse return false;
    if (!flag.load(.acquire)) return false;
    if (!input.at_end) _ = try input.fill(io, .zero);
    if (input.end > input.start) return true;

    return flag.swap(false, .acq_rel);
}

/// Gives the time from now to `end`, or 0 when it passed.
fn remaining(
    /// Gives the time now.
    io: Io,
    /// A time on the `.awake` clock.
    end: Io.Timestamp,
) Io.Duration {
    const left = Io.Timestamp.now(io, .awake).durationTo(end);

    return .{ .nanoseconds = @max(left.nanoseconds, 0) };
}

/// Drops an answer with the clipboard that stopped.
fn dropClipboard(
    /// The reader, in an answer.
    input: *Input,
) void {
    input.parser.in_clipboard = false;
    input.clipboard_deadline = null;
    // The bytes of data that wait are not keys. An escape code can be.
    if (input.end > input.start and input.buffer[input.start] != 0x1b) input.start = input.end;
}

/// What `fill` did.
const Filled = enum {
    /// It added bytes, or found the end of the file.
    read,
    /// The rest of an escape code did not come in time.
    code_timeout,
    /// No key came. It is time to look for a new window size, or the time is up.
    idle,
};

/// Reads `rest` as it is, because no more of it comes. It returns `null` for
/// bytes that give no event.
fn giveUp(
    /// The reader.
    input: *Input,
    /// The bytes that wait. Not empty.
    rest: []const u8,
) ?input_parser.Event {
    const parsed = input.parser.finish(rest);
    input.start += parsed.len;

    return parsed.event;
}

/// Moves the bytes to the start of the buffer, and reads more after them.
fn fill(
    /// The reader. Its buffer must have room after the bytes that wait.
    input: *Input,
    /// Does the read.
    io: Io,
    /// The longest wait. A part of an escape code uses `escape_timeout` in its
    /// place.
    limit: ?Io.Duration,
) NextError!Filled {
    const len = input.end - input.start;
    @memmove(input.buffer[0..len], input.buffer[input.start..input.end]);
    input.start = 0;
    input.end = len;
    // `parse` waits for less than `buffer_len_min` bytes, so there is room.
    std.debug.assert(len < input.buffer.len);

    // A paste can stop in the middle, so only an escape code has a time limit.
    const is_waiting_for_code = len > 0 and !input.parser.in_paste and !input.parser.in_clipboard;
    var timeout: ?Io.Duration = null;
    if (input.resize != null) timeout = resize_interval;
    if (input.wake_flag != null) timeout = wake_interval;
    if (limit) |left| {
        if (timeout == null or left.nanoseconds < timeout.?.nanoseconds) timeout = left;
    }
    if (is_waiting_for_code) timeout = input.escape_timeout;
    if (input.clipboard_deadline != null) {
        const most = input.clipboard_timeout;
        if (timeout == null or most.nanoseconds < timeout.?.nanoseconds) timeout = most;
    }
    const late: Filled = if (is_waiting_for_code) .code_timeout else .idle;

    if (builtin.os.tag == .windows) {
        const room = input.buffer[len..];
        switch (try windows_console.read(io, input.file.handle, room, timeout, &input.decoder)) {
            .count => |count| {
                input.end += count;
                return .read;
            },
            .timeout => return late,
            // A pipe or a file: read it as any other file.
            .not_console => {},
        }
    }

    return input.readFile(io, timeout, late);
}

/// Reads after the bytes in the buffer. `late` is the result when no byte comes
/// before `timeout`.
fn readFile(
    /// The reader.
    input: *Input,
    /// Does the read.
    io: Io,
    /// The longest wait. `null` waits for a byte.
    timeout: ?Io.Duration,
    /// The result when no byte comes in time.
    late: Filled,
) NextError!Filled {
    var parts: [1][]u8 = .{input.buffer[input.end..]};
    const operation: Io.Operation = .{ .file_read_streaming = .{ .file = input.file, .data = &parts } };
    const result = if (timeout) |limit|
        io.operateTimeout(operation, .{ .duration = .{ .raw = limit, .clock = .awake } }) catch |err| switch (err) {
            error.Timeout => return late,
            // Without a way to wait, the bytes that came together are the code.
            error.ConcurrencyUnavailable => if (late == .code_timeout) return late else try io.operate(operation),
            error.Canceled => return error.Canceled,
        }
    else
        try io.operate(operation);

    const count = result.file_read_streaming catch |err| switch (err) {
        error.EndOfStream => {
            input.at_end = true;
            return .read;
        },
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| return other,
    };
    input.end += count;

    return .read;
}
