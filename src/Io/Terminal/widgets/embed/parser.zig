//! Pure code that cuts the output of a program into characters and escape codes.
//! The `Emulator` calls it. It keeps its state between calls, so a code can come
//! in parts.
//!
//! ```zig
//! var parser: Parser = .{};
//! var printed: usize = 0;
//! for ("\x1b[31mred") |byte| {
//!     // The escape code arrives one byte at a time, and completes at `m`.
//!     const action = parser.next(byte) orelse continue;
//!     if (action == .print) printed += 1; // `r`, `e` and `d`.
//! }
//! ```

const std = @import("std");

// docs:context const Parser = @import("parser.zig");
// docs:context var parser: Parser = undefined;
// docs:context var params: Parser.Params = undefined;
// docs:context var csi: Parser.Csi = undefined;
// docs:context var action: Parser.Action = undefined;
// docs:context var byte: u8 = undefined;

/// This file is the type itself.
const Parser = @This();

/// The most numbers of one escape code. The numbers after these are lost.
pub const params_max = 24;
/// The most bytes of the text of an operating system command, such as a title.
pub const text_len_max = 256;

/// The numbers of a control sequence, such as `1;31` of `ESC [ 1;31 m`.
///
/// ```zig
/// const row = params.get(0, 1);
/// ```
pub const Params = struct {
    /// The numbers. A number that is not there is 0.
    values: [params_max]u16 = @splat(0),
    /// Bit `i` tells that number `i` follows a `:`, and not a `;`.
    sub: u32 = 0,
    /// The number of numbers.
    len: u8 = 0,

    /// Gives one number.
    ///
    /// ```zig
    /// const count = params.get(0, 1);
    /// ```
    ///
    /// Returns `fallback` for a number that is not there or is 0.
    pub fn get(
        /// The numbers.
        params: *const Params,
        /// The place, from 0.
        index: usize,
        /// The value for no number.
        fallback: u16,
    ) u16 {
        if (index >= params.len or params.values[index] == 0) return fallback;

        return params.values[index];
    }

    /// Tells if a number follows a `:`.
    ///
    /// ```zig
    /// // In `4:3`, the `3` is the shape of the underline, not a code of its own.
    /// const is_shape = params.isSub(1);
    /// ```
    ///
    /// Returns `true` for a part of the number before it.
    pub fn isSub(
        /// The numbers.
        params: *const Params,
        /// The place, from 0.
        index: usize,
    ) bool {
        return index < params_max and params.sub & @as(u32, 1) << @intCast(index) != 0;
    }
};

/// A control sequence: `ESC [`, then numbers, then one final byte.
///
/// ```zig
/// // `ESC [ 5;10 H` puts the cursor at row 5, column 10, both from 1.
/// const moves_cursor = csi.final == 'H';
/// const row = csi.params.get(0, 1);
/// const column = csi.params.get(1, 1);
/// ```
pub const Csi = struct {
    /// The numbers.
    params: Params = .{},
    /// `?`, `>`, `<` or `=` before the numbers, or 0.
    private: u8 = 0,
    /// A byte such as a space before the final byte, or 0.
    intermediate: u8 = 0,
    /// The byte that ends the code and names it.
    final: u8 = 0,
};

/// What the bytes mean.
///
/// ```zig
/// switch (action) {
///     // A printed character is never a control character.
///     .print => |code| std.debug.assert(code >= 0x20),
///     .control, .escape, .csi, .osc => {},
/// }
/// ```
pub const Action = union(enum) {
    /// A character that shows. It is never a control character.
    print: u21,
    /// A control byte below `0x20`, such as a line feed.
    control: u8,
    /// `ESC` and a final byte, with at most one byte between them.
    escape: struct {
        /// The byte between, or 0.
        intermediate: u8,
        /// The byte that names the code.
        final: u8,
    },
    /// A control sequence.
    csi: Csi,
    /// The text of an operating system command, without its end.
    osc: []const u8,
};

/// Where the parser is.
const State = enum { ground, escape, escape_intermediate, csi, csi_ignore, osc, string, string_escape };

/// The state.
state: State = .ground,
/// The control sequence that comes in.
csi: Csi = .{},
/// `true` when that sequence has more numbers than `params_max`.
params_lost: bool = false,
/// The byte between `ESC` and the final byte.
intermediate: u8 = 0,
/// The bytes of a character of UTF-8 that is not complete.
utf8: [4]u8 = undefined,
/// The number of those bytes.
utf8_len: u3 = 0,
/// The number of bytes of that character.
utf8_need: u3 = 0,
/// The text of an operating system command.
text: [text_len_max]u8 = undefined,
/// The bytes of that text.
text_len: u16 = 0,

/// The character for bytes that are not UTF-8.
const replacement = 0xfffd;

/// Takes one byte.
///
/// ```zig
/// if (parser.next(byte)) |done| {
///     // The byte completed a character or a code.
///     if (done == .csi) std.debug.assert(done.csi.final != 0);
/// }
/// ```
///
/// Returns what the byte completes, or `null`. A byte that ends a wrong UTF-8
/// character gives `U+FFFD`, and is lost. The slice of `.osc` is valid until the
/// next call.
pub fn next(
    /// The parser.
    parser: *Parser,
    /// The byte. All values are permitted.
    byte: u8,
) ?Action {
    switch (parser.state) {
        .osc => return parser.inOsc(byte),
        .string => return parser.inString(byte),
        .string_escape => return parser.inStringEnd(byte),
        .ground, .escape, .escape_intermediate, .csi, .csi_ignore => {},
    }
    // A control byte works also in the middle of a code.
    if (byte < 0x20) return parser.inControl(byte);

    return switch (parser.state) {
        .ground => parser.inGround(byte),
        .escape => parser.inEscape(byte),
        .escape_intermediate => parser.inIntermediate(byte),
        .csi => parser.inCsi(byte),
        .csi_ignore => parser.inIgnore(byte),
        .osc, .string, .string_escape => unreachable, // The first switch took these.
    };
}

/// Takes a byte below `0x20`.
fn inControl(
    /// The parser.
    parser: *Parser,
    /// The byte.
    byte: u8,
) ?Action {
    const broken = parser.utf8_need != 0;
    parser.utf8_need = 0;
    switch (byte) {
        0x1b => {
            parser.state = .escape;
            parser.intermediate = 0;
        },
        // CAN and SUB end a code.
        0x18, 0x1a => parser.state = .ground,
        else => return .{ .control = byte },
    }

    return if (broken) .{ .print = replacement } else null;
}

/// Takes a printable byte, or a part of UTF-8.
fn inGround(
    /// The parser.
    parser: *Parser,
    /// A byte of `0x20` or more.
    byte: u8,
) ?Action {
    if (parser.utf8_need != 0) return parser.inUtf8(byte);
    if (byte < 0x7f) return .{ .print = byte };
    if (byte == 0x7f) return null;
    const need = std.unicode.utf8ByteSequenceLength(byte) catch return .{ .print = replacement };
    parser.utf8[0] = byte;
    parser.utf8_len = 1;
    parser.utf8_need = need;

    return null;
}

/// Takes a byte after the first one of a character of UTF-8.
fn inUtf8(
    /// The parser, with `utf8_need` set.
    parser: *Parser,
    /// A byte of `0x20` or more.
    byte: u8,
) ?Action {
    if (byte & 0xc0 != 0x80) {
        parser.utf8_need = 0;
        return .{ .print = replacement };
    }
    parser.utf8[parser.utf8_len] = byte;
    parser.utf8_len += 1;
    if (parser.utf8_len < parser.utf8_need) return null;
    parser.utf8_need = 0;
    const code = std.unicode.utf8Decode(parser.utf8[0..parser.utf8_len]) catch return .{ .print = replacement };
    // U+0080 to U+009F are control characters. They do nothing here.
    if (code < 0xa0) return null;

    return .{ .print = code };
}

/// Takes the byte after `ESC`.
fn inEscape(
    /// The parser.
    parser: *Parser,
    /// A byte of `0x20` or more.
    byte: u8,
) ?Action {
    switch (byte) {
        '[' => {
            parser.state = .csi;
            parser.csi = .{};
            parser.params_lost = false;
        },
        ']' => {
            parser.state = .osc;
            parser.text_len = 0;
        },
        // Device control, private and application strings.
        'P', 'X', '^', '_' => parser.state = .string,
        0x20...0x2f => {
            parser.state = .escape_intermediate;
            parser.intermediate = byte;
        },
        else => {
            parser.state = .ground;
            if (byte < 0x7f) return .{ .escape = .{ .intermediate = 0, .final = byte } };
        },
    }

    return null;
}

/// Takes the byte after `ESC` and an intermediate byte.
fn inIntermediate(
    /// The parser.
    parser: *Parser,
    /// A byte of `0x20` or more.
    byte: u8,
) ?Action {
    if (byte < 0x30) return null;
    parser.state = .ground;
    if (byte >= 0x7f) return null;

    return .{ .escape = .{ .intermediate = parser.intermediate, .final = byte } };
}

/// Takes a byte of a control sequence.
fn inCsi(
    /// The parser.
    parser: *Parser,
    /// A byte of `0x20` or more.
    byte: u8,
) ?Action {
    const csi = &parser.csi;
    switch (byte) {
        '0'...'9' => parser.addDigit(byte - '0'),
        ';', ':' => parser.addSeparator(byte == ':'),
        '<', '=', '>', '?' => {
            if (csi.params.len != 0 or csi.private != 0) parser.state = .csi_ignore else csi.private = byte;
        },
        0x20...0x2f => csi.intermediate = byte,
        0x40...0x7e => {
            csi.final = byte;
            parser.state = .ground;
            return .{ .csi = csi.* };
        },
        else => parser.state = .csi_ignore,
    }

    return null;
}

/// Adds a digit to the last number.
fn addDigit(
    /// The parser.
    parser: *Parser,
    /// 0 to 9.
    digit: u8,
) void {
    const params = &parser.csi.params;
    if (params.len == 0) params.len = 1;
    if (parser.params_lost) return;
    const value = &params.values[params.len - 1];
    value.* = value.* *| 10 +| digit;
}

/// Starts the next number.
fn addSeparator(
    /// The parser.
    parser: *Parser,
    /// `true` after a `:`.
    is_sub: bool,
) void {
    const params = &parser.csi.params;
    if (params.len == 0) params.len = 1;
    if (params.len == params_max) {
        parser.params_lost = true;
        return;
    }
    if (is_sub) params.sub |= @as(u32, 1) << @intCast(params.len);
    params.len += 1;
}

/// Takes a byte of a control sequence that is wrong.
fn inIgnore(
    /// The parser.
    parser: *Parser,
    /// A byte of `0x20` or more.
    byte: u8,
) ?Action {
    if (byte >= 0x40 and byte <= 0x7e) parser.state = .ground;

    return null;
}

/// Takes a byte of an operating system command.
fn inOsc(
    /// The parser.
    parser: *Parser,
    /// All values are permitted.
    byte: u8,
) ?Action {
    switch (byte) {
        0x07 => parser.state = .ground,
        0x1b => parser.state = .string_escape,
        0x18, 0x1a => {
            parser.state = .ground;
            return null;
        },
        else => {
            if (byte >= 0x20 and parser.text_len < text_len_max) {
                parser.text[parser.text_len] = byte;
                parser.text_len += 1;
            }
            return null;
        },
    }

    return .{ .osc = parser.text[0..parser.text_len] };
}

/// Takes a byte of a string that the emulator does not use.
fn inString(
    /// The parser.
    parser: *Parser,
    /// All values are permitted.
    byte: u8,
) ?Action {
    if (byte == 0x1b) {
        parser.text_len = 0;
        parser.state = .string_escape;
    }
    if (byte == 0x18 or byte == 0x1a or byte == 0x07) parser.state = .ground;

    return null;
}

/// Takes the byte after `ESC` in a string. A `\` ends the string. Each other byte
/// starts a new escape code.
fn inStringEnd(
    /// The parser.
    parser: *Parser,
    /// All values are permitted.
    byte: u8,
) ?Action {
    parser.state = .ground;
    if (byte == '\\') {
        if (parser.text_len == 0) return null;
        return .{ .osc = parser.text[0..parser.text_len] };
    }
    parser.state = .escape;
    parser.intermediate = 0;

    return parser.next(byte);
}
