//! The calls of the Windows console that `std` does not have. Only `stdx` uses
//! this file.

const std = @import("std");
const Io = std.Io;
const windows = std.os.windows;
const HANDLE = windows.HANDLE;

/// The code page of UTF-8.
const utf8_code_page: u32 = 65001;

/// The most time between two checks for a cancel request, in milliseconds.
const slice_ms_max: u32 = 100;

const Handler = *const fn (event: u32) callconv(.winapi) c_int;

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

const key_kind: u16 = 1;

extern "kernel32" fn SetConsoleCtrlHandler(handler: ?Handler, add: c_int) callconv(.winapi) c_int;
extern "kernel32" fn SetConsoleMode(console: HANDLE, mode: u32) callconv(.winapi) c_int;
extern "kernel32" fn SetConsoleOutputCP(code_page: u32) callconv(.winapi) c_int;
extern "kernel32" fn GetConsoleOutputCP() callconv(.winapi) u32;
extern "kernel32" fn WriteFile(
    file: HANDLE,
    buffer: [*]const u8,
    len: u32,
    written: ?*u32,
    overlapped: ?*anyopaque,
) callconv(.winapi) c_int;
extern "kernel32" fn WaitForSingleObject(handle: HANDLE, timeout_ms: u32) callconv(.winapi) u32;
extern "kernel32" fn GetNumberOfConsoleInputEvents(console: HANDLE, count: *u32) callconv(.winapi) c_int;
extern "kernel32" fn ReadConsoleInputW(
    console: HANDLE,
    records: [*]Record,
    len: u32,
    count: *u32,
) callconv(.winapi) c_int;

pub fn setControlHandler(handler: Handler, change: enum { add, remove }) error{Unsupported}!void {
    if (SetConsoleCtrlHandler(handler, @intFromBool(change == .add)) == 0) return error.Unsupported;
}

/// For a control handler, which has no `Io`.
pub fn write(file: HANDLE, bytes: []const u8) void {
    var written: u32 = 0;
    // The process ends, so a failure has no one to tell.
    _ = WriteFile(file, bytes.ptr, @intCast(bytes.len), &written, null);
}

/// For a control handler, which has no `Io`.
pub fn restore(input: HANDLE, mode: u32, output_code_page: u32) void {
    _ = SetConsoleMode(input, mode);
    _ = SetConsoleOutputCP(output_code_page);
}

/// Makes the console read output as UTF-8, and gives the code page from before.
pub fn useUtf8Output() u32 {
    const before = GetConsoleOutputCP();
    _ = SetConsoleOutputCP(utf8_code_page);

    return before;
}

pub fn setOutputCodePage(code_page: u32) void {
    _ = SetConsoleOutputCP(code_page);
}

/// Changes UTF-16 code units, one at a time, to UTF-8.
pub const Utf16Decoder = struct {
    /// The first unit of a pair, until the second one comes.
    high: u16 = 0,

    /// Returns the number of bytes in `out`, which is 0 for the first half of a
    /// pair. A half without its other half gives U+FFFD, the replacement sign.
    pub fn add(decoder: *Utf16Decoder, unit: u16, out: *[8]u8) usize {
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

    fn encode(point: u21, out: *[4]u8) usize {
        // Each caller gives a code point that is not half of a pair.
        return std.unicode.utf8Encode(point, out) catch unreachable;
    }
};

/// What `read` got.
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
pub fn read(
    io: Io,
    console: HANDLE,
    buffer: []u8,
    timeout: ?Io.Duration,
    decoder: *Utf16Decoder,
) Io.Cancelable!Read {
    var waiting: u32 = 0;
    if (GetNumberOfConsoleInputEvents(console, &waiting) == 0) return .not_console;
    const start: Io.Timestamp = .now(io, .awake);

    // lint:allow unbounded_loops: it waits for a key, a time limit or a cancel.
    while (true) {
        const count = drain(console, buffer, decoder);
        if (count > 0) return .{ .count = count };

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
}

/// Takes the records that are there. A record that is not a typed key is dropped.
fn drain(console: HANDLE, buffer: []u8, decoder: *Utf16Decoder) usize {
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

fn isTyped(key: KeyEvent) bool {
    const alt_key = 0x12;
    // Alt with the number pad gives its character when Alt comes up.
    if (key.is_down == 0) return key.virtual_key == alt_key and key.unit != 0;
    if (key.unit != 0) return true;

    // Ctrl with Space is the byte 0. Shift and Ctrl alone have no character.
    const space_key = 0x20;
    const ctrl_keys = 0x0004 | 0x0008;

    return key.virtual_key == space_key and key.control_state & ctrl_keys != 0;
}
