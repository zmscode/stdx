//! The bytes that keys, pasted text and the mouse send to a program, in the form
//! of `xterm`.
//!
//! ```zig
//! try key(&out, .{}, .up); // "\x1b[A"
//! ```

const std = @import("std");
const Io = std.Io;
const input_parser = @import("../../input/input_parser.zig");
const Emulator = @import("Emulator.zig");

const Key = input_parser.Key;
const Mouse = input_parser.Mouse;
const Modes = Emulator.Modes;

// docs:context var out: std.Io.Writer = undefined;
// docs:context var modes: @import("Emulator.zig").Modes = undefined;
// docs:context var event: @import("../../input/input_parser.zig").Mouse = undefined;

/// Writes the bytes of a key.
///
/// ```zig
/// try key(&out, modes, .ctrl('c')); // "\x03"
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn key(
    /// Gets the bytes.
    out: *Io.Writer,
    /// The modes of the program.
    modes: Modes,
    /// The key.
    pressed: Key,
) Io.Writer.Error!void {
    const mods = pressed.mods;
    switch (pressed.code) {
        .char => |point| try char(out, point, mods),
        .enter => {
            if (mods.alt) try out.writeByte(0x1b);
            try out.writeAll(if (modes.new_line) "\r\n" else "\r");
        },
        .tab => try out.writeAll(if (mods.shift) "\x1b[Z" else "\t"),
        .backspace => {
            if (mods.alt) try out.writeByte(0x1b);
            try out.writeByte(if (mods.ctrl) 0x08 else 0x7f);
        },
        .escape => try out.writeByte(0x1b),
        .up => try cursorKey(out, modes, 'A', mods),
        .down => try cursorKey(out, modes, 'B', mods),
        .right => try cursorKey(out, modes, 'C', mods),
        .left => try cursorKey(out, modes, 'D', mods),
        .home => try cursorKey(out, modes, 'H', mods),
        .end => try cursorKey(out, modes, 'F', mods),
        .insert => try tilde(out, 2, mods),
        .delete => try tilde(out, 3, mods),
        .page_up => try tilde(out, 5, mods),
        .page_down => try tilde(out, 6, mods),
        .function => |number| try function(out, number, mods),
    }
}

/// Writes a character, with Ctrl and Alt.
fn char(
    /// Gets the bytes.
    out: *Io.Writer,
    /// The code point.
    point: u21,
    /// The modifiers.
    mods: input_parser.Modifiers,
) Io.Writer.Error!void {
    // A key with Super is for the system, not for the program.
    if (mods.super) return;
    if (mods.alt) try out.writeByte(0x1b);
    if (mods.ctrl) {
        const byte: ?u8 = switch (point) {
            'a'...'z' => @intCast(point - 'a' + 1),
            'A'...'Z' => @intCast(point - 'A' + 1),
            '@', ' ', '2' => 0,
            '[', '3' => 0x1b,
            '\\', '4' => 0x1c,
            ']', '5' => 0x1d,
            '^', '6' => 0x1e,
            '_', '/', '7' => 0x1f,
            '?', '8' => 0x7f,
            else => null,
        };
        if (byte) |control| return out.writeByte(control);
    }
    var buffer: [4]u8 = undefined;
    // A code point that is not valid has no bytes.
    const len = std.unicode.utf8Encode(point, &buffer) catch return;
    try out.writeAll(buffer[0..len]);
}

/// The number that stands for the modifiers in a code: 1 with none.
fn modifierNumber(
    /// The modifiers.
    mods: input_parser.Modifiers,
) u8 {
    return 1 + @as(u8, @as(u4, @bitCast(mods)));
}

/// Writes an arrow, Home or End.
fn cursorKey(
    /// Gets the bytes.
    out: *Io.Writer,
    /// The modes.
    modes: Modes,
    /// The last byte of the code.
    final: u8,
    /// The modifiers.
    mods: input_parser.Modifiers,
) Io.Writer.Error!void {
    const number = modifierNumber(mods);
    if (number > 1) return out.print("\x1b[1;{d}{c}", .{ number, final });
    try out.writeAll(if (modes.application_cursor) "\x1bO" else "\x1b[");
    try out.writeByte(final);
}

/// Writes a key whose code ends in `~`.
fn tilde(
    /// Gets the bytes.
    out: *Io.Writer,
    /// The number of the key.
    code: u8,
    /// The modifiers.
    mods: input_parser.Modifiers,
) Io.Writer.Error!void {
    const number = modifierNumber(mods);
    if (number > 1) return out.print("\x1b[{d};{d}~", .{ code, number });
    try out.print("\x1b[{d}~", .{code});
}

/// Writes F1 to F12. Other numbers write nothing.
fn function(
    /// Gets the bytes.
    out: *Io.Writer,
    /// F1 is 1.
    number: u8,
    /// The modifiers.
    mods: input_parser.Modifiers,
) Io.Writer.Error!void {
    const codes = [_]u8{ 15, 17, 18, 19, 20, 21, 23, 24 };
    switch (number) {
        1...4 => {
            const final: u8 = 'P' + number - 1;
            const modifier = modifierNumber(mods);
            if (modifier > 1) return out.print("\x1b[1;{d}{c}", .{ modifier, final });
            try out.print("\x1bO{c}", .{final});
        },
        5...12 => try tilde(out, codes[number - 5], mods),
        else => {},
    }
}

/// Writes pasted text. A new line becomes the byte of Enter when the program does
/// not mark pastes.
///
/// ```zig
/// try paste(&out, modes, "make\n");
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn paste(
    /// Gets the bytes.
    out: *Io.Writer,
    /// The modes of the program.
    modes: Modes,
    /// Any bytes. The `ESC` bytes are lost.
    text: []const u8,
) Io.Writer.Error!void {
    if (modes.bracketed_paste) try out.writeAll("\x1b[200~");
    for (text) |byte| {
        if (byte == 0x1b) continue;
        try out.writeByte(if (byte == '\n' and !modes.bracketed_paste) '\r' else byte);
    }
    if (modes.bracketed_paste) try out.writeAll("\x1b[201~");
}

/// Writes a mouse event, when the program asks for its kind.
///
/// ```zig
/// const sent = try mouse(&out, modes, event);
/// ```
///
/// Returns `false` when the program does not want the event.
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn mouse(
    /// Gets the bytes.
    out: *Io.Writer,
    /// The modes of the program.
    modes: Modes,
    /// The event, with a position in the screen of the program.
    event: Mouse,
) Io.Writer.Error!bool {
    const wanted = switch (modes.mouse) {
        .off => false,
        .buttons => event.action != .drag and event.action != .move,
        .drags => event.action != .move,
        .moves => true,
    };
    if (!wanted) return false;

    var code: u16 = switch (event.action) {
        .scroll_up => 64,
        .scroll_down => 65,
        .press, .release, .drag, .move => @backingInt(event.button),
    };
    if (event.action == .drag or event.action == .move) code += 32;
    if (event.mods.shift) code += 4;
    if (event.mods.alt) code += 8;
    if (event.mods.ctrl) code += 16;
    const column = @as(u32, event.position.column) + 1;
    const row = @as(u32, event.position.row) + 1;

    if (modes.sgr_mouse) {
        const final: u8 = if (event.action == .release) 'm' else 'M';
        try out.print("\x1b[<{d};{d};{d}{c}", .{ code, column, row, final });
        return true;
    }
    // The old form names no button at a release, and has one byte for a place.
    if (event.action == .release) code = code & ~@as(u16, 3) | 3;
    try out.writeAll("\x1b[M");
    try out.writeByte(@intCast(32 + code));
    try out.writeByte(@intCast(32 + @min(column, 223)));
    try out.writeByte(@intCast(32 + @min(row, 223)));

    return true;
}
