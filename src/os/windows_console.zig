//! The calls of the Windows console that `std` does not have. Only `stdx` uses
//! this file.

const std = @import("std");
const Io = std.Io;
const windows = std.os.windows;
const HANDLE = windows.HANDLE;

// docs:context const builtin = @import("builtin");
// docs:context const windows_console = @import("windows_console.zig");
// docs:context var input: std.os.windows.HANDLE = undefined;
// docs:context var output: std.os.windows.HANDLE = undefined;
// docs:context var console: std.os.windows.HANDLE = undefined;
// docs:context var saved_mode: u32 = undefined;
// docs:context var saved_code_page: u32 = undefined;
// docs:context var before: u32 = undefined;
// docs:context var decoder: Utf16Decoder = undefined;
// docs:context var unit: u16 = undefined;
// docs:context var out: [8]u8 = undefined;
// docs:context var buffer: [64]u8 = undefined;
// docs:context var handle: *const fn ([]const u8) anyerror!void = undefined;

/// The code page of UTF-8.
const utf8_code_page: u32 = 65001;

/// The most time between two checks for a cancel request, in milliseconds.
const slice_ms_max: u32 = 100;

/// A function that Windows calls at a console event.
const Handler = *const fn (
    /// The kind of console event, such as Ctrl-C.
    event: u32,
) callconv(.winapi) c_int;

/// `KEY_EVENT_RECORD`. `unit` is a UTF-16 code unit.
const KeyEvent = extern struct {
    is_down: c_int,
    repeat_count: u16,
    virtual_key: u16,
    scan_code: u16,
    unit: u16,
    control_state: u32,
};

/// `INPUT_RECORD`. The other kinds of record are not longer than a key record.
const Record = extern struct {
    kind: u16,
    key: KeyEvent,
};

/// The `kind` of a record that holds a key.
const key_kind: u16 = 1;

/// Adds or removes a handler of console events. Returns 0 on failure.
extern "kernel32" fn SetConsoleCtrlHandler(
    /// The handler.
    handler: ?Handler,
    /// 1 adds it, and 0 removes it.
    add: c_int,
) callconv(.winapi) c_int;
/// Sets the mode of a console. Returns 0 on failure.
extern "kernel32" fn SetConsoleMode(
    /// The console.
    console: HANDLE,
    /// The mode flags.
    mode: u32,
) callconv(.winapi) c_int;
/// Sets the code page of the console output. Returns 0 on failure.
extern "kernel32" fn SetConsoleOutputCP(
    /// The number of the code page.
    code_page: u32,
) callconv(.winapi) c_int;
/// Returns the code page of the console output, or 0 on failure.
extern "kernel32" fn GetConsoleOutputCP() callconv(.winapi) u32;
/// Writes bytes to a file or a console. Returns 0 on failure.
extern "kernel32" fn WriteFile(
    /// The file.
    file: HANDLE,
    /// The bytes.
    buffer: [*]const u8,
    /// The number of bytes.
    len: u32,
    /// Gets the number of bytes that it wrote.
    written: ?*u32,
    /// `null` for a write that blocks.
    overlapped: ?*anyopaque,
) callconv(.winapi) c_int;
/// Waits until the handle is signalled, or the time ends.
extern "kernel32" fn WaitForSingleObject(
    /// The console.
    handle: HANDLE,
    /// The time limit in milliseconds.
    timeout_ms: u32,
) callconv(.winapi) u32;
/// Counts the records that wait. Returns 0 on failure, such as for a pipe.
extern "kernel32" fn GetNumberOfConsoleInputEvents(
    /// The console input.
    console: HANDLE,
    /// Gets the number of records.
    count: *u32,
) callconv(.winapi) c_int;
/// Takes records from the console input. Returns 0 on failure.
extern "kernel32" fn ReadConsoleInputW(
    /// The console input.
    console: HANDLE,
    /// Gets the records.
    records: [*]Record,
    /// The room in `records`.
    len: u32,
    /// Gets the number of records.
    count: *u32,
) callconv(.winapi) c_int;

/// Adds or removes a handler of console events.
///
/// ```zig
/// if (builtin.os.tag != .windows) return; // only Windows has a console
/// const Console = struct {
///     fn onEvent(event: u32) callconv(.winapi) c_int {
///         return @intFromBool(event == 0); // 1: the program handles Ctrl-C
///     }
/// };
/// try windows_console.setControlHandler(&Console.onEvent, .add);
/// defer windows_console.setControlHandler(&Console.onEvent, .remove) catch {};
/// ```
///
/// Errors:
/// - `error.Unsupported`: Windows refused the change.
pub fn setControlHandler(
    /// The function that Windows calls.
    handler: Handler,
    /// What to do with it.
    change: enum {
        /// Add the handler.
        add,
        /// Remove the handler.
        remove,
    },
) error{
    /// Windows refused the change.
    Unsupported,
}!void {
    if (SetConsoleCtrlHandler(handler, @intFromBool(change == .add)) == 0) return error.Unsupported;
}

/// Writes bytes with one call, for a control handler, which has no `Io`. It
/// ignores a failure and a short write.
///
/// ```zig
/// if (builtin.os.tag != .windows) return; // only Windows has a console
/// windows_console.write(output, "\x1b[0m");
/// ```
pub fn write(
    /// The file or the console.
    file: HANDLE,
    /// The bytes. Their length must fit in a `u32`.
    bytes: []const u8,
) void {
    var written: u32 = 0;
    // The process ends, so a failure has no one to tell.
    _ = WriteFile(file, bytes.ptr, @intCast(bytes.len), &written, null);
}

/// Puts back the input mode and the output code page, for a control handler, which
/// has no `Io`. It ignores a failure.
///
/// ```zig
/// if (builtin.os.tag != .windows) return; // only Windows has a console
/// windows_console.restore(input, saved_mode, saved_code_page);
/// ```
pub fn restore(
    /// The console input.
    input: HANDLE,
    /// The mode from before.
    mode: u32,
    /// The code page from before.
    output_code_page: u32,
) void {
    _ = SetConsoleMode(input, mode);
    _ = SetConsoleOutputCP(output_code_page);
}

/// Makes the console read output as UTF-8, and gives the code page from before.
///
/// ```zig
/// if (builtin.os.tag != .windows) return; // only Windows has a console
/// const before = windows_console.useUtf8Output();
/// defer windows_console.setOutputCodePage(before);
/// ```
///
/// Returns the code page, or 0 when Windows gave none.
pub fn useUtf8Output() u32 {
    const before = GetConsoleOutputCP();
    _ = SetConsoleOutputCP(utf8_code_page);

    return before;
}

/// Sets the code page of the console output. It ignores a failure.
///
/// ```zig
/// if (builtin.os.tag != .windows) return; // only Windows has a console
/// windows_console.setOutputCodePage(before);
/// ```
pub fn setOutputCodePage(
    /// The number of the code page.
    code_page: u32,
) void {
    _ = SetConsoleOutputCP(code_page);
}

/// Changes UTF-16 code units, one at a time, to UTF-8.
///
/// ```zig
/// // The two halves of one character come in two records.
/// var decoder: Utf16Decoder = .{};
/// var out: [8]u8 = undefined;
/// _ = decoder.add(0xd83d, &out); // 0: it waits for the second half
/// const len = decoder.add(0xde00, &out); // 4: U+1F600 in `out`
/// ```
pub const Utf16Decoder = struct {
    /// The first unit of a pair, until the second one comes.
    high: u16 = 0,

    /// Adds one code unit.
    ///
    /// ```zig
    /// const len = decoder.add(unit, &out);
    /// try writer.writeAll(out[0..len]);
    /// ```
    ///
    /// Returns the number of bytes in `out`. It is 0 for the first half of a pair. A
    /// half without its other half gives U+FFFD, the replacement character. A first
    /// half that follows a first half gives the 3 bytes of U+FFFD, and then waits.
    pub fn add(
        /// The decoder.
        decoder: *Utf16Decoder,
        /// The UTF-16 code unit.
        unit: u16,
        /// Gets the UTF-8 bytes.
        out: *[8]u8,
    ) usize {
        var len: usize = 0;
        if (decoder.high != 0) {
            const high = decoder.high;
            decoder.high = 0;
            if (std.unicode.utf16IsLowSurrogate(unit)) {
                const point = 0x10000 + (@as(u21, high - 0xd800) << 10) + (unit - 0xdc00);
                return encode(point, out[0..4]);
            }
            len = encode(0xfffd, out[0..4]);
        }
        if (std.unicode.utf16IsHighSurrogate(unit)) {
            decoder.high = unit;
            return len;
        }
        const point: u21 = if (std.unicode.utf16IsLowSurrogate(unit)) 0xfffd else unit;

        return len + encode(point, out[len..][0..4]);
    }

    /// Writes one code point as UTF-8.
    ///
    /// Returns the number of bytes.
    fn encode(
        /// The code point, which is not a surrogate.
        point: u21,
        /// Gets the bytes.
        out: *[4]u8,
    ) usize {
        // Each caller gives a code point that is not half of a pair.
        return std.unicode.utf8Encode(point, out) catch unreachable;
    }
};

/// What `read` got.
///
/// ```zig
/// if (builtin.os.tag != .windows) return; // only Windows has a console
/// switch (try windows_console.read(io, console, &buffer, null, &decoder)) {
///     .count => |count| try handle(buffer[0..count]),
///     .timeout, .not_console => {},
/// }
/// ```
pub const Read = union(enum) {
    /// The number of bytes in the buffer.
    count: usize,
    /// No key came in time.
    timeout,
    /// The handle is not a console, such as a pipe.
    not_console,
};

/// Reads keys as UTF-8, with a time limit. `ReadFile` cannot do this: it has no
/// time limit, and it uses the code page of the console.
///
/// ```zig
/// if (builtin.os.tag != .windows) return; // only Windows has a console
/// var buffer: [64]u8 = undefined;
/// var decoder: Utf16Decoder = .{};
/// const got = try windows_console.read(io, console, &buffer, .fromMilliseconds(100), &decoder);
/// ```
///
/// It blocks until a key comes or the time ends. It drops records that are not
/// typed keys, and it does not use the repeat count of a record.
///
/// Returns `.count`, `.timeout` or `.not_console`.
///
/// Errors:
/// - `error.Canceled`: the task was cancelled. It looks each 100 ms.
pub fn read(
    /// Reads the clock and the cancel state.
    io: Io,
    /// The console input.
    console: HANDLE,
    /// Gets the UTF-8 bytes. It must have room for 8 bytes or more, or no key
    /// ever fits.
    buffer: []u8,
    /// The longest wait. `null` waits with no limit.
    timeout: ?Io.Duration,
    /// Keeps the first half of a pair between calls.
    decoder: *Utf16Decoder,
) Io.Cancelable!Read {
    var waiting: u32 = 0;
    if (GetNumberOfConsoleInputEvents(console, &waiting) == 0) return .not_console;
    const start: Io.Timestamp = .now(io, .awake);

    var count = drain(console, buffer, decoder);
    // A time limit or a cancel also ends the wait.
    while (count == 0) : (count = drain(console, buffer, decoder)) {
        var slice_ms: u32 = slice_ms_max;
        if (timeout) |limit| {
            const left = limit.toMilliseconds() - start.untilNow(io, .awake).toMilliseconds();
            if (left <= 0) return .timeout;
            slice_ms = @intCast(@min(left, slice_ms_max));
        }
        // The result does not matter: `drain` looks at what is there.
        _ = WaitForSingleObject(console, slice_ms);
        try io.checkCancel();
    }

    return .{ .count = count };
}

/// Takes the records that are there. A record that is not a typed key is dropped.
///
/// Returns the number of bytes in `buffer`.
fn drain(
    /// The console input.
    console: HANDLE,
    /// Gets the UTF-8 bytes.
    buffer: []u8,
    /// Keeps the first half of a pair.
    decoder: *Utf16Decoder,
) usize {
    var len: usize = 0;
    // One turn for each byte of room, so the loop has an end.
    for (0..buffer.len) |_| {
        if (buffer.len - len < 8) break;
        var waiting: u32 = 0;
        if (GetNumberOfConsoleInputEvents(console, &waiting) == 0 or waiting == 0) break;
        var records: [1]Record = undefined;
        var count: u32 = 0;
        if (ReadConsoleInputW(console, &records, 1, &count) == 0 or count == 0) break;

        const key = records[0].key;
        if (records[0].kind != key_kind or !isTyped(key)) continue;
        var bytes: [8]u8 = undefined;
        const size = decoder.add(key.unit, &bytes);
        @memcpy(buffer[len..][0..size], bytes[0..size]);
        len += size;
    }

    return len;
}

/// Tells if a key record gives a character.
///
/// Returns `true` for a key that goes down with a character, for Ctrl with Space,
/// and for Alt that comes up with a character.
fn isTyped(
    /// The record.
    key: KeyEvent,
) bool {
    const alt_key = 0x12;
    // Alt with the number pad gives its character when Alt comes up.
    if (key.is_down == 0) return key.virtual_key == alt_key and key.unit != 0;
    if (key.unit != 0) return true;

    // Ctrl with Space is the byte 0. Shift and Ctrl alone have no character.
    const space_key = 0x20;
    const ctrl_keys = 0x0004 | 0x0008;

    return key.virtual_key == space_key and key.control_state & ctrl_keys != 0;
}
