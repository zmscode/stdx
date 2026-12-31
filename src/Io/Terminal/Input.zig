//! Keys, mouse actions and pasted text from a terminal in raw mode.
//!
//! ```zig
//! const raw = try stdx.Io.Terminal.RawMode.enable(io, .stdin(), .{});
//! defer raw.disable(io);
//!
//! var buffer: [256]u8 = undefined;
//! var input: stdx.Io.Terminal.Input = .init(.stdin(), &buffer);
//! while (try input.next(io)) |event| switch (event) {
//!     .key => |key| if (key.is(.ctrl('c'))) break,
//!     .mouse, .text, .unknown => {},
//! };
//! ```

const std = @import("std");
const Io = std.Io;
const input_parser = @import("input_parser.zig");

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

/// Makes a reader of events. It does not change the terminal.
///
/// ```zig
/// var buffer: [256]u8 = undefined;
/// var input: stdx.Io.Terminal.Input = .init(.stdin(), &buffer);
/// ```
///
/// Returns the reader. It allocates no memory.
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
/// buffer, and stays valid until the next call.
///
/// Errors:
/// - `error.Canceled`: the task was canceled.
/// - The read errors of `std.Io.File`, such as `error.InputOutput`.
pub fn next(
    /// The reader.
    input: *Input,
    /// Does the reads.
    io: Io,
) NextError!?input_parser.Event {
    // lint:allow unbounded_loops: it waits for the user. Each turn uses or adds bytes.
    while (true) {
        const rest = input.buffer[input.start..input.end];
        if (input.parser.parse(rest)) |parsed| {
            input.start += parsed.len;
            if (parsed.event) |event| return event;
            continue;
        }
        if (input.at_end) {
            if (rest.len == 0) return null;
            return input.giveUp(rest);
        }
        if (try input.fill(io) == .timeout) return input.giveUp(input.buffer[0..input.end]);
    }
}

/// Reads `rest` as it is, because no more of it comes.
fn giveUp(input: *Input, rest: []const u8) ?input_parser.Event {
    const parsed = input.parser.finish(rest);
    input.start += parsed.len;

    return parsed.event;
}

/// Moves the bytes to the start of the buffer, and reads more after them.
fn fill(input: *Input, io: Io) NextError!enum { read, timeout } {
    const len = input.end - input.start;
    @memmove(input.buffer[0..len], input.buffer[input.start..input.end]);
    input.start = 0;
    input.end = len;
    // `parse` waits for less than `buffer_len_min` bytes, so there is room.
    std.debug.assert(len < input.buffer.len);

    var parts: [1][]u8 = .{input.buffer[len..]};
    const operation: Io.Operation = .{ .file_read_streaming = .{ .file = input.file, .data = &parts } };
    // A paste can stop in the middle, so only an escape code has a time limit.
    const is_waiting_for_code = len > 0 and !input.parser.in_paste;
    const result = if (is_waiting_for_code)
        io.operateTimeout(operation, .{ .duration = .{
            .raw = input.escape_timeout,
            .clock = .awake,
        } }) catch |err| switch (err) {
            // Without a way to wait, the bytes that came together are the code.
            error.Timeout, error.ConcurrencyUnavailable => return .timeout,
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
